## External tests of nim-cli-tier. CLITIER-01 to 13 name the rules of its behaviour.

import std/[unittest, osproc, strutils, json]
import cli_tier

const demoBin = "bin/tests/demo"

let spec = CliSpec(
  name: "demo", summary: "a demo of tiered help",
  global: @[
    opt("data", t3, "Where the state lives", value = "<dir>", default = "~/.demo",
        env = "DEMO_DATA", whenNeeded = "the command reads the wrong store"),
    opt("verbose", t2, "Say more", short = 'v')],
  commands: @[
    cmd("add", t1, "Add a note", args = "<text>",
        options = @[opt("tag", t1, "Tag the note", value = "<tag>", short = 't'),
                    opt("json", t2, "Print the note as JSON")]),
    cmd("list", t1, "List the notes"),
    cmd("reindex", t3, "Rebuild the index", whenNeeded = "list shows notes that were removed")],
  env: @[envVar("DEMO_DATA", t3, "Same as --data", whenNeeded = "the store is not in the default place")],
  exits: @[exitCode(0, "done"), exitCode(2, "the command line was wrong")])

proc run(args: string): tuple[output: string, exitCode: int] =
  execCmdEx(demoBin & " " & args)

suite "help for a person":
  # SPEC: CLITIER-01
  test "Given T1, T2 and T3 entries, When --help is read, Then only T1 commands and options appear":
    let h = render(spec, hvHuman)
    check "add" in h
    check "list" in h
    check "reindex" notin h
    check "--data" notin h
    check "--verbose" notin h

  # SPEC: CLITIER-01
  test "Given hidden entries, When --help is read, Then it ends by pointing at --help=all":
    let h = render(spec, hvHuman)
    check "1 more commands and every option: demo --help=all" in h

  # SPEC: CLITIER-01
  test "Given a command, When its --help is read, Then only its T1 options appear":
    let h = render(spec, hvHuman, "add")
    check "--tag=<tag>" in h
    check "--json" notin h
    check "--data" notin h

suite "help for an agent":
  # SPEC: CLITIER-02
  test "Given every tier, When --help=all is read, Then every command, option and variable appears with its tier":
    let h = render(spec, hvAll)
    for s in ["[T1] demo add <text>", "[T3] demo reindex", "[T3] --data=<dir>",
              "[T2] -v, --verbose", "[T2] --json", "[T3] DEMO_DATA", "Exit codes:"]:
      check s in h

  # SPEC: CLITIER-02
  test "Given a T3 entry, When --help=all is read, Then the symptom that calls for it follows it":
    let h = render(spec, hvAll)
    check "when: list shows notes that were removed" in h
    check "when: the command reads the wrong store" in h

  # SPEC: CLITIER-03
  test "Given a declaration, When --help=json is read, Then it is JSON with every entry and its tier":
    let j = parseJson(render(spec, hvJson))
    check j["commands"].len == 3
    check j["commands"][2]["tier"].getStr == "T3"
    check j["commands"][2]["whenNeeded"].getStr.len > 0
    check j["global"][0]["env"].getStr == "DEMO_DATA"

