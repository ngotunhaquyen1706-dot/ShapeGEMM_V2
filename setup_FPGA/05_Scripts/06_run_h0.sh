#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/05_Scripts/runner_env.sh"
test "$(uname -m)" = aarch64
verify_model
mode=H0
if [[ $(basename "$0") == 07_run_h1.sh ]]; then mode=H1; fi
ids="$(realpath "${1:?Usage: run script ids.txt [threads]}")"
threads="${2:-4}"
if [[ "$mode" == H1 ]]; then
    python3 -B "$ROOT/04_Calibration/restore_frozen.py" "$ROOT/04_Calibration"
    test -c /dev/shapegemm-poll
    sudo env LLAMA_SHAPEGEMM_CALIBRATION="$ROOT/04_Calibration/calibration.txt" \
        LLAMA_SHAPEGEMM_PROFILE=2 "$RUNNER" "$mode" "$MODEL" "$ids" "$threads" prefill 0 /dev/null 1
else
    "$RUNNER" "$mode" "$MODEL" "$ids" "$threads" prefill 0 /dev/null 1
fi
