#!/usr/bin/env bash
# Runs the Swift Testing suites. With only the Command Line Tools installed (no Xcode),
# Testing.framework lives outside the default search paths, so point the compiler and linker at it.
set -euo pipefail
cd "$(dirname "$0")/.."

ARGS=()
if [[ "$(xcode-select -p)" == *CommandLineTools* ]]; then
  F="$(xcode-select -p)/Library/Developer/Frameworks"
  L="$(xcode-select -p)/Library/Developer/usr/lib"
  ARGS=(-Xswiftc "-F$F" -Xlinker "-F$F" -Xlinker -rpath -Xlinker "$F" -Xlinker -rpath -Xlinker "$L")
fi

swift test "${ARGS[@]}" "$@"
