# nim-cli-tier

Declare a command line once, giving every command, option and environment variable a tier. The parser and three kinds of help come from that one declaration.

A `--help` that lists everything is more than a person can use. A `--help` cut down for a person leaves an AI agent stuck: it never learns where the state lives or how to recover. With tiers, each reader gets the help it needs.

| Tier | For whom | Shown by |
|---|---|---|
| T1 | what a person uses every day | `--help`, `--help=all` |
| T2 | advanced for a person, routine for an agent | `--help=all` |
| T3 | a person need not know it, an agent is stuck without it | `--help=all`, with a line "when:" |

`--help=json` prints the declaration as JSON.

The three tiers come from [a post by mizchi](https://x.com/mizchi/status/2133792097744670893), who proposed sorting the arguments of AI-written CLIs this way because there were too many of them: a `--help` showing T2 and above is more than a person can use, T1 alone is too coarse for an agent, so every subcommand and every argument needs its own tier.

## Use

```nim
import std/os
import cli_tier

const spec = CliSpec(
  name: "notes", summary: "keep notes",
  global: @[opt("data", t3, "Where the notes live", value = "<dir>",
                default = "~/.notes", env = "NOTES_DATA",
                whenNeeded = "list is empty although notes were added")],
  commands: @[
    cmd("add", t1, "Add a note", args = "<text>",
        options = @[opt("tag", t1, "Tag the note", value = "<tag>"),
                    opt("json", t2, "Print the note as JSON")]),
    cmd("reindex", t3, "Rebuild the index",
        whenNeeded = "list shows notes that were removed")])

assertSpec(spec)   # a declaration that breaks the rules does not compile

let p = spec.handle(commandLineParams())   # prints help and exits 0, or the error and exits 2
case p.command
of "add": addNote(p.positionals, tag = p.get("tag"), json = p.has("json"))
of "reindex": reindex(p.get("data", "~/.notes"))
```

Call `parse` instead of `handle` to deal with the result (`Parsed.status`) yourself. `default` and `env` are only shown in the help: the program passes the default to `get` and reads the variable itself.

## Choosing a tier

Ask in this order.

1. Does a person need it every day, with everything else left at its default? T1.
2. Does it combine, check or narrow a result (`--json`, filters, `--dry-run`, limits)? T2.
3. Is it where the state lives, recovery, force, or a known trap? T3. Write `whenNeeded` as the symptom ("list is empty although notes were added"), because a symptom is what an agent has when it looks.

An option that must be given is `required = true`. An option whose value may be left out (`--net` as well as `--net:nat`) names the value it then has with `bare = "nat"`; a value is given only after `=` or `:`, never as the next word.

## Behaviour

The tests name these rules.

- **CLITIER-01**: `--help` shows only T1 commands and options and ends by pointing at `--help=all`. It exits 0. The same holds for the help of one command.
- **CLITIER-02**: `--help=all` shows every command, option, variable and exit code with its tier; T3 entries have "when:".
- **CLITIER-03**: `--help=json` prints the whole declaration, with tiers and `whenNeeded`.
- **CLITIER-04**: an option that is not declared, or belongs to another command, is an error. It names the nearest option that would be accepted there, or the commands the option belongs to. `handle` exits 2.
- **CLITIER-05**: an unknown command is an error that names the nearest one.
- **CLITIER-06**: `validate` reports a T3 entry without `whenNeeded`, more than 7 T1 commands, more than 3 T1 options on one command or among the global ones, a name declared twice, a declared `--help`, and a command's option that repeats a global one.
- **CLITIER-07**: `assertSpec` stops compilation and names the broken rule.
- **CLITIER-08**: values are read from `--x=v`, `--x:v`, `--x v`, `-x v`, `-xv` and `-x=v`; flags cluster (`-vq`). A written empty value (`--x=`) is empty, not missing. `-` alone and everything after `--` are positionals. A value given to a flag, a missing value, and `--help=` with anything but `all` or `json` are errors.
- **CLITIER-10**: `cmd(..., commands = @[...])` puts commands under a command. Their names are read in turn; `Parsed.command` is the path joined by spaces (`"plugin run"`). A command's options also apply to the commands under it. An option of a command below, given to the one above, is an error naming its command. A command with commands under it and no name after it is itself the command.
- **CLITIER-11**: `--help` and `--help=all` show commands two levels down from where they are asked. `--help=all:N` shows N levels, `--help=all:0` every level; the rest are counted at the end. `--help=json` always has every level.
- **CLITIER-12**: `validate` also reports, at every level, a command with commands under it that declares positionals, an option that repeats one of a command above or a global one, more than 7 T1 commands under one command, and a name declared twice under one command.
- **CLITIER-09**: a `required` option appears in `--help` whatever its tier and does not count toward the T1 limit; leaving it out is an error. A flag or a T3 option cannot be required.
- **CLITIER-13**: an option with `bare` has that value when given alone and `v` when given `=v` or `:v`; it never takes the next word, and its short name alone leaves the following letters to other flags. `--x=` is an empty value. Help shows `--x[=<v>]` with `alone: <bare>`.

## Building

Nim 2.4 or later, no other dependency. The package is not on the nimble registry: put it beside your project and add this to your `nim.cfg`.

```
--path:"../nim-cli-tier/src"
```

```sh
nimble test
```

## License

Apache-2.0. See `LICENSE` and `NOTICE`.