suite "reading the command line":
  # SPEC: CLITIER-04
  test "Given an option the declaration does not name, When parsed, Then it is an error with the nearest name":
    let p = parse(spec, @["add", "--tagg=x"])
    check p.status == psUnknownOption
    check p.suggestion == "tag"

  # SPEC: CLITIER-04
  test "Given another command's option, When parsed, Then it is an error":
    let p = parse(spec, @["list", "--tag=x"])
    check p.status == psUnknownOption

  # SPEC: CLITIER-04
  test "Given another command's option, When parsed, Then the error names that command and no name is suggested":
    for argv in [@["list", "--tag=x"], @["list", "-t", "x"]]:
      let p = parse(spec, argv)
      check p.error == "unknown option: " & argv[1].split('=')[0] & " (for list); it is an option of add"
      check p.suggestion == ""
    check parse(spec, @["--tag=x"]).error == "unknown option: --tag; it is an option of add"
    let shared = CliSpec(name: "x", commands: @[
      cmd("a", t1, "h", options = @[opt("json", t2, "h")]),
      cmd("b", t1, "h", options = @[opt("json", t2, "h")]),
      cmd("c", t1, "h")])
    check parse(shared, @["c", "--json"]).error == "unknown option: --json (for c); it is an option of a, b"

  # SPEC: CLITIER-04
  test "Given a misspelling near only another command's option, When parsed, Then no name this command refuses is suggested":
    check parse(spec, @["list", "--tagg=x"]).suggestion == ""
    check parse(spec, @["list", "--verbos"]).suggestion == "verbose"
    check parse(spec, @["--tagg=x"]).suggestion == "tag"

  # SPEC: CLITIER-04
  test "Given an undeclared option, When the CLI runs, Then it exits 2 and names --help=all":
    let (o, code) = run("add --tagg=x hello")
    check code == 2
    check "did you mean --tag?" in o
    check "demo --help=all" in o

  # SPEC: CLITIER-05
  test "Given an unknown command, When parsed, Then it is an error with the nearest command":
    let p = parse(spec, @["lsit"])
    check p.status == psUnknownCommand
    check p.suggestion == "list"

  # SPEC: CLITIER-08
  test "Given values in both forms and a flag, When parsed, Then each is read":
    let p = parse(spec, @["--data=/tmp/x", "add", "--tag", "red", "--json", "hello"])
    check p.status == psOk
    check p.command == "add"
    check p.get("data") == "/tmp/x"
    check p.get("tag") == "red"
    check p.has("json")
    check p.positionals == @["hello"]

  # SPEC: CLITIER-08
  test "Given a flag with a value or a value option without one, When parsed, Then it is an error":
    check parse(spec, @["add", "--json=yes"]).status == psUnexpectedValue
    check parse(spec, @["add", "--tag"]).status == psMissingValue

  # SPEC: CLITIER-08
  test "Given --help=<other>, When parsed, Then it is an error":
    check parse(spec, @["--help=everything"]).status == psBadHelpView

  # SPEC: CLITIER-01
  test "Given -h and no option that takes h, When parsed, Then it asks for the help for a person":
    let p = parse(spec, @["-h"])
    check p.status == psHelp
    check p.view == hvHuman

  # SPEC: CLITIER-01
  test "Given --help, When the CLI runs, Then it exits 0 with the T1 help":
    let (o, code) = run("--help")
    check code == 0
    check "reindex" notin o

  # SPEC: CLITIER-02
  test "Given --help=all after a command, When the CLI runs, Then that command's every option appears":
    let (o, code) = run("add --help=all")
    check code == 0
    check "[T2] --json" in o
    check "[T3] --data=<dir>" in o


  # SPEC: CLITIER-08
  test "Given a short option with its value in the next argument, When parsed, Then the value is read":
    let p = parse(spec, @["add", "-t", "red", "hello"])
    check p.status == psOk
    check p.get("tag") == "red"
    check p.positionals == @["hello"]

  # SPEC: CLITIER-08
  test "Given a short value attached and a flag cluster, When parsed, Then each is read":
    let p = parse(spec, @["-v", "add", "-tred"])
    check p.status == psOk
    check p.get("tag") == "red"
    check p.has("verbose")

  # SPEC: CLITIER-08
  test "Given one letter that is a flag in one command and takes a value in another, When parsed, Then the given command decides":
    let two = CliSpec(name: "two", summary: "s", commands: @[
      cmd("show", t1, "Show", args = "<id>", options = @[opt("json", t2, "As JSON", short = 'j')]),
      cmd("run", t1, "Run", options = @[opt("job", t2, "One job", value = "<job>", short = 'j')])])
    let asFlag = parse(two, @["show", "-j", "x1"])
    check asFlag.status == psOk
    check asFlag.has("json")
    check asFlag.positionals == @["x1"]
    let asValue = parse(two, @["run", "-j", "x1"])
    check asValue.status == psOk
    check asValue.get("job") == "x1"
    check parse(CliSpec(name: "two", summary: "s", commands: @[two.commands[1], two.commands[0]]),
                @["show", "-j", "x1"]).positionals == @["x1"]

  # SPEC: CLITIER-08
  test "Given an empty value written out, When parsed, Then it is an empty value, not a missing one":
    check parse(spec, @["add", "--tag="]).get("tag", "unset") == ""
    check parse(spec, @["add", "--tag", ""]).status == psOk
    check parse(spec, @["add", "--tag", ""]).has("tag")

  # SPEC: CLITIER-08
  test "Given - alone and arguments after --, When parsed, Then they are positionals":
    let p = parse(spec, @["add", "-", "--", "--json"])
    check p.status == psOk
    check p.positionals == @["-", "--json"]
    check not p.has("json")

