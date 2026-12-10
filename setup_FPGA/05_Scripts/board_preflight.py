"""KV260 preflight and serialized, boot-scoped PL/driver admission."""
import argparse
import fcntl
import hashlib
import json
import os
import platform
import re
import shutil
import stat
import struct
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DT = Path("/sys/firmware/devicetree/base")
OVERLAYS = Path("/sys/kernel/config/device-tree/overlays")
MANAGER = Path("/sys/class/fpga_manager/fpga0/state")
DEVICE = Path("/dev/shapegemm-poll")
STATE = Path("/run/shapegemm-v21")
KERNEL = "5.15.0-1027-xilinx-zynqmp"
FIRMWARE = {
    "shapegemm_v2_1.bit.bin": "e881b1b3f958259847cb7969ab8136e1e7a78e9e052ba9dc99bc3443f35f751a",
    "shapegemm_poll.ko": "325c8a9589f8e42867cc2df885acea44d4ba5986f33faf22aae1046a499d2534",
    "shapegemm-pl.dtbo": "86edabac8abaeb7af3f678597643dec7910a44b11d4bd26f2f2897f331d215c0",
    "shapegemm-poll.dtbo": "9be972caa89909a850373befd9e0f98418b44eacb2d883bfa429f796dd9aa85b",
}
WINDOWS = ((0xA0000000, 0xA000FFFF), (0xA0010000, 0xA0010FFF))
CMA_BYTES = 18 * 1024 * 1024


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for data in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(data)
    return result.hexdigest()


def command(*args):
    return subprocess.check_output(args, text=True, timeout=30).strip()


def boot_id():
    return Path("/proc/sys/kernel/random/boot_id").read_text().strip()


def marked():
    if not (STATE / "state").exists():
        return "initial"
    stamp, phase = (STATE / "state").read_text().split()
    require(stamp == boot_id(), "deployment state is not from this boot")
    return phase


def mark(phase):
    interim = STATE / "state.next"
    interim.write_text(f"{boot_id()} {phase}\n")
    interim.replace(STATE / "state")
    # /run is boot-scoped, but state remains after SSH disconnect and process death.


def lock():
    require(os.geteuid() == 0, "run hardware stages with sudo")
    STATE.mkdir(mode=0o700, exist_ok=True)
    require(STATE.stat().st_uid == 0 and not STATE.stat().st_mode & 0o022, "unsafe boot state directory")
    stream = (STATE / "lock").open("a")
    fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
    return stream


def config_and_crc():
    require(platform.machine() == "aarch64" and platform.release() == KERNEL, f"requires aarch64 {KERNEL}")
    config = Path(f"/boot/config-{KERNEL}")
    if not config.is_file():
        import gzip
        with gzip.open("/proc/config.gz", "rt") as f:
            config_text = f.read()
    else:
        config_text = config.read_text()
    for name in ("MODULES", "MODVERSIONS", "OF_OVERLAY", "CONFIGFS_FS", "FPGA", "OF_FPGA_REGION"):
        require(re.search(rf"^CONFIG_{name}=[ym]$", config_text, re.M), f"kernel config lacks {name}")
    require(Path("/proc/sys/kernel/modules_disabled").read_text().strip() == "0", "module loading disabled")
    ko = ROOT / "01_Firmware/shapegemm_poll.ko"
    vermagic = command("modinfo", "-F", "vermagic", str(ko))
    require(vermagic.split() == [KERNEL, "SMP", "mod_unload", "modversions", "aarch64"], "module vermagic mismatch")
    symvers = Path(f"/lib/modules/{KERNEL}/build/Module.symvers")
    require(symvers.is_file(), "install matching stock kernel headers to verify all imported CRCs")
    expected = {fields[1]: int(fields[0], 16) for line in symvers.read_text().splitlines()
                if len(fields := line.split()) >= 2}
    imports = [line.split() for line in command("modprobe", "--dump-modversions", str(ko)).splitlines()]
    require(bool(imports) and all(expected.get(symbol) == int(crc, 16) for crc, symbol in imports),
            "module CRCs differ from current kernel headers")
    lockdown = Path("/sys/kernel/security/lockdown")
    if lockdown.is_file():
        require("[none]" in lockdown.read_text(), "lockdown requires a trusted signed release")
    else:
        require("# CONFIG_SECURITY_LOCKDOWN_LSM is not set" in config_text,
                "cannot establish lockdown policy; inspect securityfs")
    force = Path("/sys/module/module/parameters/sig_enforce")
    cmdline = Path("/proc/cmdline").read_text()
    require("CONFIG_MODULE_SIG_FORCE=y" not in config_text
            and (not force.exists() or force.read_text().strip().upper() in ("N", "0"))
            and not re.search(r"(?:^|\s)module\.sig_enforce=(?:1|y|yes|on|true)(?:\s|$)", cmdline, re.I),
            "unsigned module rejected by signing policy")
    for secure in Path("/sys/firmware/efi/efivars").glob("SecureBoot-*"):
        require(secure.read_bytes()[4:] == b"\0", "UEFI Secure Boot needs an approved signed module")
    return {"vermagic": vermagic, "imports_checked": len(imports), "signer": command("modinfo", "-F", "signer", str(ko)),
            "module_symvers_sha256": digest(symvers), "lockdown": "none/disabled"}


