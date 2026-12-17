#!/bin/bash
# Launches Containers in demo mode and captures each screen.
# Usage: scripts/screenshots.sh path/to/Containers.app output-folder
set -euo pipefail
APP="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
mkdir -p "$2"
OUT="$(cd "$2" && pwd)"
shot() {
  local name="$1"; shift
  rm -f "$OUT/$name.png"
  # The app saves its own window (no screen recording permission needed) and quits.
  open -n -W -a "$APP" --args -demo -ApplePersistenceIgnoreState YES -NSQuitAlwaysKeepsWindows NO \
    -demoSnapshot "$OUT/$name.png" "$@" &
  local pid=$!
  for _ in $(seq 1 40); do
    sleep 1
    kill -0 "$pid" 2>/dev/null || break
  done
  pkill -x Containers 2>/dev/null || true
  if [ -f "$OUT/$name.png" ]; then echo "captured $name"; else echo "FAILED $name"; cat "$OUT/$name.png.txt" 2>/dev/null || true; fi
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
