## nim-cli-tier: declare a CLI's commands and options once, each with a tier,
## and derive the parser and three views of help from that one declaration.
##
## - T1: what a person uses every day. The only tier `--help` shows.
## - T2: advanced for a person, routine for an AI agent.
## - T3: a person need not know it, but an agent is stuck without it. Every
##   T3 entry says when it is needed (`whenNeeded`), because an agent
##   reaches T3 when something has gone wrong.
##
## `--help` shows T1, `--help=all` shows T1 to T3, `--help=json` prints the
## declaration for a machine. An option the declaration does not name is an
## error, never ignored.

import std/[strutils, json, editdistance, sets]

type
  Tier* = enum
    t1 = "T1"
    t2 = "T2"
    t3 = "T3"

  OptSpec* = object
    name*: string        ## long name without the leading dashes
    short*: char         ## '\0' when there is none
    tier*: Tier
    value*: string       ## placeholder such as "<dir>"; empty for a flag
    help*: string
    default*: string
    env*: string         ## environment variable that also sets it
    whenNeeded*: string  ## required for T3: the symptom that calls for it
    required*: bool      ## must be given; shown by --help whatever its tier, not counted in the T1 limit
    bare*: string        ## the value when given alone; non-empty makes the value optional (CLITIER-13)

  CmdSpec* = object
    name*: string
    tier*: Tier
    args*: string        ## positional synopsis such as "<file>..."
    help*: string
    whenNeeded*: string
    options*: seq[OptSpec]
    commands*: seq[CmdSpec] ## commands under this one; a command with them takes no positionals

  EnvSpec* = object
    name*: string
    tier*: Tier
    help*: string
    whenNeeded*: string

  ExitSpec* = object
    code*: int
    meaning*: string

  CliSpec* = object
    name*: string
    summary*: string
    global*: seq[OptSpec]   ## options every command takes
    commands*: seq[CmdSpec] ## empty for a CLI without subcommands
    env*: seq[EnvSpec]
    exits*: seq[ExitSpec]

  HelpView* = enum
    hvHuman  ## T1 only
    hvAll    ## T1 to T3, with tier marks and whenNeeded
    hvJson   ## the declaration as JSON

  ParseStatus* = enum
    psOk
    psHelp            ## --help was given; `view` says which
    psUnknownCommand
    psUnknownOption
    psMissingValue
    psUnexpectedValue ## a flag was given a value
    psBadHelpView
    psMissingRequired ## a required option was not given

  Parsed* = object
    status*: ParseStatus
    view*: HelpView
    command*: string            ## the path of commands, joined by spaces ("plugin run"); "" when none was given
    depth*: int                 ## for psHelp: how many levels of commands to show, 0 for every level
    values*: seq[(string, string)] ## (long name, value); a flag has value "true"
    positionals*: seq[string]
    error*: string              ## what went wrong, for a person
    suggestion*: string         ## nearest declared name, "" when nothing is close

const
  MaxT1Commands* = 7  ## more than this and a person cannot hold the list
  MaxT1Options* = 3   ## per command, and separately for the global options
  DefaultHelpDepth* = 2 ## levels of commands a help shows unless --help=all:N says otherwise

proc opt*(name: string; tier: Tier; help: string; value = ""; default = "";
          env = ""; whenNeeded = ""; short = '\0'; required = false;
          bare = ""): OptSpec {.raises: [].} =
  ## The tier is a required argument: an option cannot be declared without one.
  OptSpec(name: name, short: short, tier: tier, value: value, help: help,
          default: default, env: env, whenNeeded: whenNeeded, required: required,
          bare: bare)

proc cmd*(name: string; tier: Tier; help: string; args = "";
          options: seq[OptSpec] = @[]; whenNeeded = "";
          commands: seq[CmdSpec] = @[]): CmdSpec {.raises: [].} =
  CmdSpec(name: name, tier: tier, args: args, help: help,
          whenNeeded: whenNeeded, options: options, commands: commands)

