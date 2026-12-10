#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if [[ "$(uname -m)" != aarch64 ]]; then
    echo 'BLOCKED: setup requires an AArch64 board.' >&2
    exit 2
fi
case "${1:-}" in
    ""|--fpga) ;;
    *) echo 'Usage: bash 05_Scripts/02_setup_environment.sh [--fpga]' >&2; exit 2 ;;
esac
sha256sum -c SHA256SUMS.txt --quiet
if [[ "${1:-}" == --fpga && "$(uname -r)" != 5.15.0-1027-xilinx-zynqmp ]]; then
    echo 'BLOCKED: wrong kernel release for FPGA. No kernel change attempted.' >&2
    exit 2
fi
model="${SHAPEGEMM_MODEL:-$ROOT/03_Model/qwen2.5-0.5b-instruct-q4_k_m.gguf}"
expected=74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db
actual="$(sha256sum "$model")"
if [[ "${actual%% *}" != "$expected" ]]; then
    echo 'BLOCKED: GGUF SHA-256 differs from the frozen model.' >&2
    exit 2
fi
# Conservative diagnostic admission margins, not measured KV260 peaks.
awk '/MemAvailable:/ { if ($2 >= 2097152) ok=1 } END { exit !ok }' /proc/meminfo ||
    { echo 'BLOCKED: reserve at least 2 GiB available RAM before starting.' >&2; exit 2; }
df -Pk . | awk 'NR==2 { if ($4 >= 524288) ok=1 } END { exit !ok }' ||
    { echo 'BLOCKED: reserve at least 512 MiB free for runtime, packages and logs.' >&2; exit 2; }
sudo apt-get update
sudo apt-get install -y --no-install-recommends python3 python3-venv kmod device-tree-compiler \
    binutils strace libgomp1 libstdc++6 tar util-linux
if [[ "${1:-}" == --fpga ]]; then
    headers="linux-headers-$(uname -r)"
    if [[ ! -r "/lib/modules/$(uname -r)/build/Module.symvers" ]]; then
        sudo apt-get install -y --no-install-recommends "$headers"
    fi
    sudo python3 -B "$ROOT/05_Scripts/board_preflight.py" abi
fi
python3 -m venv .venv
.venv/bin/python -B -c 'import csv, ctypes, fcntl, hashlib, json, struct, subprocess; assert struct.calcsize("=QIIII")==24'
.venv/bin/python -B 04_Calibration/verify_coefficients.py 04_Calibration
mkdir -p runtime
scratch="$(mktemp -d "$ROOT/runtime/.extract.XXXXXX")"
tar -xzf 02_Software/bin_fixed.tar.gz -C "$scratch"
name=kv260_software_v2_1_fixed
pkg="$scratch/$name"
(cd "$pkg" && sha256sum -c SHA256SUMS.txt --quiet)
bin="$pkg/bin"
for artifact in "$bin/shapegemm-e4" "$bin"/*.so.*.*; do
    readelf -h "$artifact" | awk '/Machine:/ && /AArch64/ { ok=1 } END { exit !ok }'
    LC_ALL=C ldd -v "$artifact" 2>&1 | tee -a "$scratch/ldd.log"
done
if grep -Ei 'not found|not a dynamic executable' "$scratch/ldd.log"; then
    echo "BLOCKED: missing dynamic dependencies. See $scratch/ldd.log" >&2
    exit 2
fi
if [[ -e "runtime/$name" ]]; then
    cmp "$pkg/SHA256SUMS.txt" "runtime/$name/SHA256SUMS.txt"
    (cd "runtime/$name" && sha256sum -c SHA256SUMS.txt --quiet)
    echo "Runtime already verified. New dependency log: $scratch/ldd.log"
else
    mv -T "$pkg" "runtime/$name"
    echo "Runtime installed. Dependency log: $scratch/ldd.log"
fi
