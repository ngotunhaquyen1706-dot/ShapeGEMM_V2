#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-H0}"
IDS_DIR="${2:?Provide token IDs directory}"
case "$MODE" in
    H0) SCRIPT=06_run_h0.sh ;;
    H1) SCRIPT=07_run_h1.sh ;;
    *) echo "Invalid mode"; exit 1 ;;
esac
for N in 512 1024 2048; do
    echo "===== $MODE - $N TOKENS ====="
    bash "$ROOT/05_Scripts/$SCRIPT" "$IDS_DIR/ids_${N}.txt"
done