proc envVar*(name: string; tier: Tier; help: string; whenNeeded = ""): EnvSpec {.raises: [].} =
  EnvSpec(name: name, tier: tier, help: help, whenNeeded: whenNeeded)

proc exitCode*(code: int; meaning: string): ExitSpec {.raises: [].} =
  ExitSpec(code: code, meaning: meaning)

# ---------------------------------------------------------------- validation

proc checkOpts(where: string; opts: seq[OptSpec]; errs: var seq[string]) {.raises: [].} =
  var seen = initHashSet[string]()
  var nT1 = 0
  for o in opts:
    if o.name.len == 0 or o.name.startsWith("-"):
      errs.add where & ": option name '" & o.name & "' must be non-empty and without dashes"
    if o.name in seen: errs.add where & ": option --" & o.name & " is declared twice"
    seen.incl o.name
    if o.name == "help": errs.add where & ": --help is reserved"
    if o.help.len == 0: errs.add where & ": option --" & o.name & " has no help"
    if o.tier == t3 and o.whenNeeded.len == 0:
      errs.add where & ": T3 option --" & o.name & " does not say when it is needed"
    if o.tier == t1 and not o.required: inc nT1
    if o.required and o.value.len == 0:
      errs.add where & ": required option --" & o.name & " must take a value"
    if o.bare.len > 0 and o.value.len == 0:
      errs.add where & ": option --" & o.name & " has a bare value, so it must take a value"
    if o.required and o.tier == t3:
      errs.add where & ": required option --" & o.name & " cannot be T3; a person must see it"
  if nT1 > MaxT1Options:
    errs.add where & ": " & $nT1 & " T1 options; at most " & $MaxT1Options

proc checkCmds(cs: seq[CmdSpec]; prefix: string; inherited: seq[(string, string)];
               errs: var seq[string]) {.raises: [].} =
  ## inherited: (option name, the command that declares it; "" for a global one).
  var seen = initHashSet[string]()
  var nT1 = 0
  for c in cs:
    let full = (if prefix.len > 0: prefix & " " else: "") & c.name
    if c.name.len == 0: errs.add "a command has no name"
    if c.name in seen: errs.add "command " & full & " is declared twice"
    seen.incl c.name
    if c.help.len == 0: errs.add "command " & full & " has no help"
    if c.tier == t3 and c.whenNeeded.len == 0:
      errs.add "T3 command " & full & " does not say when it is needed"
    if c.tier == t1: inc nT1
    if c.commands.len > 0 and c.args.len > 0:
      errs.add "command " & full & " has commands, so it cannot take " & c.args
    checkOpts("command " & full, c.options, errs)
    var below = inherited
    for o in c.options:
      for (name, owner) in inherited:
        if o.name == name:
          errs.add "command " & full & ": --" & o.name &
            (if owner.len == 0: " is also a global option" else: " is also an option of " & owner)
      below.add (o.name, full)
    checkCmds(c.commands, full, below, errs)
  if nT1 > MaxT1Commands:
    errs.add (if prefix.len > 0: "under " & prefix & ": " else: "") &
      $nT1 & " T1 commands; at most " & $MaxT1Commands

proc validate*(spec: CliSpec): seq[string] {.raises: [].} =
  ## Every way the declaration breaks the rules (CLITIER-06, CLITIER-09, CLITIER-12).
  ## Empty when it keeps them.
  checkOpts("global", spec.global, result)
  var inherited: seq[(string, string)]
  for o in spec.global: inherited.add (o.name, "")
  checkCmds(spec.commands, "", inherited, result)
  for e in spec.env:
    if e.tier == t3 and e.whenNeeded.len == 0:
      result.add "T3 variable " & e.name & " does not say when it is needed"

template assertSpec*(spec: static CliSpec) =
  ## Stops compilation when the declaration breaks the rules.
  static:
    let errs = validate(spec)
    if errs.len > 0:
      raiseAssert "nim-cli-tier: " & spec.name & ":\n  " & errs.join("\n  ")

