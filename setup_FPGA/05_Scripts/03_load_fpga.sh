#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FW="$ROOT/01_Firmware"
OV=/sys/kernel/config/device-tree/overlays

test "$(uname -r)" = 5.15.0-1027-xilinx-zynqmp
test -d "$OV"
test -f /sys/firmware/devicetree/base/__symbols__/fpga_full
test ! -e "$OV/shapegemm-pl"
test ! -e "$OV/shapegemm-poll"
test ! -e /dev/shapegemm-poll

lsmod
sudo cat /proc/iomem
xmutil listapps
read -rp "Da go firmware/driver cu va xac minh MMIO khong xung dot? (yes/no): " OK
test "$OK" = yes

sudo install -m 644 "$FW/shapegemm_v2_1.bit.bin" /lib/firmware/
sudo mkdir "$OV/shapegemm-pl"
sudo tee "$OV/shapegemm-pl/dtbo" < "$FW/shapegemm-pl.dtbo" >/dev/null
cat "$OV/shapegemm-pl/status"
test "$(cat "$OV/shapegemm-pl/status")" = applied
cat /sys/class/fpga_manager/fpga0/state
test "$(cat /sys/class/fpga_manager/fpga0/state)" = operating
echo "PL LOAD CHECK PASS"
