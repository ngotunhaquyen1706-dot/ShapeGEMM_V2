#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
exec python3 -B "$ROOT/05_Scripts/board_preflight.py" capture "${1:-before-pl}"
