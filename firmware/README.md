# ShapeGEMM V2.1 — KV260 Firmware

## Hardware Configuration

- Platform: AMD Kria KV260
- FPGA: Zynq UltraScale+ MPSoC K26
- Development tools: Vivado/Vitis 2022.2
- Accelerator: ShapeGEMM V2.1
- Clock target: 100 MHz
- Configured clock: approximately 99.999 MHz
- AXI DMA mode: Simple Mode
- AXI Stream width: 64 bits
- DMA address width: 32 bits
- Completion mechanism: Kernel Polling

## AXI Address Map

| Peripheral | Base Address | Range |
|---|---|---|
| AXI DMA | 0xA0000000 | 64 KiB |
| ShapeGEMM V2.1 | 0xA0010000 | 4 KiB |

## Post-Route Implementation Results

| Metric | Result |
|---|---:|
| LUT | 31,905 |
| FF | 64,255 |
| DSP | 1,031 |
| BRAM | 117 |
| URAM | 15 |
| Setup WNS | +1.754 ns |
| Setup TNS | 0 ns |
| Hold WHS | +0.010 ns |
| Hold THS | 0 ns |

## Firmware Architecture

The firmware uses a dedicated Linux kernel polling driver to control AXI DMA and the ShapeGEMM accelerator.

The driver manages both MMIO regions and allocates DMA buffers through the Linux DMA API.

- Device interface: `/dev/shapegemm-poll`
- TX buffer: 9 MiB
- RX buffer: 9 MiB
- DMA allocation mask: 31 bits
- Device Tree compatible: `shapegemm,v2-1-poll`

## Current Status

- [x] FPGA synthesis completed
- [x] FPGA implementation completed
- [x] Bitstream generated
- [x] XSA exported
- [x] AXI address map verified
- [x] Kernel driver source prepared
- [x] Device Tree include prepared
- [ ] Custom ARM64 Linux kernel built
- [ ] Static KV260 Device Tree integrated
- [ ] PL boot configuration verified
- [ ] On-board DMA verification
- [ ] End-to-end FPGA inference verification
- [ ] E4 hardware evaluation

## Known Limitations

The current firmware is a pre-deployment development snapshot.

Timing methodology warnings TIMING-2 and TIMING-4 remain unresolved. Positive timing slack has been reported, but final timing sign-off is pending.

The kernel driver and static Device Tree have not yet been validated on physical KV260 hardware.

Dynamic FPGA unloading is not supported while the kernel driver owns the hardware resources.

The coefficient table must be loaded by software before accelerator configuration.

No measured hardware performance or energy results are claimed in this firmware release.