# ShapeGEMM V2.1

## Overview

ShapeGEMM V2.1 is an INT8 sparse Attention hardware accelerator targeting the AMD Kria KV260 FPGA platform.

## What's New in V2.1

- Replaced the fixed coefficient ROM with runtime-programmable coefficient RAM.
- Supports CPU-controlled Lambda and Delta coefficient loading through AXI DMA.
- Supports 1,008 coefficient entries across three profiles, 24 layers, and 14 query heads.
- Added coefficient table loading, validation, and commit mechanisms.
- Updated AXI register map, packet format, RTL, Golden Model, and testbenches.
- Added a Linux kernel polling driver for dedicated AXI DMA management.

## Coefficient RAM Configuration

| Parameter | Specification |
|---|---|
| Profiles | 3 |
| Transformer layers | 24 |
| Query heads | 14 |
| Total entries | 1,008 |
| Transfer word width | 64 bits |
| Lambda | U15 / Q14 |
| Delta | S24 / Q12 |
| Total transfer payload | 8,064 bytes |

Coefficient address:

`address = profile * 336 + layer * 14 + head`

## Repository Structure

- `rtl/`: ShapeGEMM V2.1 RTL source.
- `tb/`: Hardware testbenches and simulation scripts.
- `golden model/`: Python reference models.
- `axi_integration/`: AXI wrapper, protocol documentation, and integration scripts.
- `ip_repo/`: Packaged Vivado IP.
- `firmware/`: KV260 bitstream, XSA, Linux driver, and implementation reports.
- `report/`: Research and verification reports.

## IP Versions

- V2.0: Legacy fixed coefficient ROM architecture.
- V2.1: Runtime-programmable coefficient RAM architecture.

## Development Status

- FPGA synthesis and implementation completed.
- Bitstream and XSA generated successfully.
- Target operating frequency: 100 MHz.
- Hardware deployment and on-board DMA verification pending.
- Official coefficient calibration table pending.
- llama.cpp H1 FPGA Attention integration under development.

This release is a development preview. Full hardware validation and E4 evaluation have not yet been completed.