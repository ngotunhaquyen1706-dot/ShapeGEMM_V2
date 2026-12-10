#!/usr/bin/env bash
set -euo pipefail
OV=/sys/kernel/config/device-tree/overlays
test "$(uname -m)" = aarch64
# rmmod refuses a busy driver. Stop here if any handle remains open.
if grep -q '^shapegemm_poll ' /proc/modules; then
    sudo rmmod shapegemm_poll
fi
if grep -q '^shapegemm_poll ' /proc/modules || [[ -e /dev/shapegemm-poll ]]; then
    echo 'Driver or device is still active. Leave overlays and PL in place.' >&2
    exit 1
fi
if [[ -d "$OV/shapegemm-poll" ]]; then sudo rmdir "$OV/shapegemm-poll"; fi
if [[ -d "$OV/shapegemm-pl" ]]; then sudo rmdir "$OV/shapegemm-pl"; fi
echo 'Driver and handoff overlays removed.'