suite "required options":
  let req = CliSpec(name: "r", summary: "s", commands: @[
    cmd("go", t1, "Go", options = @[
      opt("a", t1, "a", value = "<a>", required = true),
      opt("b", t1, "b", value = "<b>", required = true),
      opt("c", t2, "c", value = "<c>", required = true),
      opt("d", t1, "d"), opt("e", t1, "e"), opt("f", t1, "f")])])

  # SPEC: CLITIER-09
  test "Given required options beyond the T1 limit, When validated, Then they are not counted":
    check validate(req).len == 0

  # SPEC: CLITIER-09
  test "Given a required T2 option, When --help is read, Then it appears marked required":
    let h = render(req, hvHuman, "go")
    check "--c=<c>" in h
    check "required" in h

  # SPEC: CLITIER-09
  test "Given a required option left out, When parsed, Then it is an error naming it":
    let p = parse(req, @["go", "--a=1", "--b=2"])
    check p.status == psMissingRequired
    check "--c" in p.error
    check parse(req, @["go", "--a=1", "--b=2", "--c=3"]).status == psOk

  # SPEC: CLITIER-09
  test "Given a required flag or a required T3 option, When validated, Then each is reported":
    let s = CliSpec(name: "x", global: @[
      opt("f", t1, "f", required = true),
      opt("g", t3, "g", value = "<g>", required = true, whenNeeded = "w")])
    check validate(s).len == 2

suite "rules of the declaration":
  # SPEC: CLITIER-06
  test "Given a T3 option without whenNeeded, When validated, Then it is reported":
    let s = CliSpec(name: "x", global: @[opt("force", t3, "Force it")])
    check validate(s).len == 1

  # SPEC: CLITIER-06
  test "Given more T1 commands than the limit, When validated, Then it is reported":
    var s = CliSpec(name: "x")
    for i in 0 .. MaxT1Commands: s.commands.add cmd("c" & $i, t1, "h")
    check validate(s) == @[$(MaxT1Commands + 1) & " T1 commands; at most " & $MaxT1Commands]

  # SPEC: CLITIER-06
  test "Given more T1 options on a command than the limit, When validated, Then it is reported":
    var c = cmd("c", t1, "h")
    for i in 0 .. MaxT1Options: c.options.add opt("o" & $i, t1, "h")
    check validate(CliSpec(name: "x", commands: @[c])).len == 1

  # SPEC: CLITIER-06
  test "Given a duplicate, a reserved --help and an option shadowing a global, When validated, Then each is reported":
    let s = CliSpec(name: "x", global: @[opt("data", t2, "d")],
      commands: @[cmd("a", t1, "h", options = @[opt("data", t2, "d"), opt("help", t2, "h")]),
                  cmd("a", t1, "h")])
    check validate(s).len == 3

  # SPEC: CLITIER-06
  test "Given the demo declaration, When validated, Then nothing is reported":
    check validate(spec).len == 0

  # SPEC: CLITIER-07
  test "Given a declaration that breaks the rules, When compiled with assertSpec, Then compilation stops and names the rule":
    let (o, code) = execCmdEx("nim c --hints:off --path:src -o:bin/tests/bad tests/fixtures/bad_spec.nim")
    check code != 0
    check "does not say when it is needed" in o

