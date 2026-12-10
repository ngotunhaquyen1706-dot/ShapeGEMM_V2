"""Verify the deployed interface against immutable members of the V2.1 XSA."""
import argparse
import hashlib
import json
import xml.etree.ElementTree as ET
from pathlib import Path
from zipfile import ZipFile


def verify(path):
    with ZipFile(path) as archive:
        hwh = archive.read("ShapeGEMM_system.hwh")
        bit = archive.read("ShapeGEMM_V2_1.bit")
    root = ET.fromstring(hwh)
    dma, = [m for m in root.iter("MODULE") if m.get("MODTYPE") == "axi_dma"]
    acc, = [m for m in root.iter("MODULE") if m.get("MODTYPE") == "ShapeGEMM_V2_AXI"]

    def params(module):
        return {p.get("NAME"): p.get("VALUE") for p in module.findall("./PARAMETERS/PARAMETER")}

    def check(condition, description):
        if not condition:
            raise ValueError(f"HWH mismatch: {description}")

    expected_dma = {
        "C_BASEADDR": "0xA0000000", "C_HIGHADDR": "0xA000FFFF",
        "C_INCLUDE_SG": "0", "C_SG_LENGTH_WIDTH": "26",
        "C_INCLUDE_MM2S": "1", "C_INCLUDE_S2MM": "1",
        "C_M_AXI_MM2S_ADDR_WIDTH": "32", "C_M_AXI_S2MM_ADDR_WIDTH": "32",
        "C_INCLUDE_MM2S_DRE": "0", "C_INCLUDE_S2MM_DRE": "0",
        "C_M_AXI_MM2S_DATA_WIDTH": "64", "C_M_AXI_S2MM_DATA_WIDTH": "64",
        "C_M_AXIS_MM2S_TDATA_WIDTH": "64", "C_S_AXIS_S2MM_TDATA_WIDTH": "64",
    }
    actual = params(dma)
    for key, value in expected_dma.items():
        check(actual.get(key) == value, key)
    check(acc.get("HWVERSION") == "2.1", "accelerator version")
    check(params(acc).get("C_BASEADDR") == "0xA0010000" and
          params(acc).get("C_HIGHADDR") == "0xA0010FFF", "accelerator range")
    for channel in ("M_AXI_MM2S", "M_AXI_S2MM"):
        windows = [r for r in dma.iter("MEMRANGE")
                   if r.get("MASTERBUSINTERFACE") == channel and r.get("MEMTYPE") == "MEMORY"]
        check(len(windows) == 1 and windows[0].get("BASEVALUE") == "0x00000000" and
              windows[0].get("HIGHVALUE") == "0x7FFFFFFF", channel)
    for module, port in ((dma, "mm2s_introut"), (dma, "s2mm_introut"), (acc, "irq")):
        node = module.find(f"./PORTS/PORT[@NAME='{port}']")
        check(node is not None and not node.get("SIGNAME") and not list(node), port)
    clock = int(acc.find("./PORTS/PORT[@NAME='aclk']").get("CLKFREQUENCY"))
    check(clock == 99999001, "accelerator clock")

    return {
        "xsa_sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
        "hwh_sha256": hashlib.sha256(hwh).hexdigest(),
        "embedded_bitstream_sha256": hashlib.sha256(bit).hexdigest(),
        "dma": {"base": "0xA0000000", "range_bytes": 65536, "instances": 1,
                "channels": ["MM2S", "S2MM"], "mode": "simple_polling", "scatter_gather": False,
                "dre": False, "memory_width_bits": 64, "stream_width_bits": 64,
                "address_width_bits": 32, "length_width_bits": 26, "alignment_bytes": 8,
                "ddr_start": "0x00000000", "ddr_end_inclusive": "0x7FFFFFFF"},
        "accelerator": {"base": "0xA0010000", "range_bytes": 4096, "ip_version": "2.1"},
        "hwh_clock_hz": clock,
        "connected_irqs": [],
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("xsa", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    result = json.dumps(verify(args.xsa), indent=2) + "\n"
    if args.output:
        args.output.write_text(result, encoding="utf-8")
    else:
        print(result, end="")

