#!/bin/bash
set -euo pipefail
OV=/sys/kernel/config/device-tree/overlays

if grep -q '^shapegemm_poll ' /proc/modules; then
    sudo rmmod shapegemm_poll
fi
if grep -q '^shapegemm_poll ' /proc/modules; then
    echo "ERROR: Driver still loaded"
    exit 1
fi
if [ -d "$OV/shapegemm-poll" ]; then
    sudo rmdir "$OV/shapegemm-poll"
fi
if [ -d "$OV/shapegemm-pl" ]; then
    sudo rmdir "$OV/shapegemm-pl"
fi
echo "UNLOAD DONE"