# The whole text of the help is what people and agents read, so it is compared as a whole.
let full = CliSpec(
  name: "notes", summary: "keep notes",
  global: @[
    opt("data", t3, "Where the notes live", value = "<directory>", default = "~/.notes", env = "NOTES_DATA",
        whenNeeded = "list is empty although notes were added"),
    opt("quiet", t1, "Say less", short = 'q')],
  commands: @[
    cmd("add", t1, "Add a note", args = "<text>", whenNeeded = "a thought must not be lost",
        options = @[opt("tag", t1, "Tag the note", value = "<tag>", short = 't'),
                    opt("book", t2, "The book it goes to", value = "<book>", required = true,
                        whenNeeded = "there are two books")]),
    cmd("list", t1, "List the notes"),
    cmd("rebuild-index", t3, "Rebuild the index", whenNeeded = "list shows notes that were removed")],
  env: @[envVar("NOTES_DATA", t3, "Same as --data", whenNeeded = "the store is elsewhere"),
         envVar("NO_COLOR", t2, "Print without colour")],
  exits: @[exitCode(0, "done"), exitCode(2, "the command line was wrong")])
let bare = CliSpec(name: "bare", summary: "nothing to choose")
let single = CliSpec(name: "single", summary: "one job",
                     global: @[opt("out", t1, "Where to write", value = "<file>"), opt("dry-run", t2, "Write nothing")])

