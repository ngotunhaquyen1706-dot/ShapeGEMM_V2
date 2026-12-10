#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
sha256sum -c SHA256SUMS.txt
test "$(uname -m)" = aarch64
for cmd in python3 tar ldd; do command -v "$cmd" >/dev/null; done
mkdir -p runtime
tar -xzf 02_Software/bin_fixed.tar.gz -C runtime
source "$ROOT/05_Scripts/runner_env.sh"
ldd "$RUNNER" | tee runtime/ldd.log
if grep -q 'not found' runtime/ldd.log; then exit 1; fi
verify_model
python3 -B 04_Calibration/restore_frozen.py 04_Calibration