# ---------------------------------------------------------------- parsing

proc nearest(name: string; candidates: openArray[string]): string {.raises: [].} =
  ## The closest candidate within two edits or a third of the name's length, else "".
  ## Two, so that one swapped pair of letters ("lsit") still finds its name.
  var best = high(int)
  for c in candidates:
    let d = editDistance(name, c)
    if d < best:
      best = d
      result = c
  if best > max(2, name.len div 3): result = ""

proc childrenAt(spec: CliSpec; path: seq[int]): seq[CmdSpec] {.raises: [].} =
  ## The commands under the command at path; the top commands for an empty path.
  result = spec.commands
  for k in path:
    # through a copy: `result = result[k].commands` moves the field and then
    # runs =wasMoved on result[k], which by then is the new seq (Nim 2.4.4, ORC)
    let next = result[k].commands
    result = next

proc nodeAt(spec: CliSpec; path: seq[int]): CmdSpec {.raises: [].} =
  ## path must not be empty.
  var cs = spec.commands
  for i, k in path:
    if i == path.high: return cs[k]
    let next = cs[k].commands  # through a copy, as in childrenAt
    cs = next

proc optionsFor(spec: CliSpec; path: seq[int]): seq[OptSpec] {.raises: [].} =
  ## The global options, then those of each command on the path, outermost first.
  result = spec.global
  var cs = spec.commands
  for k in path:
    result.add cs[k].options
    let next = cs[k].commands  # through a copy, as in childrenAt
    cs = next

proc findPath(spec: CliSpec; command: string): (bool, seq[int]) {.raises: [].} =
  ## The path of the command named by its words ("plugin run"); "" is the top.
  if command.len == 0: return (true, @[])
  var cs = spec.commands
  var path: seq[int]
  for word in command.split(' '):
    var k = -1
    for i, c in cs:
      if c.name == word: k = i
    if k < 0: return (false, @[])
    path.add k
    let next = cs[k].commands  # through a copy, as in childrenAt
    cs = next
  (true, path)

proc collectOptions(cs: seq[CmdSpec]; acc: var seq[OptSpec]) {.raises: [].} =
  for c in cs:
    acc.add c.options
    collectOptions(c.commands, acc)

proc get*(p: Parsed; name: string; default = ""): string {.raises: [].} =
  ## The last value given for --name, else default.
  result = default
  for (k, v) in p.values:
    if k == name: result = v

proc has*(p: Parsed; name: string): bool {.raises: [].} =
  for (k, _) in p.values:
    if k == name: return true

proc getAll*(p: Parsed; name: string): seq[string] {.raises: [].} =
  for (k, v) in p.values:
    if k == name: result.add v

proc lookup(opts: openArray[OptSpec]; key: string; isShort: bool): int {.raises: [].} =
  for i, o in opts:
    if (isShort and o.short != '\0' and $o.short == key) or (not isShort and o.name == key):
      return i
  -1

proc ownersOf(cs: seq[CmdSpec]; prefix, key: string; isShort: bool;
              acc: var seq[string]) {.raises: [].} =
  ## The commands, by their path, that declare the option.
  for c in cs:
    let full = (if prefix.len > 0: prefix & " " else: "") & c.name
    if lookup(c.options, key, isShort) >= 0: acc.add full
    ownersOf(c.commands, full, key, isShort, acc)

proc helpRequest(val: string): (bool, HelpView, int) {.raises: [].} =
  ## What --help=<val> asks for: (understood, view, depth).
  case val
  of "": return (true, hvHuman, DefaultHelpDepth)
  of "all": return (true, hvAll, DefaultHelpDepth)
  of "json": return (true, hvJson, 0)
  else: discard
  let digits = if val.startsWith("all:"): val[4 .. ^1] else: ""
  # Three digits are more levels than any command line has, and cannot overflow.
  if digits.len notin 1 .. 3: return (false, hvHuman, 0)
  var n = 0
  for ch in digits:
    if ch notin {'0' .. '9'}: return (false, hvHuman, 0)
    n = n * 10 + (ord(ch) - ord('0'))
  (true, hvAll, n)