suite "the whole text of the help":
  # SPEC: CLITIER-01
  test "Given every kind of entry, When --help is read, Then this is the whole text":
    check render(full, hvHuman) == """
notes — keep notes

Commands:
  notes add <text>  Add a note
  notes list        List the notes

Options (every command):
  -q, --quiet  Say less

1 more commands and every option: notes --help=all
"""

  # SPEC: CLITIER-01, CLITIER-09
  test "Given a command with a required T2 option, When its --help is read, Then this is the whole text":
    check render(full, hvHuman, "add") == """
Usage: notes add <text> [options]

Add a note

Options:
  -t, --tag=<tag>  Tag the note
  --book=<book>    The book it goes to [required]
  -q, --quiet      Say less

Every option: notes add --help=all
"""

  # SPEC: CLITIER-02
  test "Given every kind of entry, When --help=all is read, Then this is the whole text":
    check render(full, hvAll) == """
notes — keep notes

Commands:
  [T1] notes add <text>     Add a note
         when: a thought must not be lost
      [T1] -t, --tag=<tag>  Tag the note
      [T2] --book=<book>    The book it goes to [required]
             when: there are two books
  [T1] notes list           List the notes
  [T3] notes rebuild-index  Rebuild the index
         when: list shows notes that were removed

Options (every command):
  [T3] --data=<directory>  Where the notes live [default: ~/.notes, env: NOTES_DATA]
         when: list is empty although notes were added
  [T1] -q, --quiet         Say less

Environment:
  [T3] NOTES_DATA  Same as --data
         when: the store is elsewhere
  [T2] NO_COLOR  Print without colour

Exit codes:
  0  done
  2  the command line was wrong
"""

  # SPEC: CLITIER-02
  test "Given a command, When its --help=all is read, Then this is the whole text":
    check render(full, hvAll, "add") == """
Usage: notes add <text> [options]

Add a note
When: a thought must not be lost

Options:
  [T1] -t, --tag=<tag>     Tag the note
  [T2] --book=<book>       The book it goes to [required]
         when: there are two books
  [T3] --data=<directory>  Where the notes live [default: ~/.notes, env: NOTES_DATA]
         when: list is empty although notes were added
  [T1] -q, --quiet         Say less
"""

  # SPEC: CLITIER-01, CLITIER-02
  test "Given a CLI without commands or options, When its help is read, Then no heading stands over nothing":
    check render(bare, hvHuman) == "bare — nothing to choose\n\nEvery option: bare --help=all\n"
    check render(bare, hvAll) == "bare — nothing to choose\n"
    let only = CliSpec(name: "only", summary: "s", commands: @[cmd("go", t1, "Go")])
    check render(only, hvHuman, "go") == "Usage: only go [options]\n\nGo\n\nEvery option: only go --help=all\n"
    check render(only, hvAll, "go") == "Usage: only go [options]\n\nGo\n"

  # SPEC: CLITIER-01
  test "Given a CLI without commands, When --help is read, Then its options stand alone":
    check render(single, hvHuman) == """
single — one job

Options:
  --out=<file>  Where to write

Every option: single --help=all
"""

  # SPEC: CLITIER-03
  test "Given every kind of entry, When --help=json is read, Then this is the whole object, with only the keys that were declared":
    check parseJson(render(full, hvJson)) == %*{
      "name": "notes", "summary": "keep notes",
      "global": [
        {"name": "data", "tier": "T3", "help": "Where the notes live", "value": "<directory>", "default": "~/.notes",
         "env": "NOTES_DATA", "whenNeeded": "list is empty although notes were added"},
        {"name": "quiet", "tier": "T1", "help": "Say less", "short": "q"}],
      "commands": [
        {"name": "add", "tier": "T1", "help": "Add a note", "args": "<text>", "whenNeeded": "a thought must not be lost",
         "options": [
           {"name": "tag", "tier": "T1", "help": "Tag the note", "short": "t", "value": "<tag>"},
           {"name": "book", "tier": "T2", "help": "The book it goes to", "value": "<book>", "required": true,
            "whenNeeded": "there are two books"}]},
        {"name": "list", "tier": "T1", "help": "List the notes", "options": []},
        {"name": "rebuild-index", "tier": "T3", "help": "Rebuild the index", "options": [],
         "whenNeeded": "list shows notes that were removed"}],
      "env": [
        {"name": "NOTES_DATA", "tier": "T3", "help": "Same as --data", "whenNeeded": "the store is elsewhere"},
        {"name": "NO_COLOR", "tier": "T2", "help": "Print without colour"}],
      "exits": [{"code": 0, "meaning": "done"}, {"code": 2, "meaning": "the command line was wrong"}]}

  # SPEC: CLITIER-01
  test "Given --help, When the CLI runs, Then it ends there and the program does not go on":
    let (o, code) = run("--help")
    check code == 0
    check "command=" notin o

