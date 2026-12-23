# shellcheck shell=bash
# Shared helpers for local simulator smoke tests on Linux using simbox + x86sim.

SIMBOX=${SIMBOX:-$(command -v simbox || echo "$HOME/code/simbox/.venv/bin/simbox")}
export SWIFTLY_HOME_DIR=${X86SIM_SWIFTLY_HOME_DIR:-$HOME/.local/share/x86sim-dev/no-swiftly}
X86SIM=${X86SIM:-$HOME/.local/share/simbox/engine/x86sim/current/x86sim.AppImage}
DEVICE=${DEVICE:-iphone-duo}
XCODEGEN=${XCODEGEN:-$(command -v xcodegen || echo "$HOME/.local/share/omarchy-apple-dev/xcodegen/current/xcodegen")}
lock=${PULSR_SIM_LOCK:-${IOS_SIM_LOCK:-$HOME/.cache/ios-sim.lock}}

local_sim_init() {
  out=$(realpath -m "${OUT:-$(dirname "$0")/../build/$1}")
  script=$(realpath "$0")
  cd "$(dirname "$script")/.." || exit
  DERIVED=${DERIVED:-$HOME/.cache/pulsr-derived/$(sha256sum <<< "$PWD" | cut -c1-12)}
}

require_tools() {
  local tool
  for tool in "$@"; do
    [[ -x "$tool" ]] || { echo "Missing $tool" >&2; exit 1; }
  done
}

hold_sim_lock() {
  local status=0
  if [[ -z "${PULSR_SIM_LOCKED_SINCE:-}" ]]; then
    mkdir -p "$(dirname "$lock")"
    flock -n "$lock" true || echo "Waiting for another simulator job ($lock)"
    OUT=$out PULSR_SIM_LOCKED_SINCE=$(date +%s) flock -o -w 2700 -E 75 "$lock" bash "$script" "$@" || status=$?
    (( status != 75 )) || echo "Another simulator job still holds $lock after 45 minutes" >&2
    exit "$status"
  fi
  mark=$SECONDS
}

report_lock_wait() {
  [[ -z "${PULSR_SIM_LOCK_REPORTED:-}" ]] || return 0
  export PULSR_SIM_LOCK_REPORTED=1
  local waited=$(($(date +%s) - PULSR_SIM_LOCKED_SINCE))
  (( waited < 2 )) || echo "- Took the simulator lock ($((waited / 60))m $((waited % 60))s)"
}

step() {
  local took=$((SECONDS - mark))
  mark=$SECONDS
  echo "- $1 ($((took / 60))m $((took % 60))s)"
}

device_state() {
  timeout 120 "$SIMBOX" native devices --json | jq -r --arg name "${1:-$DEVICE}" '.[] | select(.name == $name) | .state'
}

start_device() {
  local name=${1:-$DEVICE} preset=${2:-iphone-duo} state
  state=$(device_state "$name")
  if [[ -z "$state" ]]; then
    timeout 600 "$SIMBOX" native create "$name" --preset "$preset" --gpu auto
    state=$(device_state "$name")
  fi
  [[ "$state" == running ]] || timeout 1900 "$SIMBOX" native boot "$name" --timeout 1500 --wait-slot 300 \
    || { echo "Could not boot $name: see the error above"; exit 1; }
}
