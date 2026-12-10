# KV260 build and deployment

Build H0 on AArch64 Linux from the workspace root with:

```sh
cmake -S llama.cpp-master/examples/shapegemm-e4 -B E4_FPGA_EVALUATION/build-kv260 -DCMAKE_BUILD_TYPE=Release -DGGML_NATIVE=ON -DGGML_CUDA=OFF -DGGML_VULKAN=OFF -DSHAPEGEMM_E4_POLLING=ON
cmake --build E4_FPGA_EVALUATION/build-kv260 --target shapegemm-e4 -j2
```

The XSA/HWH has been verified with `SETUP/scripts/verify_hwh.py`. Deploy the matching PL image at boot, before probing a static device-tree node. Record the hash of the artifact actually loaded. Integrate `SETUP/linux/` as a built-in kernel driver using its Kconfig and Makefile. Merge the DTSI after verifying the board DT root address/size cell format and DMA topology. Disable the original AXI DMA and ShapeGEMM nodes in the same static DT, so the polling driver exclusively claims both MMIO ranges. Keep the HP0 device noncoherent in the DT. Use a static, non-removable device with no PL reconfiguration while this driver owns the ranges.

The driver allocates two 9 MiB coherent buffers via the Linux DMA API. The 31-bit allocation mask reflects the HP0 aperture, while the DMA registers remain 32-bit. It checks bus alignment and the entire allocation range. Userspace passes payload buffers for copying through ioctls. No userspace MMIO, physical buffer selection or cache-maintenance calls are required. The driver uses ordered MMIO, DMA barriers and one open session. Verify coherent allocation succeeds on the target kernel and size the Linux DMA pool/CMA through the board BSP if needed.

Run `python3 E4_FPGA_EVALUATION/SETUP/scripts/smoke_polling.py` or `shapegemm-e4 --probe-fpga /dev/shapegemm-poll` to check the device version. The Python smoke can verify a coefficient upload with `--table PATH --sha256 HASH` for an approved 8,064-byte table. Each session must reload coefficients before CONFIG. For board recovery validation, induce a finite timeout outside official E4, confirm the case fails, then close/reopen and reload the table before another job. The kernel resets the wrapper, drains a buffered output record and resets DMA again to handle a missing TLAST. A recovery failure keeps the buffers allocated and rejects new opens until board restart. No board deployment has been performed.

