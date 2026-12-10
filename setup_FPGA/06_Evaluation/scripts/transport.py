"""Fail-closed transaction sequencing for a kernel-owned DMA transport.

The adapter owns MMIO, exclusive access, DMA allocation and completion checks.
All operations take the same absolute monotonic deadline. After an error it
must quarantine outstanding buffers until a coordinated recovery completes.
"""
import time

import axi


def wait_status(io, required, deadline):
    while time.monotonic() < deadline:
        status = io.read32(axi.STATUS)
        if status & 4:
            raise RuntimeError(f"ShapeGEMM accelerator error 0x{status:08x}")
        if status & required == required:
            return
        time.sleep(0.0001)
    raise TimeoutError(f"ShapeGEMM readiness 0x{required:x}")


def upload(io, words, deadline):
    frame = axi.coefficient_frame(words)
    if io.read32(axi.VERSION) != 0x00020001:
        raise RuntimeError("incorrect ShapeGEMM version")
    try:
        io.write32(axi.COEFF_CTRL, 1)
        io.send(frame, deadline)
        if io.read32(axi.COEFF_STATUS) != (1008 << 8) | 1:
            raise RuntimeError("coefficient loader count or framing error")
        io.write32(axi.COEFF_CTRL, 2)
        if io.read32(axi.COEFF_STATUS) != (1008 << 8) | 2:
            raise RuntimeError("coefficient commit failed")
    except Exception:
        io.quarantine()
        raise


def execute(io, tag, tokens, layer, head, profile, preload, remaining_q, make_a8, timeout):
    if not 0 < timeout < float("inf"):
        raise ValueError("expected a finite positive job timeout")
    job, model = axi.descriptor(tag, tokens, layer, head, profile)
    blocks = tokens // 32
    deadline = time.monotonic() + timeout
    try:
        wait_status(io, 32, deadline)
        io.write32(axi.JOB, job)
        io.write32(axi.MODEL, model)
        io.write32(axi.COMMAND, axi.CONFIG)
        for frame in preload:
            io.send(frame, deadline)
        wait_status(io, 8, deadline)

        qk_rx = io.arm_receive(16 * blocks + 136 * 32 * blocks * (blocks + 1) // 2, deadline)
        io.write32(axi.COMMAND, axi.START)
        io.send(remaining_q, deadline)
        qk = io.finish_receive(qk_rx, deadline)
        wait_status(io, 16, deadline)
        a8 = make_a8(axi.read_qk(qk, tag, blocks))
        av_rx = io.arm_receive(tokens * 272, deadline)
        io.write32(axi.COMMAND, axi.AV_START)
        io.send(a8, deadline)
        av = list(axi.read_av(io.finish_receive(av_rx, deadline), tag, tokens))
        wait_status(io, 2, deadline)
        if io.read32(axi.STATUS_JOB) != tag:
            raise RuntimeError("completed job ID mismatch")
        io.write32(axi.COMMAND, axi.CLEAR)
        return av
    except Exception:
        io.quarantine()
        raise

