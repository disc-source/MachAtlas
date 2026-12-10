#!/usr/bin/env bash
# Drives the real app through every GUI flow (see UI_FLOWS.md). Needs Accessibility permission
# for the terminal. Screenshots go to ${1:-.build/ui-shots}.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --product MachAtlas
swiftc -O scripts/ui/flows.swift -o .build/ui-flows
pkill -x MachAtlas 2>/dev/null || true
.build/ui-flows "${1:-.build/ui-shots}"
