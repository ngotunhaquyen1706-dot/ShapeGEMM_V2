"""Direct-register AXI DMA sequencing against an exclusive kernel adapter.

The allocator must return a DMA bus address and enforce addressability and the
mapping lifetime. Its sync methods implement ownership and memory barriers.
"""
import time

MM2S, S2MM = 0x00, 0x30
ERRORS = 0x4070
IRQ_W1C = 0x7000


class SimpleDMA:
    def __init__(self, adapter, tx_buffer, rx_buffer):
        self.adapter = adapter
        self.buffers = {MM2S: tx_buffer, S2MM: rx_buffer}
        self.active = {}
        self.usable = False

    def initialize(self, deadline):
        if self.active:
            raise RuntimeError("DMA recovery must be coordinated with wrapper reset")
        self.adapter.write_dma32(MM2S, 4)
        while self.adapter.read_dma32(MM2S) & 4:
            if time.monotonic() >= deadline:
                raise TimeoutError("DMA reset timeout")
            time.sleep(0.0001)
        for channel in self.buffers:
            self.adapter.write_dma32(channel + 4, IRQ_W1C)
            self.adapter.write_dma32(channel, 1)
        self.usable = True

    def start(self, channel, length):
        buf = self.buffers[channel]
        address = buf.dma_address
        if not self.usable or channel in self.active:
            raise RuntimeError("DMA channel unavailable")
        if not (0 <= address and address + length <= 2**31 and
                0 < length < 2**26 and length <= buf.capacity and
                address % 8 == 0 and length % 8 == 0):
            raise ValueError("invalid DMA address/length")
        status = self.adapter.read_dma32(channel + 4)
        if status & (ERRORS | 1):
            raise RuntimeError(f"DMA unavailable 0x{status:08x}")
        self.adapter.write_dma32(channel + 4, IRQ_W1C)
        self.adapter.write_dma32(channel + 0x18, address)
        buf.sync_for_device(length)
        self.active[channel] = length
        self.adapter.write_dma32(channel + 0x28, length)

    def finish(self, channel, deadline):
        length = self.active[channel]
        while time.monotonic() < deadline:
            status = self.adapter.read_dma32(channel + 4)
            if status & (ERRORS | 1):
                raise RuntimeError(f"DMA channel 0x{channel:x} status 0x{status:08x}")
            if status & 0x1002 == 0x1002:
                actual = self.adapter.read_dma32(channel + 0x28) if channel == S2MM else length
                if not 0 < actual <= length or actual % 8:
                    raise RuntimeError("invalid completed DMA length")
                self.buffers[channel].sync_for_cpu(actual)
                self.adapter.write_dma32(channel + 4, IRQ_W1C)
                del self.active[channel]
                return actual
            time.sleep(0.0001)
        raise TimeoutError(f"DMA channel 0x{channel:x} timeout")


class BoardTransport:
    """Connect the phase protocol to an exclusive kernel MMIO/buffer adapter."""

    def __init__(self, adapter, tx_buffer, rx_buffer, deadline):
        self.adapter = adapter
        self.dma = SimpleDMA(adapter, tx_buffer, rx_buffer)
        try:
            self.dma.initialize(deadline)
        except Exception:
            self.quarantine()
            raise

    def read32(self, offset):
        return self.adapter.read_accelerator32(offset)

    def write32(self, offset, value):
        self.adapter.write_accelerator32(offset, value)

    def send(self, frame, deadline):
        if not self.dma.usable or MM2S in self.dma.active:
            raise RuntimeError("MM2S buffer unavailable")
        tx = self.dma.buffers[MM2S]
        if len(frame) > tx.capacity or time.monotonic() >= deadline:
            raise ValueError("MM2S frame exceeds buffer or deadline")
        tx.write(frame)
        self.dma.start(MM2S, len(frame))
        self.dma.finish(MM2S, deadline)

    def arm_receive(self, capacity, deadline):
        if time.monotonic() >= deadline:
            raise TimeoutError("S2MM arm deadline")
        self.dma.start(S2MM, capacity)
        return S2MM

    def finish_receive(self, ticket, deadline):
        if ticket != S2MM:
            raise ValueError("invalid S2MM ticket")
        size = self.dma.finish(S2MM, deadline)
        return self.dma.buffers[S2MM].read(size)

    def quarantine(self):
        self.dma.usable = False
        self.adapter.quarantine()

