# Tasks (`nim <task>`).
#
#   nim test     builds bin/tests/demo and runs every tests/external/test_*.nim
#   nim clean    removes the build outputs

import std/[os, strutils, algorithm]

proc testFiles(dir: string): seq[string] =
  for f in listFiles(dir):
    let name = f.extractFilename
    if name.startsWith("test_") and name.endsWith(".nim"): result.add f
  result.sort()

task test, "build the demo CLI and run the tests":
  mkDir("bin/tests")
  exec "nim c --hints:off -o:bin/tests/demo examples/demo.nim"
  for t in testFiles("tests/external"):
    echo "== " & t
    exec "nim c -r --hints:off " & t

task clean, "remove build outputs":
  for d in ["bin", "nimcache"]:
    rmDir(d)
