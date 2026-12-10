import ctypes
import struct
import time
import unittest
from unittest.mock import Mock

import attention
import axi
import dma
import head_job
import linux_poll
import metrics
import preprocess


class HostTests(unittest.TestCase):
    def test_representative_scale_boundary(self):
        for peak, code, lane in (
            (0, 1, 0),
            (0.0001, 1, 127),
            (127 / 65536, 1, 127),
            (-1.5 * 127 / 65536, 2, -127),
            (2.5 * 127 / 65536, 2, 127),
            (3000, 1048575, 127),
        ):
            with self.subTest(peak=peak):
                scale, lanes = preprocess.representatives([[peak] * 64] * 32)[0]
                self.assertEqual((scale, lanes), (code, [lane] * 64))
                frame = axi.representative(False, 3, scale, lanes)
                self.assertEqual(len(frame), 96)
                for segment in range(4):
                    header, *payload = struct.unpack_from("<Q16b", frame, segment * 24)
                    self.assertEqual(header, scale << 12 | segment << 10 | 3 << 4)
                    self.assertEqual(payload, [lane] * 16)
        with self.assertRaises(ValueError):
            axi.representative(False, 3, 0, [127] * 64)
        threshold = attention.threshold((0, 0, 0), 0, -3)
        self.assertEqual(threshold, 147456)
        scores = [attention.p5_score(dot, 1, 1048575) for dot in (20, 21, 29, 64 * 127**2)]
        self.assertEqual(scores, [2, 3, 4, 129032])
        self.assertEqual([s * 49152 >= threshold for s in scores], [False, True, True, True])

    def test_coefficients(self):
        self.assertEqual(axi.coefficient_word(2.5 / 16384, -1.5 / 4096), 0x02fffffe)
        self.assertEqual(axi.coefficient_word(3, -4096), 0x7fff800000)
        with self.assertRaises(ValueError):
            axi.coefficient_frame([])

    def test_descriptor_and_transpose(self):
        self.assertEqual(axi.descriptor(7, 2048, 23, 13, 2), (0x18000007, 0x05b70000))
        tile = [(row + channel * 2) % 127 for row in range(32) for channel in range(64)]
        frame = axi.operands(2, [tile])
        self.assertEqual(len(frame), 2560)
        self.assertEqual(list(frame[8:40]), list(range(32)))
        self.assertEqual(list(frame[1288:1320]), list(range(64, 96)))

    def test_output_tags_signed_and_keep(self):
        tag = 19
        frame = struct.pack("<QQ", tag << 2 | 1 << 24, 1)
        for row in range(32):
            header = 1 | tag << 2 | row << 54
            if row == 31:
                header |= 7 << 59
            frame += struct.pack("<Q32i", header, *([-127] * 32))
        records = list(axi.read_qk(frame, tag, 1))
        self.assertEqual(len(records), 33)
        self.assertEqual(records[-1][-1][0], -127)
        self.assertEqual(struct.unpack_from("<Q", axi.a8_record(records[-1][-2], [0] * 32))[0],
                         4 | tag << 3 | 31 << 49)
        scales = [None] * 32
        a8 = head_job.f3_frame(records, 1, [1], scales)
        self.assertEqual(struct.unpack_from("<32B", a8, 8), (127,) + (0,) * 31)
        self.assertAlmostEqual(scales[-1], 1 / (127 * 32))
        with self.assertRaises(ValueError):
            list(axi.read_qk(frame, tag + 1, 1))

    def test_f3_causal_and_global_max(self):
        codes, scale = attention.f3_row(32, [0, 31, 32, 33], [0, 0, 8, 100], 1, [1, 1])
        self.assertEqual(codes, [47, 47, 127, 0])
        self.assertAlmostEqual(scale, 1 / 221)
        self.assertEqual(attention.output_row([8] * 64, 0.25, [0.5] * 64), [1] * 64)

    def test_p5(self):
        self.assertEqual(attention.p5_score(-1, 4096, 1024), 0)
        self.assertEqual(attention.p5_score(-3, 4096, 1024), -2)
        self.assertEqual(attention.p5_score(64 * 127**2, 1048575, 1048575), 8388607)
        self.assertEqual(attention.threshold((1, 1, 1), 16384, 0), 49152)

    def test_oracle_and_energy(self):
        row = metrics.oracle_row(4, 0b11011, [0, 1, 2, 0, 0], [0.5, 0.6] + [0] * 30)
        self.assertEqual((row["fp"], row["fn"], row["top_block_miss_count"], row["severe_gt_050_count"]), (1, 1, 1, 1))
        self.assertEqual(metrics.prefill_energy([(0, 1), (2000000000, 3)], 500000000, 1500000000, 2), (2, 1, 2))

    def test_dma_length_and_failure_state(self):
        adapter = Mock()
        buffer = Mock(dma_address=0x1000, capacity=64)
        transfer = dma.SimpleDMA(adapter, buffer, buffer)
        adapter.read_dma32.return_value = 0
        transfer.initialize(time.monotonic() + 1)
        with self.assertRaises(ValueError):
            transfer.start(dma.S2MM, 72)
        buffer.dma_address = 0x7ffffff8
        with self.assertRaises(ValueError):
            transfer.start(dma.S2MM, 16)
        buffer.dma_address = 0x1000
        transfer.start(dma.S2MM, 64)
        adapter.read_dma32.side_effect = [0x1002, 24]
        self.assertEqual(transfer.finish(dma.S2MM, time.monotonic() + 1), 24)
        buffer.sync_for_cpu.assert_called_once_with(24)
        adapter.read_dma32.side_effect = [0, 0x4010]
        transfer.start(dma.MM2S, 32)
        with self.assertRaises(RuntimeError):
            transfer.finish(dma.MM2S, time.monotonic() + 1)
        self.assertIn(dma.MM2S, transfer.active)

    def test_linux_ioctl_layout(self):
        self.assertEqual(linux_poll.REQUEST.size, 24)
        self.assertEqual(linux_poll.ioctl_number(linux_poll.RX_FINISH, 3), 0xc0185304)
        self.assertEqual(linux_poll.ioctl_number(linux_poll.RECOVER, 0), 0x5305)

    def test_linux_rx_uses_actual_length_and_invalidates_session(self):
        io = mocked_linux_transport()
        deadline = time.monotonic() + 1
        ticket = io.arm_receive(64, deadline)
        self.assertEqual(io.finish_receive(ticket, deadline), b"ABCDEFGH")
        with self.assertRaises(RuntimeError):
            io.finish_receive(ticket, deadline)
        io.quarantine()
        with self.assertRaises(RuntimeError):
            io.read32(axi.VERSION)


def mocked_linux_transport():
    io = object.__new__(linux_poll.LinuxPollingTransport)
    io._usable = True
    io._ticket = None
    io._fd = -1

    def ioctl(fd, operation, args=None):
        if operation == linux_poll.ioctl_number(linux_poll.RX_FINISH, 3):
            address, _, timeout, offset, value = linux_poll.REQUEST.unpack(args)
            ctypes.memmove(address, b"ABCDEFGH", 8)
            args[:] = linux_poll.REQUEST.pack(address, 8, timeout, offset, value)
        return 0

    io._ioctl = ioctl
    return io


if __name__ == "__main__":
    unittest.main()

