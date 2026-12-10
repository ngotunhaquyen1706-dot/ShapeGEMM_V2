#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/runtime/kv260_software_v2_1_fixed/bin"
sudo "$BIN/shapegemm-e4" --probe-fpga /dev/shapegemm-poll
sudo "$ROOT/.venv/bin/python" "$ROOT/06_Evaluation/scripts/smoke_polling.py"
echo "VERSION PROBE PASS"
