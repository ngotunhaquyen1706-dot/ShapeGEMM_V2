#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
sha256sum -c SHA256SUMS.txt
sudo apt-get update
sudo apt-get install -y python3 python3-venv python3-pip libgomp1 libstdc++6 kmod device-tree-compiler
python3 -m venv .venv
.venv/bin/python -m pip install numpy
mkdir -p runtime 07_Results
tar -xzf 02_Software/bin_fixed.tar.gz -C runtime
BIN="$ROOT/runtime/kv260_software_v2_1_fixed/bin"
ldd "$BIN/shapegemm-e4"
echo "ENVIRONMENT SETUP DONE"