proc parse*(spec: CliSpec; argv: seq[string]): Parsed {.raises: [].} =
  ## Reads argv against the declaration. While the command reached has
  ## commands under it, the next positional names one of them. Options may
  ## come before or after the commands; a command's options also apply to
  ## the commands under it.
  ##
  ## - `--x=v`, `--x:v` and `--x v` give x the value v; v may be empty (`--x=`, `--x ""`)
  ## - `-x v`, `-xv`, `-x=v` and `-x:v` likewise; flags cluster (`-vq`)
  ## - `-` alone is a positional (standard input); after `--` everything is positional
  ## - a value option at the end of argv with nothing after it is missing its value
  var all: seq[OptSpec] = spec.global
  collectOptions(spec.commands, all)
  var path: seq[int]
  var words: seq[string]
  var seen: seq[tuple[key, val: string, hasVal, isShort: bool]]
  var i = 0
  var onlyPositionals = false
  proc valueKind(key: string; isShort: bool): tuple[takes, optional: bool] =
    # Two commands may use one name for a flag and for a value option, so the
    # commands reached so far decide. Before them, any command's option will do.
    if path.len > 0:
      let own = spec.optionsFor(path)
      let k = lookup(own, key, isShort)
      if k >= 0: return (own[k].value.len > 0, own[k].bare.len > 0)
    let k = lookup(all, key, isShort)
    if k >= 0: (all[k].value.len > 0, all[k].bare.len > 0) else: (false, false)
  while i < argv.len:
    let a = argv[i]
    inc i
    if onlyPositionals or a == "-" or a.len == 0 or a[0] != '-':
      let kids = spec.childrenAt(path)
      if kids.len > 0 and not onlyPositionals:
        var k = -1
        for idx, c in kids:
          if c.name == a: k = idx
        if k < 0:
          var names: seq[string]
          for c in kids: names.add c.name
          let tried = (words & @[a]).join(" ")
          return Parsed(status: psUnknownCommand, command: tried,
                        error: "unknown command: " & tried,
                        suggestion: nearest(a, names))
        path.add k
        words.add a
        result.command = words.join(" ")
      else:
        result.positionals.add a
      continue
    if a == "--":
      onlyPositionals = true
      continue
    if a.startsWith("--"):
      let body = a[2 .. ^1]
      let sep = body.find({'=', ':'})
      if sep >= 0:
        seen.add (body[0 ..< sep], body[sep + 1 .. ^1], true, false)
      elif body != "help" and i < argv.len and (let vk = valueKind(body, false); vk.takes and not vk.optional):
        # an option whose value may be left out never takes the next word (CLITIER-13)
        seen.add (body, argv[i], true, false)
        inc i
      else:
        seen.add (body, "", false, false)
    else:
      # one or more short options: -v, -vq, -p8888, -p 8888, -p=8888
      var j = 1
      while j < a.len:
        let k = $a[j]
        inc j
        let vk = if k != "h": valueKind(k, true) else: (false, false)
        if vk.takes and vk.optional:
          # only a sign gives it a value; otherwise the next letters are other flags
          if j < a.len and a[j] in {'=', ':'}:
            seen.add (k, a[j + 1 .. ^1], true, true)
            break
          seen.add (k, "", false, true)
        elif vk.takes:
          if j < a.len:
            let rest = if a[j] in {'=', ':'}: a[j + 1 .. ^1] else: a[j .. ^1]
            seen.add (k, rest, true, true)
          elif i < argv.len:
            seen.add (k, argv[i], true, true)
            inc i
          else:
            seen.add (k, "", false, true)
          break
        elif j < a.len and a[j] in {'=', ':'}:
          seen.add (k, a[j + 1 .. ^1], true, true)
          break
        else:
          seen.add (k, "", false, true)

  let known = spec.optionsFor(path)
  var takenH = false
  for o in known:
    if o.short == 'h': takenH = true
  for (key, val, hasVal, isShort) in seen:
    if (not isShort and key == "help") or (isShort and key == "h" and not takenH):
      let (understood, view, depth) = helpRequest(val)
      if not understood:
        return Parsed(status: psBadHelpView, command: result.command,
                      error: "--help takes nothing, =all, =all:<depth> or =json, not =" & val)
      result.status = psHelp
      result.view = view
      result.depth = depth
      return
  for (key, val, hasVal, isShort) in seen:
    let found = lookup(known, key, isShort)
    let shown = (if isShort: "-" else: "--") & key
    if found < 0:
      # Only names that would be accepted here: before any command, any
      # command's option; after one, the options of the commands reached.
      var names: seq[string]
      for o in (if path.len > 0: known else: all): names.add o.name
      var msg = "unknown option: " & shown
      if result.command.len > 0: msg.add " (for " & result.command & ")"
      var owners: seq[string]
      ownersOf(spec.commands, "", key, isShort, owners)
      if owners.len > 0: msg.add "; it is an option of " & owners.join(", ")
      return Parsed(status: psUnknownOption, command: result.command, error: msg,
                    suggestion: (if isShort or owners.len > 0: "" else: nearest(key, names)))
    let o = known[found]
    if o.value.len == 0:
      if hasVal:
        return Parsed(status: psUnexpectedValue, command: result.command,
                      error: shown & " takes no value")
      result.values.add (o.name, "true")
    else:
      if not hasVal and o.bare.len > 0:
        result.values.add (o.name, o.bare)
      elif not hasVal:
        return Parsed(status: psMissingValue, command: result.command,
                      error: shown & " needs a value " & o.value)
      else:
        result.values.add (o.name, val)
  for o in known:
    if o.required and not result.has(o.name):
      return Parsed(status: psMissingRequired, command: result.command,
                    error: "--" & o.name & " " & o.value & " is required" &
                      (if result.command.len > 0: " for " & result.command else: ""))
  result.status = psOk

