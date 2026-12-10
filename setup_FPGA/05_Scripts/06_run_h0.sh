#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/runtime/kv260_software_v2_1_fixed/bin"
MODEL="$ROOT/03_Model/Qwen2.5-0.5B-Instruct-Q4_K_M.gguf"
IDS="${1:?Usage: 06_run_h0.sh ids.txt}"
test -f "$MODEL"
test -f "$IDS"
mkdir -p "$ROOT/07_Results"
"$BIN/shapegemm-e4" H0 "$MODEL" "$IDS" 4 prefill 0 /dev/null 3 2>&1 | tee "$ROOT/07_Results/H0_$(date +%Y%m%d_%H%M%S).log"