def check_release():
    for name, expected in FIRMWARE.items():
        require(digest(ROOT / "01_Firmware" / name) == expected, f"release hash mismatch: {name}")
    dma = json.loads((ROOT / "06_Evaluation/hwh_verified.json").read_bytes())["dma"]
    require(dma == {"base": "0xA0000000", "range_bytes": 65536, "instances": 1, "channels": ["MM2S", "S2MM"],
                    "mode": "simple_polling", "scatter_gather": False, "dre": False, "memory_width_bits": 64,
                    "stream_width_bits": 64, "address_width_bits": 32, "length_width_bits": 26, "alignment_bytes": 8,
                    "ddr_start": "0x00000000", "ddr_end_inclusive": "0x7FFFFFFF"}, "HWH DMA contract mismatch")
    return dma


def overlaps(iomem):
    ranges = [((int(a, 16), int(b, 16)), owner) for a, b, owner in re.findall(
        r"^\s*([\da-fA-F]+)-([\da-fA-F]+) : (.+)$", iomem, re.M)]
    require(any(end > start for (start, end), _ in ranges), "iomem masked or missing")
    return [owner for (start, end), owner in ranges if any(start <= upper and end >= lower for lower, upper in WINDOWS)]


def snapshot(phase):
    require(os.geteuid() == 0, "run preflight with sudo")
    dma = check_release()
    abi = config_and_crc()
    os_release = Path("/etc/os-release").read_text()
    compat = (DT / "compatible").read_bytes().rstrip(b"\0").decode().split("\0")
    require(any(re.search(r"(?:^|[,\-])kv260(?:$|[-,])", x, re.I) for x in compat), "live Device Tree does not identify KV260")
    require(re.search(r'^ID="?ubuntu"?$', os_release, re.M), "requires Ubuntu BSP")
    require((DT / "#address-cells").read_bytes() == (DT / "#size-cells").read_bytes() == struct.pack(">I", 2),
            "root DT must already use address/size cells 2/2")
    fpga = (DT / "__symbols__/fpga_full").read_bytes().rstrip(b"\0").decode()
    require(fpga.startswith("/") and (DT / fpga.lstrip("/")).is_dir(), "fpga_full live DT target missing")
    require(command("findmnt", "-n", "-o", "FSTYPE", "-T", str(OVERLAYS)) == "configfs", "DT overlay configfs unavailable")
    state = MANAGER.read_text().strip()
    active = sorted(item.name for item in OVERLAYS.iterdir())
    require(active == ([] if phase == "before-pl" else ["shapegemm-pl"]), f"unexpected active overlays: {active}")
    require(not DEVICE.exists() and not Path("/sys/module/shapegemm_poll").exists(), "old polling module or node active")
    require(not any(b"shapegemm,v2-1-poll" in node.read_bytes() for node in DT.rglob("compatible")),
            "pre-existing polling-compatible DT node could bind")
    require(not overlaps(Path("/proc/iomem").read_text()), "DMA or accelerator MMIO range already reserved")
    cma = re.search(r"^CmaFree:\s*(\d+) kB", Path("/proc/meminfo").read_text(), re.M)
    require(cma is not None and int(cma.group(1)) * 1024 >= CMA_BYTES, "CMA free below two 9 MiB DMA buffers")
    apps = command("xmutil", "listapps") if shutil.which("xmutil") else "xmutil unavailable; verify boot PL ownership from BSP evidence"
    if phase == "after-pl":
        require(state == "operating" and (OVERLAYS / "shapegemm-pl/status").read_text().strip() == "applied",
                "PL overlay or FPGA manager not ready")
        require(digest(Path("/lib/firmware/shapegemm_v2_1.bit.bin")) == FIRMWARE["shapegemm_v2_1.bit.bin"],
                "installed firmware hash mismatch")
    dt = subprocess.check_output(["dtc", "-q", "-I", "fs", "-O", "dtb", "-s", str(DT)], timeout=30)
    return {"phase": phase, "boot_id": boot_id(), "kernel": KERNEL, "os_release": os_release,
            "compatible": compat, "live_dt_sha256": hashlib.sha256(dt).hexdigest(), "fpga_full": fpga,
            "manager_state": state, "overlays": active, "xmutil": apps, "abi": abi, "dma": dma, "firmware": FIRMWARE}


