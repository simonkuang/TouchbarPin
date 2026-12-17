#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
# Keep the installer self-contained and login-item changes user initiated.
if grep -niE 'sfltool|sftool|SMAppService|ServiceManagement|AuthorizationCreate|AuthorizationExecute|osascript|sudo|NSAppleScript|Process[[:space:]]*\(' Tools/Update.swift ||
   grep -niE 'sfltool|sftool' Sources/*.swift; then
    echo "Unexpected permission or external tool dependency in update path." >&2
    exit 1
fi
# Regression tripwires for the historical persistent-blackout incident.
# No runtime code should use the automatic brightness key.
if grep -nE '"DisplayBrightnessAuto"' Sources/*.swift Tools/*.swift ||
   grep -nF 'setProperty:withKey:andDisplay:' Tools/*.swift; then
    echo "Unexpected brightness API usage. See AGENTS.md." >&2
    exit 1
fi
mkdir -p build/tests
swiftc -module-cache-path build/ModuleCache Sources/PanelController.swift Sources/EngineStatus.swift Sources/WakeEvents.swift Tests/main.swift -o build/tests/panel
build/tests/panel "$@"
if [[ $# == 0 || " $* " == *" wake "* || " $* " == *" power "* || " $* " == *" override "* ]]; then
    swiftc -module-cache-path build/ModuleCache Sources/PanelController.swift Sources/EngineStatus.swift \
        Sources/WakeEvents.swift Sources/Engine.swift Tests/Engine/main.swift -o build/tests/engine
    build/tests/engine
fi
