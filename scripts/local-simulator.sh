#!/usr/bin/env bash
# Simulator smoke test on Linux: builds Pulsr (iOS + embedded Watch app) with x86sim's Xcode,
# verifies the bundle, runs it in demo mode on iphone-duo via simbox, and captures a screenshot.
# Usage: scripts/local-simulator.sh [--stop] [--build-only|--no-build]
set -euo pipefail
# shellcheck source=scripts/lib/local-sim.sh
source "$(dirname "$(realpath "$0")")/lib/local-sim.sh"

stop_device=false
build=true
run=true
for arg in "$@"; do
  case $arg in
    --stop) stop_device=true ;;
    --build-only) run=false ;;
    --no-build) build=false ;;
    -h|--help) sed -n '2,4p' "$(realpath "$0")"; exit 0 ;;
    *) echo "Unknown argument: $arg" >&2; exit 2 ;;
  esac
done

bundle=dev.rudek.pulsr

local_sim_init local-simulator
require_tools "$SIMBOX" "$X86SIM" "$XCODEGEN"

hold_sim_lock "$@"
report_lock_wait
mkdir -p "$out"

phone() {
  local seconds=$1
  shift
  timeout "$seconds" "$X86SIM" --phone "$DEVICE" "$@"
}

if [[ "$build" == true ]]; then
  timeout 120 "$XCODEGEN" generate --quiet
  step 'Generated Pulsr.xcodeproj'

  timeout 1800 "$X86SIM" tool xcodebuild build -project Pulsr.xcodeproj -scheme Pulsr -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$DERIVED" \
    COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' \
    > "$out/build.log" 2>&1 \
    || { grep -E 'error:|BUILD FAILED' "$out/build.log" | head -40 || true; echo "Build failed, log: $out/build.log"; exit 1; }
  step 'Built Pulsr with embedded PulsrWatch'
fi

ios_app="$DERIVED/Build/Products/Debug-iphonesimulator/Pulsr.app"
[[ -d "$ios_app" ]] || { echo "No build at $ios_app: run without --no-build first"; exit 1; }
[[ -d "$ios_app/Watch/PulsrWatch.app" ]] || { echo 'The iOS app does not embed PulsrWatch.app'; exit 1; }
[[ "$run" == true ]] || exit 0

start_device
phone 60 status_bar override --time 9:41 >/dev/null 2>&1 || true
timeout 600 "$SIMBOX" native install "$DEVICE" "$ios_app" >/dev/null
phone 60 privacy grant all "$bundle" >/dev/null || true
step 'Booted and installed'

data=$(phone 60 get_app_container "$bundle" data)
marker="$data/tmp/pulsr-ready"
rm -f "$marker"
running() {
  phone 60 pidof "$bundle" >/dev/null 2>&1
}
phone 180 launch --terminate-running-process "$bundle" -PulsrDemoMode YES >/dev/null || true
waited=0
until [[ -f "$marker" ]]; do
  if (( waited >= 90 )) || { (( waited % 5 == 4 )) && ! running; }; then
    break
  fi
  sleep 1
  waited=$((waited + 1))
done
sleep 4
if [[ ! -f "$marker" ]] || ! running; then
  echo 'Pulsr did not render within 90s, or exited early. On screen:'
  phone 60 snapshot | head -n 20 || true
  phone 120 logs "$bundle" --lines 40 --translator 15 || true
  exit 1
fi
step 'Launched and rendered Pulsr'

timeout 90 "$SIMBOX" native screenshot "$DEVICE" --out "$out/iphone-duo.png" >/dev/null \
  || echo 'Warning: no screenshot'
step 'Screenshot'
echo "Screenshot: $out/iphone-duo.png"

if [[ "$stop_device" == true ]]; then
  timeout 300 "$SIMBOX" native stop "$DEVICE" >/dev/null
  step 'Stopped the device'
fi