def snapshot_hash(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def reviewed(path, live):
    data = json.loads(path.read_bytes())
    require(data["snapshot_sha256"] == snapshot_hash(live), "review does not cover this live boot/phase snapshot")
    require(bool(data["reviewer"].strip()), "missing technical reviewer identity")
    names = ("bsp_and_legacy_owners", "dma_translation_and_cma")
    if live["phase"] == "after-pl":
        names += ("live_clock_and_reset",)
    for name in names:
        item = data["observations"][name]
        source = path.parent / item["attachment"]
        require(source.is_file() and source.stat().st_size > 0 and digest(source) == item["sha256"]
                and bool(item["observation"].strip()), f"missing technical evidence: {name}")
    dma = data["observations"]["dma_translation_and_cma"]
    require(dma["dma_address_ceiling"] == "0x7fffffff"
            and dma["coherent_buffer_bytes_each"] == 9 * 1024 * 1024
            and dma["hp_port"] == "HP0", "reviewed DMA evidence does not match the HWH contract")
    if live["phase"] == "after-pl":
        clock = data["observations"]["live_clock_and_reset"]
        require(clock["actual_hz"] in (99999001, 100000000)
                and clock["reset_deasserted"] is True
                and bool(clock["clock_or_probe_name"].strip()),
                "review must identify the live 100 MHz domain and reset observation")
    return digest(path)


def apply_overlay(name):
    target = OVERLAYS / name
    target.mkdir()
    (target / "dtbo").write_bytes((ROOT / "01_Firmware" / f"{name}.dtbo").read_bytes())
    require((target / "status").read_text().strip() == "applied", f"{name} did not apply")


def load(action, evidence):
    with lock():
        phase, expected = ("before-pl", "initial") if action == "load-pl" else ("after-pl", "pl-ready")
        require(marked() == expected, "unexpected or interrupted boot state: retain PL and use controlled reboot")
        review_sha = reviewed(evidence, snapshot(phase))
        (STATE / f"{phase}-review.sha256").write_text(review_sha + "\n")
        mark("applying-pl" if phase == "before-pl" else "binding-driver")
        if phase == "before-pl":
            installed = Path("/lib/firmware/shapegemm_v2_1.bit.bin")
            if installed.exists():
                require(digest(installed) == FIRMWARE[installed.name], "will not overwrite different installed firmware")
            else:
                command("install", "-m", "0644", str(ROOT / "01_Firmware" / installed.name), str(installed))
            apply_overlay("shapegemm-pl")
            require(MANAGER.read_text().strip() == "operating", "FPGA manager not operating after PL apply")
            mark("pl-ready")
        else:
            # Register the exact verified module before creating its first matching OF device.
            command("insmod", str(ROOT / "01_Firmware/shapegemm_poll.ko"))
            apply_overlay("shapegemm-poll")
            require(DEVICE.is_char_device(), "polling probe did not publish its device")
            mark("driver-ready")
        print(f"{action}: {marked()}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("capture", "abi", "load-pl", "load-driver"))
    parser.add_argument("input", nargs="?", help="capture phase or technical review JSON")
    args = parser.parse_args()
    try:
        if args.action == "capture":
            require(args.input in ("before-pl", "after-pl"), "invalid capture phase")
            actual = snapshot(args.input)
            print(json.dumps({"snapshot_sha256": snapshot_hash(actual), "snapshot": actual}, indent=2))
        elif args.action == "abi":
            check_release()
            print(json.dumps(config_and_crc(), indent=2))
        else:
            require(args.input is not None, "review JSON required")
            load(args.action, Path(args.input).resolve())
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        parser.exit(2, f"BLOCKED: {error}. For interrupted hardware stages retain PL and inspect from console.\n")