suite "more ways to write the command line":
  # SPEC: CLITIER-08
  test "Given the first declared option before the command, When its value is the next argument, Then the value is read":
    let p = parse(spec, @["--data", "/tmp/x", "list"])
    check p.status == psOk
    check p.command == "list"
    check p.get("data") == "/tmp/x"

  # SPEC: CLITIER-08
  test "Given a CLI without commands, When arguments are given, Then they are positionals":
    let p = parse(single, @["a", "--out=x", "b"])
    check p.status == psOk
    check p.command == ""
    check p.positionals == @["a", "b"]

  # SPEC: CLITIER-08
  test "Given a short option with = or :, When parsed, Then what follows is the value":
    check parse(spec, @["add", "-t=red"]).get("tag") == "red"
    check parse(spec, @["add", "-t:red"]).get("tag") == "red"

  # SPEC: CLITIER-08
  test "Given a short option whose value is missing or that takes none, When parsed, Then it is an error":
    check parse(spec, @["add", "-t"]).status == psMissingValue
    check parse(spec, @["list", "-v=1"]).status == psUnexpectedValue

  # SPEC: CLITIER-08
  test "Given flags in one cluster, When parsed, Then each is read":
    let two = CliSpec(name: "x", global: @[opt("a", t1, "a", short = 'a'), opt("b", t1, "b", short = 'b')])
    let p = parse(two, @["-ab"])
    check p.status == psOk
    check p.has("a")
    check p.has("b")

  # SPEC: CLITIER-08
  test "Given an option repeated, When read, Then getAll has every value in order and get the last":
    let p = parse(spec, @["add", "--tag=a", "--data=d", "--tag=b"])
    check p.getAll("tag") == @["a", "b"]
    check p.get("tag") == "b"

  # SPEC: CLITIER-04
  test "Given a short name written with two dashes, When parsed, Then it is not declared":
    check parse(spec, @["add", "--t=red"]).status == psUnknownOption

  # SPEC: CLITIER-04
  test "Given a long name with three letters left out, When parsed, Then the nearest name is still found, and a far one is not":
    let s = CliSpec(name: "x", global: @[opt("interpolation", t1, "h")])
    check parse(s, @["--interplatn"]).suggestion == "interpolation"
    check parse(s, @["--zzz"]).suggestion == ""

  # SPEC: CLITIER-01
  test "Given an option that takes -h, When -h is given, Then it is that option and not the help":
    let s = CliSpec(name: "x", global: @[opt("host", t1, "h", value = "<host>", short = 'h')])
    check parse(s, @["-h=example.org"]).get("host") == "example.org"

suite "every rule of the declaration":
  # SPEC: CLITIER-06
  test "Given one broken rule at a time, When validated, Then exactly that one is reported":
    proc g(o: varargs[OptSpec]): CliSpec = CliSpec(name: "x", global: @o)
    proc c(o: varargs[CmdSpec]): CliSpec = CliSpec(name: "x", commands: @o)
    for (s, word) in [
        (g(opt("", t1, "h")), "must be non-empty"),
        (g(opt("-x", t1, "h")), "without dashes"),
        (g(opt("a", t1, "h"), opt("a", t1, "h")), "declared twice"),
        (g(opt("a", t1, "")), "has no help"),
        (c(cmd("", t1, "h")), "has no name"),
        (c(cmd("a", t1, "")), "has no help"),
        (c(cmd("a", t3, "h")), "does not say when it is needed"),
        (CliSpec(name: "x", env: @[envVar("A", t3, "h")]), "T3 variable A")]:
      let errs = validate(s)
      check errs.len == 1
      check errs.len > 0 and word in errs[0]

  # SPEC: CLITIER-06
  test "Given the limit of T1 commands and a T2 variable without whenNeeded, When validated, Then nothing is reported":
    var s = CliSpec(name: "x", env: @[envVar("A", t2, "h")])
    for i in 1 .. MaxT1Commands: s.commands.add cmd("c" & $i, t1, "h")
    check validate(s).len == 0

let tree = CliSpec(name: "app", summary: "s",
  global: @[opt("verbose", t2, "Say more", short = 'v')],
  commands: @[
    cmd("add", t1, "Add", args = "<text>"),
    cmd("plugin", t1, "Plugins", options = @[opt("dir", t2, "Where plugins live", value = "<dir>")], commands = @[
      cmd("run", t1, "Run a plugin", args = "<name>", options = @[opt("config", t1, "Its config", value = "<file>")]),
      cmd("list", t1, "List plugins"),
      cmd("cache", t2, "The plugin cache", commands = @[
        cmd("clear", t3, "Clear it", whenNeeded = "a plugin runs an old version")])])])

