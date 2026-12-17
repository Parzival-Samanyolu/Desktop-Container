#!/bin/bash
# Launches Containers in demo mode and captures each screen.
# Usage: scripts/screenshots.sh path/to/Containers.app output-folder
set -euo pipefail
APP="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
OUT="$2"
mkdir -p "$OUT"
BIN="$APP/Contents/MacOS/Containers"
WINDOW_ID_TOOL="$(mktemp -d)/window-id"
swiftc -O "$(dirname "$0")/window-id.swift" -o "$WINDOW_ID_TOOL"

shot() {
  local name="$1"; shift
  # Launch through LaunchServices so the app activates like a normal launch.
  open -n -a "$APP" --args -demo -ApplePersistenceIgnoreState YES -NSQuitAlwaysKeepsWindows NO "$@"
  local wid=""
  for _ in $(seq 1 30); do
    sleep 1
    if wid="$("$WINDOW_ID_TOOL" Containers)"; then break; fi
    wid=""
  done
  sleep 3  # let the demo data load and animations settle
  wid="$("$WINDOW_ID_TOOL" Containers || true)"
  if [ -n "$wid" ]; then
    screencapture -x -o -l "$wid" "$OUT/$name.png"
  else
    echo "No window found for $name; capturing the screen"
    screencapture -x "$OUT/$name.png"
  fi
  osascript -e 'quit app "Containers"' >/dev/null 2>&1 || true
  sleep 2
  pkill -x Containers 2>/dev/null || true
  sleep 1
  echo "captured $name"
}

shot 01-containers          -onboardingComplete YES -demoSection containers
shot 02-containers-dark     -onboardingComplete YES -demoSection containers -AppleInterfaceStyle Dark
shot 03-container-overview  -onboardingComplete YES -demoSection containers -demoOpen web -demoTab overview
shot 04-container-logs      -onboardingComplete YES -demoSection containers -demoOpen web -demoTab logs
shot 05-container-files     -onboardingComplete YES -demoSection containers -demoOpen web -demoTab files
shot 06-images              -onboardingComplete YES -demoSection images
shot 07-volume-files        -onboardingComplete YES -demoSection volumes -demoOpen site
shot 08-volumes             -onboardingComplete YES -demoSection volumes
shot 09-networks            -onboardingComplete YES -demoSection networks
shot 10-disk-usage          -onboardingComplete YES -demoSection diskUsage
shot 11-engine              -onboardingComplete YES -demoSection system
shot 12-onboarding          -onboardingComplete NO -demoMissingCLI YES
