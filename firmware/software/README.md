# ShapeGEMM V2.1 — KV260 Software

## Build Configuration

| Parameter | Configuration |
|---|---|
| Target platform | AMD Kria KV260 |
| Architecture | ARM64 (AArch64) |
| Processor | ARM Cortex-A53 |
| Build environment | WSL2 Ubuntu 22.04 |
| Cross compiler | GCC/G++ 11.4.0 |
| Target glibc | 2.35 |
| Build type | Release |
| GGML_NATIVE | OFF |
| SHAPEGEMM_E4_POLLING | ON |

## Software Package

`bin.tar.gz` contains:

- ShapeGEMM E4 executable (`shapegemm-e4`).
- llama.cpp and GGML shared libraries.
- Shared library symbolic links.
- CMake build configuration.
- SHA256 checksums.

## Extraction and Verification

```bash
sha256sum -c SHA256SUMS.txt
tar -xzf bin.tar.gz
cd kv260_software_v2_1
sha256sum -c SHA256SUMS.txt
export LD_LIBRARY_PATH="$PWD/bin:$LD_LIBRARY_PATH"
```

## Validation Status

| Item | Status |
|---|---|
| ARM64 cross-compilation | PASS |
| Cortex-A53 build configuration | PASS |
| Polling transport compilation | PASS |
| Package file integrity | PASS before renaming |
| H1 Attention Graph integration | PASS with host mock |
| KV260 runtime verification | Pending |
| Linux kernel driver and static DTB | Pending |
| Official Lambda/Delta calibration | Pending |
| E4 hardware evaluation | Pending |

## Deployment

See `../KV260_QUICK_START.md` for deployment instructions.

This package is a preliminary deployment build. Successful cross-compilation and host mock verification do not constitute FPGA hardware validation.
