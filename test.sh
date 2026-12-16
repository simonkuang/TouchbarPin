#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
# Regression tripwires for the historical persistent-blackout incident.
# No runtime code should use the automatic brightness key.
if grep -nE '"DisplayBrightnessAuto"' Sources/*.swift Tools/*.swift ||
   grep -nF 'setProperty:withKey:andDisplay:' Tools/*.swift; then
    echo "Unexpected brightness API usage. See AGENTS.md." >&2
    exit 1
fi
mkdir -p build/tests
swiftc -module-cache-path build/ModuleCache Sources/PanelController.swift Sources/EngineStatus.swift Tests/main.swift -o build/tests/panel
build/tests/panel "$@"
