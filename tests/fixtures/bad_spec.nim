## Must not compile: a T3 option that does not say when it is needed.
import cli_tier
const spec = CliSpec(name: "bad", summary: "x",
  global: @[opt("force", t3, "Force it")])
assertSpec(spec)
