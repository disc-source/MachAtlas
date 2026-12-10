#!/usr/bin/env bash
# Drives the real app through its GUI flows (see UI_FLOWS.md). Needs Accessibility permission for
# the terminal. Don't use the mouse or keyboard while it runs.
#
#   scripts/ui_flows.sh [shots-dir]                 flows on the sample binary
#   scripts/ui_flows.sh --calculator [shots-dir]    flows on macOS Calculator, a large real binary
#
# Screenshots go to shots-dir (default .build/ui-shots, or .build/ui-shots-calculator).
set -euo pipefail
cd "$(dirname "$0")/.."

suite=flows
if [[ "${1:-}" == "--calculator" ]]; then
    suite=calculator_flows
    shift
fi
shots="${1:-.build/ui-shots$([[ $suite == flows ]] || echo -calculator)}"

swift build --product MachAtlas
# swiftc only allows top-level code in main.swift, so each suite is built as main.swift beside the
# shared runner.
src=.build/ui-src/$suite
mkdir -p "$src"
cp scripts/ui/runner.swift "$src/runner.swift"
cp "scripts/ui/$suite.swift" "$src/main.swift"
swiftc -O "$src/runner.swift" "$src/main.swift" -o ".build/ui-$suite"
pkill -x MachAtlas 2>/dev/null || true
".build/ui-$suite" "$shots"
