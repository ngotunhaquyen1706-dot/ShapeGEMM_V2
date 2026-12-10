"""Offline regressions for guard decisions. These tests never access MMIO."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import board_preflight as board
import run_diagnostic as diagnostic


class DeploymentGuards(unittest.TestCase):
    def test_unload_never_runs_hardware_command(self):
        for case in ("busy", "quarantine", "missing-log", "both-node-and-module-absent"):
            with self.subTest(case=case), tempfile.TemporaryDirectory() as temp:
                directory = Path(temp)
                hit = directory / "called"
                for cmd in ("sudo", "rmmod", "rmdir", "dmesg", "reboot"):
                    script = directory / cmd
                    script.write_text('#!/bin/sh\nprintf "%s\\n" "$0" >> "$HIT"\nexit 0\n')
                    script.chmod(0o700)
                proc = subprocess.run(["/bin/bash", str(board.ROOT / "05_Scripts/09_unload.sh")],
                                      env={**os.environ, "PATH": f"{temp}:/usr/bin:/bin", "HIT": str(hit)},
                                      capture_output=True, text=True)
                self.assertEqual(proc.returncode, 2)
                self.assertIn("No module, overlay or PL operation performed", proc.stderr)
                self.assertFalse(hit.exists())

    def test_iomem_fail_closed_when_missing_and_reports_overlap(self):
        with self.assertRaisesRegex(ValueError, "masked"):
            board.overlaps("00000000-00000000 : masked\n")
        self.assertEqual(board.overlaps("00000000-7fffffff : System RAM\n"), [])
        self.assertEqual(board.overlaps("a0000010-a0000020 : old DMA\n"), ["old DMA"])

    def test_evidence_bound_to_boot_review_and_attachments(self):
        with tempfile.TemporaryDirectory() as tmp:
            work = Path(tmp)
            evidence = work / "attachment.txt"
            evidence.write_text("offline test attachment")
            artifact = {"attachment": evidence.name, "sha256": board.digest(evidence),
                        "observation": "test observation"}
            live = {"phase": "after-pl", "boot_id": "offline-test"}
            payload = {
                "snapshot_sha256": board.snapshot_hash(live), "reviewer": "offline test",
                "observations": {"bsp_and_legacy_owners": artifact,
                                 "dma_translation_and_cma": {**artifact, "dma_address_ceiling": "0x7fffffff",
                                                             "coherent_buffer_bytes_each": 9437184, "hp_port": "HP0"},
                                 "live_clock_and_reset": {**artifact, "actual_hz": 100000000,
                                                          "reset_deasserted": True, "clock_or_probe_name": "test clock"}},
            }
            file = work / "review.json"
            file.write_text(json.dumps(payload))
            self.assertEqual(board.reviewed(file, live), board.digest(file))
            with self.assertRaisesRegex(ValueError, "snapshot"):
                board.reviewed(file, {**live, "boot_id": "different"})
            evidence.write_text("changed")
            with self.assertRaisesRegex(ValueError, "technical evidence"):
                board.reviewed(file, live)

    def test_block_before_any_hardware_write(self):
        with tempfile.TemporaryDirectory() as temp, patch.object(board, "STATE", Path(temp)), \
                patch.object(board, "lock", return_value=open(os.devnull)), \
                patch.object(board, "snapshot", return_value={}), \
                patch.object(board, "reviewed", side_effect=ValueError("missing survey evidence")), \
                patch.object(board, "apply_overlay") as overlay, patch.object(board, "command") as command:
            with self.assertRaisesRegex(ValueError, "unexpected or interrupted"):
                board.load("load-driver", Path("missing"))
            with patch.object(board, "marked", return_value="pl-ready"), \
                    patch.object(board, "lock", return_value=open(os.devnull)):
                with self.assertRaisesRegex(ValueError, "missing survey"):
                    board.load("load-driver", Path("missing"))
            overlay.assert_not_called()
            command.assert_not_called()

    def test_verify_backend_is_not_inferred_from_exit_zero(self):
        with tempfile.TemporaryDirectory() as temp:
            file = Path(temp) / "trace"
            file.write_text("openat(AT_FDCWD, \"/etc/os-release\", O_RDONLY) = 3\n")
            self.assertEqual(diagnostic.verify_trace("H0", [file], 512, 1), 0)
            with self.assertRaisesRegex(ValueError, "RX_FINISH"):
                diagnostic.verify_trace("H1", [file], 512, 1)
            line = "ioctl(3</dev/shapegemm-poll<char 10:123>>, 0xc0185304, 0xabcdef) = 0\n"
            file.write_text(line * 672)
            self.assertEqual(diagnostic.verify_trace("H1", [file], 512, 1), 672)
            with self.assertRaisesRegex(ValueError, "unexpected H0"):
                diagnostic.verify_trace("H0", [file], 512, 1)
            file.write_text(line.replace("= 0", "= -1 EIO") * 672)
            with self.assertRaisesRegex(ValueError, "RX_FINISH"):
                diagnostic.verify_trace("H1", [file], 512, 1)


if __name__ == "__main__":
    unittest.main()
