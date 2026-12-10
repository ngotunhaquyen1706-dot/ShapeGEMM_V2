#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FW="$ROOT/01_Firmware"
OV=/sys/kernel/config/device-tree/overlays
KERNEL="$(uname -r)"

test "$KERNEL" = 5.15.0-1027-xilinx-zynqmp
test "$(cat /sys/class/fpga_manager/fpga0/state)" = operating
test "$(cat "$OV/shapegemm-pl/status")" = applied
test ! -e "$OV/shapegemm-poll"

modinfo "$FW/shapegemm_poll.ko"
sudo cat /proc/iomem
read -rp "Da xac minh PL V2.1, clock/reset, DMA mapping, DT va module ABI/signature? (yes/no): " OK
test "$OK" = yes

sudo install -D -m 644 "$FW/shapegemm_poll.ko" "/lib/modules/$KERNEL/extra/shapegemm_poll.ko"
sudo depmod -a
sudo mkdir "$OV/shapegemm-poll"
sudo tee "$OV/shapegemm-poll/dtbo" < "$FW/shapegemm-poll.dtbo" >/dev/null
test "$(cat "$OV/shapegemm-poll/status")" = applied
sudo modprobe shapegemm_poll
test -c /dev/shapegemm-poll
ls -l /dev/shapegemm-poll
sudo dmesg | tail -30
echo "DRIVER LOAD CHECK PASS"