# ---------------------------------------------------------------- rendering

proc optLabel(o: OptSpec): string {.raises: [].} =
  result = "--" & o.name
  if o.bare.len > 0: result.add "[=" & o.value & "]"
  elif o.value.len > 0: result.add "=" & o.value
  if o.short != '\0': result = "-" & $o.short & ", " & result

proc optNote(o: OptSpec): string {.raises: [].} =
  var parts: seq[string]
  if o.required: parts.add "required"
  if o.bare.len > 0: parts.add "alone: " & o.bare
  if o.default.len > 0: parts.add "default: " & o.default
  if o.env.len > 0: parts.add "env: " & o.env
  if parts.len > 0: result = " [" & parts.join(", ") & "]"

proc pad(s: string; w: int): string {.raises: [].} =
  s & repeat(' ', max(1, w - s.len + 2))

proc optLines(opts: seq[OptSpec]; view: HelpView): seq[string] {.raises: [].} =
  var w = 0
  for o in opts:
    if view == hvAll or o.tier == t1 or o.required: w = max(w, optLabel(o).len)
  for o in opts:
    if view == hvHuman and o.tier != t1 and not o.required: continue
    let mark = if view == hvAll: "[" & $o.tier & "] " else: ""
    result.add "  " & mark & pad(optLabel(o), w) & o.help & optNote(o)
    if view == hvAll and o.whenNeeded.len > 0:
      result.add "  " & repeat(' ', mark.len) & "  when: " & o.whenNeeded

type Shown = tuple[level: int, c: CmdSpec, label: string]

proc label(prefix: string; c: CmdSpec): string {.raises: [].} =
  result = prefix & " " & c.name
  if c.args.len > 0: result.add " " & c.args

