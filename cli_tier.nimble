# Package
version       = "0.1.0"
author        = "Gods & Golem, Inc."
description   = "Declare a CLI's commands and options once, each with a tier (T1/T2/T3); derive the parser and the help for a person, for an agent and for a machine"
license       = "Apache-2.0"
srcDir        = "src"

# Dependencies
requires "nim >= 2.4.0"

task test, "Run the test suite":
  exec "nim test"
