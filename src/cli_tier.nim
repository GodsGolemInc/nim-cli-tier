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

  CmdSpec* = object
    name*: string
    tier*: Tier
    args*: string        ## positional synopsis such as "<file>..."
    help*: string
    whenNeeded*: string
    options*: seq[OptSpec]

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
    command*: string            ## "" when the CLI has no subcommands or none was given
    values*: seq[(string, string)] ## (long name, value); a flag has value "true"
    positionals*: seq[string]
    error*: string              ## what went wrong, for a person
    suggestion*: string         ## nearest declared name, "" when nothing is close

const
  MaxT1Commands* = 7  ## more than this and a person cannot hold the list
  MaxT1Options* = 3   ## per command, and separately for the global options

proc opt*(name: string; tier: Tier; help: string; value = ""; default = "";
          env = ""; whenNeeded = ""; short = '\0'; required = false): OptSpec {.raises: [].} =
  ## The tier is a required argument: an option cannot be declared without one.
  OptSpec(name: name, short: short, tier: tier, value: value, help: help,
          default: default, env: env, whenNeeded: whenNeeded, required: required)

proc cmd*(name: string; tier: Tier; help: string; args = "";
          options: seq[OptSpec] = @[]; whenNeeded = ""): CmdSpec {.raises: [].} =
  CmdSpec(name: name, tier: tier, args: args, help: help,
          whenNeeded: whenNeeded, options: options)

proc envVar*(name: string; tier: Tier; help: string; whenNeeded = ""): EnvSpec {.raises: [].} =
  EnvSpec(name: name, tier: tier, help: help, whenNeeded: whenNeeded)

proc exitCode*(code: int; meaning: string): ExitSpec {.raises: [].} =
  ExitSpec(code: code, meaning: meaning)

# ---------------------------------------------------------------- validation

proc validate*(spec: CliSpec): seq[string] {.raises: [].} =
  ## Every way the declaration breaks the rules (CLITIER-06, CLITIER-09).
  ## Empty when it keeps them.
  proc checkOpts(where: string; opts: seq[OptSpec]; errs: var seq[string]) =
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
      if o.required and o.tier == t3:
        errs.add where & ": required option --" & o.name & " cannot be T3; a person must see it"
    if nT1 > MaxT1Options:
      errs.add where & ": " & $nT1 & " T1 options; at most " & $MaxT1Options

  checkOpts("global", spec.global, result)
  var globalNames = initHashSet[string]()
  for o in spec.global: globalNames.incl o.name
  var seen = initHashSet[string]()
  var nT1 = 0
  for c in spec.commands:
    if c.name.len == 0: result.add "a command has no name"
    if c.name in seen: result.add "command " & c.name & " is declared twice"
    seen.incl c.name
    if c.help.len == 0: result.add "command " & c.name & " has no help"
    if c.tier == t3 and c.whenNeeded.len == 0:
      result.add "T3 command " & c.name & " does not say when it is needed"
    if c.tier == t1: inc nT1
    checkOpts("command " & c.name, c.options, result)
    for o in c.options:
      if o.name in globalNames:
        result.add "command " & c.name & ": --" & o.name & " is also a global option"
  if nT1 > MaxT1Commands:
    result.add $nT1 & " T1 commands; at most " & $MaxT1Commands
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

proc findCmd(spec: CliSpec; name: string): int {.raises: [].} =
  for i, c in spec.commands:
    if c.name == name: return i
  -1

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

proc optionsFor(spec: CliSpec; cmdIdx: int): seq[OptSpec] {.raises: [].} =
  result = spec.global
  if cmdIdx >= 0: result.add spec.commands[cmdIdx].options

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

proc ownersOf(spec: CliSpec; key: string; isShort: bool): seq[string] {.raises: [].} =
  ## The commands that declare the option.
  for c in spec.commands:
    if lookup(c.options, key, isShort) >= 0: result.add c.name