proc walk(cs: seq[CmdSpec]; prefix: string; level, depth: int; view: HelpView;
          acc: var seq[Shown]) {.raises: [].} =
  ## The commands a help shows, in order: T1 only for a person, every tier
  ## otherwise, down to depth levels (0: every level).
  for c in cs:
    if view == hvHuman and c.tier != t1: continue
    acc.add (level, c, label(prefix, c))
    if depth == 0 or level < depth:
      walk(c.commands, prefix & " " & c.name, level + 1, depth, view, acc)

proc countAll(cs: seq[CmdSpec]): int {.raises: [].} =
  for c in cs: result += 1 + countAll(c.commands)

proc countWithin(cs: seq[CmdSpec]; depth: int): int {.raises: [].} =
  if depth <= 0: return 0
  for c in cs: result += 1 + countWithin(c.commands, depth - 1)

proc commandLines(shown: seq[Shown]; view: HelpView): seq[string] {.raises: [].} =
  var w = 0
  for s in shown: w = max(w, 2 * (s.level - 1) + s.label.len)
  for s in shown:
    let lead = repeat(' ', 2 * (s.level - 1))
    let mark = if view == hvAll: "[" & $s.c.tier & "] " else: ""
    result.add "  " & lead & mark & pad(s.label, w - lead.len) & s.c.help
    if view == hvAll and s.c.whenNeeded.len > 0:
      result.add "  " & lead & repeat(' ', mark.len) & "  when: " & s.c.whenNeeded
    if view == hvAll:
      for l in optLines(s.c.options, hvAll): result.add "    " & lead & l

proc renderJson(spec: CliSpec): string {.raises: [].}

proc render*(spec: CliSpec; view: HelpView; command = "";
             depth = DefaultHelpDepth): string {.raises: [].} =
  ## The help text for `view`. With `command` (its words, "plugin run"),
  ## the help of that command only. `depth` levels of commands are shown, 0 for every level.
  if view == hvJson: return renderJson(spec)
  var lines: seq[string]
  let (found, path) = spec.findPath(command)
  let at = if found: path else: @[]
  let kids = spec.childrenAt(at)
  var words: seq[string]
  block:
    var cs = spec.commands
    for k in at:
      words.add cs[k].name
      let next = cs[k].commands  # through a copy, as in childrenAt
      cs = next
  let where = spec.name & (if words.len > 0: " " & words.join(" ") else: "")
  var shown: seq[Shown]
  walk(kids, where, 1, depth, view, shown)
  if at.len > 0:
    let c = spec.nodeAt(at)
    lines.add "Usage: " & where &
      (if kids.len > 0: " <command>" elif c.args.len > 0: " " & c.args else: "") & " [options]"
    lines.add ""
    lines.add c.help
    if view == hvAll and c.whenNeeded.len > 0: lines.add "When: " & c.whenNeeded
    if shown.len > 0:
      lines.add ""
      lines.add "Commands:"
      lines.add commandLines(shown, view)
    # its own options first, then those of the commands above it, then the global ones
    var opts = c.options
    var cs = spec.commands
    var above: seq[seq[OptSpec]]
    for k in at[0 ..< at.high]:
      above.add cs[k].options
      let next = cs[k].commands  # through a copy, as in childrenAt
      cs = next
    for i in countdown(above.high, 0): opts.add above[i]
    opts.add spec.global
    let ol = optLines(opts, view)
    if ol.len > 0:
      lines.add ""
      lines.add "Options:"
      lines.add ol
  else:
    lines.add spec.name & " — " & spec.summary
    if shown.len > 0:
      lines.add ""
      lines.add "Commands:"
      lines.add commandLines(shown, view)
    let gl = optLines(spec.global, view)
    if gl.len > 0:
      lines.add ""
      lines.add (if spec.commands.len > 0: "Options (every command):" else: "Options:")
      lines.add gl
    if view == hvAll:
      if spec.env.len > 0:
        lines.add ""
        lines.add "Environment:"
        for e in spec.env:
          lines.add "  [" & $e.tier & "] " & e.name & "  " & e.help
          if e.whenNeeded.len > 0: lines.add "         when: " & e.whenNeeded
      if spec.exits.len > 0:
        lines.add ""
        lines.add "Exit codes:"
        for x in spec.exits: lines.add "  " & $x.code & "  " & x.meaning
  let hidden = countAll(kids) - shown.len
  if view == hvHuman:
    # point at every level when --help=all alone would still leave some out
    let deeper = if countAll(kids) > countWithin(kids, DefaultHelpDepth): ":0" else: ""
    lines.add ""
    if hidden > 0:
      lines.add $hidden & " more commands and every option: " & where & " --help=all" & deeper
    else:
      lines.add "Every option: " & where & " --help=all"
  elif hidden > 0:
    lines.add ""
    lines.add $hidden & " more commands below: " & where & " --help=all:0"
  lines.join("\n") & "\n"