suite "commands under commands":
  # SPEC: CLITIER-10
  test "Given commands under a command, When the words name a path, Then the command is that path and its options are read":
    let p = parse(tree, @["plugin", "run", "--config=c", "x"])
    check p.status == psOk
    check p.command == "plugin run"
    check p.get("config") == "c"
    check p.positionals == @["x"]
    check parse(tree, @["plugin", "cache", "clear"]).command == "plugin cache clear"

  # SPEC: CLITIER-10
  test "Given an option of a command, When it is given before or after a command under it, Then the command under it takes it":
    check parse(tree, @["plugin", "--dir", "d", "run", "x"]).get("dir") == "d"
    check parse(tree, @["plugin", "run", "--dir=d", "x"]).get("dir") == "d"

  # SPEC: CLITIER-10
  test "Given an option of a command below, When given to the command above, Then it is an error naming its command":
    let p = parse(tree, @["plugin", "--config=c"])
    check p.status == psUnknownOption
    check p.error == "unknown option: --config (for plugin); it is an option of plugin run"

  # SPEC: CLITIER-10
  test "Given a command with commands under it, When no word follows it, Then the command is that command":
    let p = parse(tree, @["plugin"])
    check p.status == psOk
    check p.command == "plugin"

  # SPEC: CLITIER-10
  test "Given an unknown word under a command, When parsed, Then it is an unknown command with the nearest one under that command":
    let p = parse(tree, @["plugin", "rnu"])
    check p.status == psUnknownCommand
    check p.error == "unknown command: plugin rnu"
    check p.suggestion == "run"

  # SPEC: CLITIER-11
  test "Given --help with or without a depth, When parsed, Then the depth is 2 unless all:N gives it, and 0 means every level":
    check parse(tree, @["--help"]).depth == 2
    check parse(tree, @["--help=all"]).depth == 2
    let three = parse(tree, @["plugin", "--help=all:3"])
    check three.view == hvAll
    check three.depth == 3
    check three.command == "plugin"
    check parse(tree, @["--help=all:0"]).depth == 0
    for bad in ["--help=all:", "--help=all:x", "--help=all:-1", "--help=all:1000"]:
      check parse(tree, @[bad]).status == psBadHelpView

  # SPEC: CLITIER-11
  test "Given three levels, When --help is read, Then two levels of T1 commands appear and the rest are counted":
    check render(tree, hvHuman) == """
app — s

Commands:
  app add <text>           Add
  app plugin               Plugins
    app plugin run <name>  Run a plugin
    app plugin list        List plugins

2 more commands and every option: app --help=all:0
"""

  # SPEC: CLITIER-11
  test "Given three levels, When --help=all is read, Then two levels appear with their options and the deeper ones are counted":
    check render(tree, hvAll) == """
app — s

Commands:
  [T1] app add <text>           Add
  [T1] app plugin               Plugins
      [T2] --dir=<dir>  Where plugins live
    [T1] app plugin run <name>  Run a plugin
        [T1] --config=<file>  Its config
    [T1] app plugin list        List plugins
    [T2] app plugin cache       The plugin cache

Options (every command):
  [T2] -v, --verbose  Say more

1 more commands below: app --help=all:0
"""

  # SPEC: CLITIER-11
  test "Given a depth of 0 or 1, When --help=all is read, Then every level or one level appears":
    let every = render(tree, hvAll, depth = 0)
    check "[T3] app plugin cache clear" in every
    check "when: a plugin runs an old version" in every
    check "more commands below" notin every
    let one = render(tree, hvAll, depth = 1)
    check "app plugin run" notin one
    check "4 more commands below: app --help=all:0" in one

  # SPEC: CLITIER-11
  test "Given a command with commands under it, When its --help is read, Then its commands appear two levels down":
    check render(tree, hvHuman, "plugin") == """
Usage: app plugin <command> [options]

Plugins

Commands:
  app plugin run <name>  Run a plugin
  app plugin list        List plugins

2 more commands and every option: app plugin --help=all
"""

  # SPEC: CLITIER-11
  test "Given commands under commands, When --help=json is read, Then every level is there":
    let j = parseJson(render(tree, hvJson))
    check j["commands"][1]["commands"][2]["commands"][0]["name"].getStr == "clear"
    check not j["commands"][0].hasKey("commands")

  # SPEC: CLITIER-12
  test "Given the tree, When validated, Then nothing is reported":
    check validate(tree).len == 0

  # SPEC: CLITIER-12
  test "Given one broken rule of the tree at a time, When validated, Then exactly that one is reported":
    proc c(o: varargs[CmdSpec]): CliSpec = CliSpec(name: "x", global: @[opt("g", t2, "h")], commands: @o)
    var many = cmd("p", t1, "h")
    for i in 0 .. MaxT1Commands: many.commands.add cmd("c" & $i, t1, "h")
    for (s, says) in [
        (c(cmd("p", t1, "h", args = "<a>", commands = @[cmd("q", t1, "h")])), "command p has commands, so it cannot take <a>"),
        (c(cmd("p", t1, "h", options = @[opt("o", t2, "h")], commands = @[cmd("q", t1, "h", options = @[opt("o", t2, "h")])])),
         "command p q: --o is also an option of p"),
        (c(cmd("p", t1, "h", commands = @[cmd("q", t1, "h", options = @[opt("g", t2, "h")])])), "command p q: --g is also a global option"),
        (c(cmd("p", t1, "h", commands = @[cmd("q", t3, "h")])), "T3 command p q does not say when it is needed"),
        (c(cmd("p", t1, "h", commands = @[cmd("q", t1, "h"), cmd("q", t1, "h")])), "command p q is declared twice"),
        (c(many), "under p: " & $(MaxT1Commands + 1) & " T1 commands; at most " & $MaxT1Commands)]:
      check validate(s) == @[says]