proc parse*(spec: CliSpec; argv: seq[string]): Parsed {.raises: [].} =
  ## Reads argv against the declaration. The first positional is the command
  ## when the CLI has commands. Options may come before or after it.
  ##
  ## - `--x=v`, `--x:v` and `--x v` give x the value v; v may be empty (`--x=`, `--x ""`)
  ## - `-x v`, `-xv`, `-x=v` and `-x:v` likewise; flags cluster (`-vq`)
  ## - `-` alone is a positional (standard input); after `--` everything is positional
  ## - a value option at the end of argv with nothing after it is missing its value
  var all: seq[OptSpec] = spec.global
  for c in spec.commands: all.add c.options
  var cmdIdx = -1
  # (name, value, hasValue, isShort, shown)
  var seen: seq[tuple[key, val: string, hasVal, isShort: bool]]
  var i = 0
  var onlyPositionals = false
  proc takesValue(key: string; isShort: bool): bool =
    # Two commands may use one name for a flag and for a value option, so the
    # command, once it is known, decides. Before it, any command's option will do.
    if cmdIdx >= 0:
      let own = spec.optionsFor(cmdIdx)
      let k = lookup(own, key, isShort)
      if k >= 0: return own[k].value.len > 0
    let k = lookup(all, key, isShort)
    k >= 0 and all[k].value.len > 0
  while i < argv.len:
    let a = argv[i]
    inc i
    if onlyPositionals or a == "-" or a.len == 0 or a[0] != '-':
      if spec.commands.len > 0 and cmdIdx < 0 and not onlyPositionals:
        cmdIdx = spec.findCmd(a)
        if cmdIdx < 0:
          var names: seq[string]
          for c in spec.commands: names.add c.name
          return Parsed(status: psUnknownCommand, command: a,
                        error: "unknown command: " & a,
                        suggestion: nearest(a, names))
        result.command = a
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
      elif body != "help" and takesValue(body, false) and i < argv.len:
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
        if k != "h" and takesValue(k, true):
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

  let known = spec.optionsFor(cmdIdx)
  var takenH = false
  for o in known:
    if o.short == 'h': takenH = true
  for (key, val, hasVal, isShort) in seen:
    if (not isShort and key == "help") or (isShort and key == "h" and not takenH):
      let view = case val
        of "": hvHuman
        of "all": hvAll
        of "json": hvJson
        else:
          return Parsed(status: psBadHelpView, command: result.command,
                        error: "--help takes nothing, =all or =json, not =" & val)
      result.status = psHelp
      result.view = view
      return
  for (key, val, hasVal, isShort) in seen:
    let found = lookup(known, key, isShort)
    let shown = (if isShort: "-" else: "--") & key
    if found < 0:
      # Only names that would be accepted here: before the command is given, any
      # command's option; after it, the options of that command.
      var names: seq[string]
      for o in (if cmdIdx >= 0: known else: all): names.add o.name
      var msg = "unknown option: " & shown
      if result.command.len > 0: msg.add " (for " & result.command & ")"
      let owners = spec.ownersOf(key, isShort)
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
      if not hasVal:
        return Parsed(status: psMissingValue, command: result.command,
                      error: shown & " needs a value " & o.value)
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
  if o.value.len > 0: result.add "=" & o.value
  if o.short != '\0': result = "-" & $o.short & ", " & result

proc optNote(o: OptSpec): string {.raises: [].} =
  var parts: seq[string]
  if o.required: parts.add "required"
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

proc cmdLine(spec: CliSpec; c: CmdSpec): string {.raises: [].} =
  result = spec.name & " " & c.name
  if c.args.len > 0: result.add " " & c.args

proc renderJson(spec: CliSpec): string {.raises: [].}

proc render*(spec: CliSpec; view: HelpView; command = ""): string {.raises: [].} =
  ## The help text for `view`. With `command`, the help of that command only.
  if view == hvJson: return renderJson(spec)
  var lines: seq[string]
  let idx = spec.findCmd(command)
  if idx >= 0:
    let c = spec.commands[idx]
    lines.add "Usage: " & cmdLine(spec, c) & " [options]"
    lines.add ""
    lines.add c.help
    if view == hvAll and c.whenNeeded.len > 0: lines.add "When: " & c.whenNeeded
    let ol = optLines(c.options & spec.global, view)
    if ol.len > 0:
      lines.add ""
      lines.add "Options:"
      lines.add ol
  else:
    lines.add spec.name & " — " & spec.summary
    if spec.commands.len > 0:
      lines.add ""
      lines.add "Commands:"
      var w = 0
      for c in spec.commands:
        if view == hvAll or c.tier == t1: w = max(w, cmdLine(spec, c).len)
      for c in spec.commands:
        if view == hvHuman and c.tier != t1: continue
        let mark = if view == hvAll: "[" & $c.tier & "] " else: ""
        lines.add "  " & mark & pad(cmdLine(spec, c), w) & c.help
        if view == hvAll and c.whenNeeded.len > 0:
          lines.add "  " & repeat(' ', mark.len) & "  when: " & c.whenNeeded
        if view == hvAll:
          for l in optLines(c.options, hvAll): lines.add "    " & l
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
  if view == hvHuman:
    var hidden = 0
    if idx < 0:   # the help of one command points at that command, whatever else is hidden
      for c in spec.commands:
        if c.tier != t1: inc hidden
    lines.add ""
    if hidden > 0:
      lines.add $hidden & " more commands and every option: " & spec.name & " --help=all"
    else:
      lines.add "Every option: " & spec.name &
        (if idx >= 0: " " & command else: "") & " --help=all"
  lines.join("\n") & "\n"

proc toJson(o: OptSpec): JsonNode {.raises: [].} =
  result = %*{"name": o.name, "tier": $o.tier, "help": o.help}
  if o.short != '\0': result["short"] = %($o.short)
  if o.value.len > 0: result["value"] = %o.value
  if o.default.len > 0: result["default"] = %o.default
  if o.env.len > 0: result["env"] = %o.env
  if o.whenNeeded.len > 0: result["whenNeeded"] = %o.whenNeeded
  if o.required: result["required"] = %true

proc renderJson(spec: CliSpec): string {.raises: [].} =
  var cmds = newJArray()
  for c in spec.commands:
    var opts = newJArray()
    for o in c.options: opts.add toJson(o)
    var j = %*{"name": c.name, "tier": $c.tier, "help": c.help, "options": opts}
    if c.args.len > 0: j["args"] = %c.args
    if c.whenNeeded.len > 0: j["whenNeeded"] = %c.whenNeeded
    cmds.add j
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
    try: stdout.write render(spec, result.view, result.command)
    except IOError: quit(1)
    quit(0)
  else:
    try: stderr.writeLine errorText(result, spec)
    except IOError: discard
    quit(2)
