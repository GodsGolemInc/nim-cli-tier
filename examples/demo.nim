## A small CLI declared with nim-cli-tier, for the external tests.
import std/os
import cli_tier

const spec = CliSpec(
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

assertSpec(spec)

when isMainModule:
  let p = spec.handle(commandLineParams())
  echo "command=", p.command, " tag=", p.get("tag"), " json=", p.has("json"),
       " data=", p.get("data", "~/.demo"), " args=", p.positionals
