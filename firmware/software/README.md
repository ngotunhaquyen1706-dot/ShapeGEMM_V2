# ShapeGEMM V2.1 — KV260 Software

## Build Configuration

- Target platform: AMD Kria KV260
- Architecture: ARM64 (AArch64)
- Processor: ARM Cortex-A53
- Build environment: WSL2 Ubuntu 22.04
- Cross compiler: GCC/G++ 11.4.0
- Target glibc: 2.35
- Build type: Release
- GGML_NATIVE: OFF
- SHAPEGEMM_E4_POLLING: ON

## Software Package

`kv260_software_v2_1.tar.gz` contains:

- ShapeGEMM E4 executable
- llama.cpp shared library
- GGML shared libraries
- Shared library symbolic links
- CMake build configuration
- SHA256 checksums

## Extraction and Verification

```bash
sha256sum -c SHA256SUMS.txt
tar -xzf kv260_software_v2_1.tar.gz
cd kv260_software_v2_1
sha256sum -c SHA256SUMS.txt
```

## Validation Status

- ARM64 cross-compilation: PASS
- Cortex-A53 build configuration: PASS
- Polling transport compilation: PASS
- Package file integrity: PASS
- KV260 runtime verification: Pending
- Kernel driver and static device tree deployment: Pending
- Official coefficient calibration and balancing: Pending
- E4 FPGA hardware evaluation: Pending

This package is a preliminary deployment build. Successful cross-compilation does not constitute hardware inference validation.