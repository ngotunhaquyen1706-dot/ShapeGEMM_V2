#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
echo 'Official timed E4 is blocked with the shipped runner. It lacks paired persistent sessions, attention timing and prefill clock markers.' >&2
echo 'Verify the sealed workload plan with: python3 -B 05_Scripts/e4_workflow.py plan' >&2
exit 2