proc toJson(o: OptSpec): JsonNode {.raises: [].} =
  result = %*{"name": o.name, "tier": $o.tier, "help": o.help}
  if o.short != '\0': result["short"] = %($o.short)
  if o.value.len > 0: result["value"] = %o.value
  if o.default.len > 0: result["default"] = %o.default
  if o.env.len > 0: result["env"] = %o.env
  if o.whenNeeded.len > 0: result["whenNeeded"] = %o.whenNeeded
  if o.required: result["required"] = %true
  if o.bare.len > 0: result["bare"] = %o.bare

proc toJson(c: CmdSpec): JsonNode {.raises: [].} =
  var opts = newJArray()
  for o in c.options: opts.add toJson(o)
  result = %*{"name": c.name, "tier": $c.tier, "help": c.help, "options": opts}
  if c.args.len > 0: result["args"] = %c.args
  if c.whenNeeded.len > 0: result["whenNeeded"] = %c.whenNeeded
  if c.commands.len > 0:
    var subs = newJArray()
    for s in c.commands: subs.add toJson(s)
    result["commands"] = subs

proc renderJson(spec: CliSpec): string {.raises: [].} =
  var cmds = newJArray()
  for c in spec.commands: cmds.add toJson(c)
  var glob = newJArray()
  for o in spec.global: glob.add toJson(o)
  var env = newJArray()
  for e in spec.env:
    var j = %*{"name": e.name, "tier": $e.tier, "help": e.help}
    if e.whenNeeded.len > 0: j["whenNeeded"] = %e.whenNeeded
    env.add j
  var exits = newJArray()
  for x in spec.exits: exits.add %*{"code": x.code, "meaning": x.meaning}
  let root = %*{"name": spec.name, "summary": spec.summary, "global": glob,
                "commands": cmds, "env": env, "exits": exits}
  root.pretty & "\n"

# ---------------------------------------------------------------- the usual ending

proc errorText*(p: Parsed; spec: CliSpec): string {.raises: [].} =
  ## The message to print for a failed parse, with the nearest name and where to look.
  result = spec.name & ": " & p.error
  if p.suggestion.len > 0:
    result.add "\n  did you mean " &
      (if p.status == psUnknownOption: "--" else: "") & p.suggestion & "?"
  result.add "\n  every command and option: " & spec.name & " --help=all"

proc handle*(spec: CliSpec; argv: seq[string]): Parsed {.raises: [].} =
  ## Parses argv; prints help and exits 0 for --help; prints the error and
  ## exits 2 for a bad command line. Returns only a psOk result.
  result = parse(spec, argv)
  case result.status
  of psOk: discard
  of psHelp:
    try: stdout.write render(spec, result.view, result.command, result.depth)
    except IOError: quit(1)
    quit(0)
  else:
    try: stderr.writeLine errorText(result, spec)
    except IOError: discard
    quit(2)
