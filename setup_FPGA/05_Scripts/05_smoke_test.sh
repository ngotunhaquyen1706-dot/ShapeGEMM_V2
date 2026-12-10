#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CAL="$ROOT/04_Calibration"
source "$ROOT/05_Scripts/runner_env.sh"
python3 -B "$CAL/restore_frozen.py" "$CAL"
test "$(uname -m)" = aarch64
test -c /dev/shapegemm-poll
hash="$(sha256sum "$CAL/coefficients.bin" | cut -d' ' -f1)"
sudo "$RUNNER" --probe-fpga /dev/shapegemm-poll
sudo python3 -B "$ROOT/06_Evaluation/scripts/smoke_polling.py" --table "$CAL/coefficients.bin" --sha256 "$hash"
echo 'VERSION and coefficient DMA/COMMIT checked. Run both inference smoke modes separately.'
