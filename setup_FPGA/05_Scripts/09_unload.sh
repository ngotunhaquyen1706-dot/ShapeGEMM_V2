#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' 'TEARDOWN BLOCKED: the driver exports no trustworthy DMA-halted state after probe, release or remove.' >&2
printf '%s\n' 'No module, overlay or PL operation performed. Stop jobs, close polling descriptors and retain PL.' >&2
printf '%s\n' 'Use the documented controlled reboot with console available. See HUONG_DAN_CHAY_KV260.md.' >&2
exit 2
