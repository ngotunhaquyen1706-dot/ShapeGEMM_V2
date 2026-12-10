#!/bin/bash
set -euo pipefail
echo "===== SYSTEM ====="
uname -a
cat /etc/os-release
free -h
df -h /
ldd --version | head -1
echo "===== FPGA ====="
cat /sys/class/fpga_manager/fpga0/state
command -v xmutil >/dev/null && xmutil listapps || true
echo "===== DRIVER ====="
lsmod | grep -E 'gemm|dma' || true
echo "===== OVERLAY ====="
ls -ld /sys/kernel/config/device-tree/overlays || true
echo "===== MMIO ====="
sudo cat /proc/iomem | grep -iE 'a0000000|a0010000|gemm|dma' || true
echo "===== KERNEL ABI ====="
test "$(uname -m)" = aarch64
test "$(uname -r)" = 5.15.0-1027-xilinx-zynqmp
echo "SYSTEM ABI CHECK PASS"
