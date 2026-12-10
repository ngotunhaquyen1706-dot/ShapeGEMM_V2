"""Exercise the version register and optionally an explicitly pinned coefficient upload."""
import argparse
import hashlib
import json
import struct
import time
from pathlib import Path

import axi
import transport
from linux_poll import LinuxPollingTransport


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--device", default="/dev/shapegemm-poll")
    parser.add_argument("--table", type=Path)
    parser.add_argument("--sha256")
    parser.add_argument("--timeout", type=float, default=5.0)
    args = parser.parse_args()
    if not 0 < args.timeout <= 60 or bool(args.table) != bool(args.sha256):
        parser.error("supply a timeout in (0, 60] seconds and provide --table with --sha256")
    words = None
    if args.table:
        frame = args.table.read_bytes()
        if len(frame) != 8064 or hashlib.sha256(frame).hexdigest() != args.sha256:
            parser.error("coefficient size or SHA256 mismatch")
        words = struct.unpack("<1008Q", frame)

    with LinuxPollingTransport(args.device) as io:
        version = io.read32(axi.VERSION)
        if version != 0x00020001:
            raise RuntimeError(f"unexpected accelerator version {version:#x}")
        if words is not None:
            transport.upload(io, words, time.monotonic() + args.timeout)
        print(json.dumps({"version": f"{version:#010x}", "dma_mode": "polling",
                          "coefficient_upload_verified": words is not None,
                          "coefficient_sha256": args.sha256}))


if __name__ == "__main__":
    main()