suite "an option whose value may be left out":
  let k = CliSpec(name: "k",
    global: @[opt("net", t1, "Network", value = "<mode>", bare = "nat", short = 'n'),
              opt("verbose", t2, "Say more", short = 'v')],
    commands: @[cmd("run", t1, "Run an image", args = "<image>")])

  # SPEC: CLITIER-13
  test "Given --net alone, When parsed, Then it has the bare value and the next word stays the command":
    let p = parse(k, @["--net", "run", "img"])
    check p.status == psOk
    check p.get("net") == "nat"
    check p.command == "run"
    check p.positionals == @["img"]

  # SPEC: CLITIER-13
  test "Given --net=v and --net:v, When parsed, Then it has v":
    check parse(k, @["--net=none", "run"]).get("net") == "none"
    check parse(k, @["--net:none", "run"]).get("net") == "none"

  # SPEC: CLITIER-13
  test "Given --net= with nothing after the sign, When parsed, Then its value is empty, not the bare one":
    let p = parse(k, @["--net=", "run"])
    check p.status == psOk
    check p.has("net")
    check p.get("net", "unset") == ""

  # SPEC: CLITIER-13
  test "Given the short name, When parsed alone, with a sign or in a cluster, Then it is read like the long one":
    check parse(k, @["-n", "run"]).get("net") == "nat"
    check parse(k, @["-n=none", "run"]).get("net") == "none"
    check parse(k, @["-n:none", "run"]).get("net") == "none"
    let c = parse(k, @["-nv", "run"])
    check c.status == psOk
    check c.get("net") == "nat"
    check c.get("verbose") == "true"

  # SPEC: CLITIER-13
  test "Given the option, When help is read, Then it shows the value may be left out and what it then means":
    let h = render(k, hvHuman)
    check "-n, --net[=<mode>]" in h
    check "alone: nat" in h
    check parseJson(render(k, hvJson))["global"][0]["bare"].getStr == "nat"

  # SPEC: CLITIER-13
  test "Given a bare value on an option that takes no value, When validated, Then exactly that is reported":
    let s = CliSpec(name: "x", global: @[opt("net", t2, "h", bare = "nat")])
    check validate(s) == @["global: option --net has a bare value, so it must take a value"]
