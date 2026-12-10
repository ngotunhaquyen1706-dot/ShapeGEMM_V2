# Kiểm chứng AXI

Vivado XSIM 2022.2, workspace 64 tile, DSP simulation model và bảng hệ số fixture sẵn có. Testbench chỉ điều khiển qua các cổng AXI. Testbench đọc vector của Golden Model hiện có và so chính xác mọi lane QK/AV với metadata. Random stall với assertion giữ TVALID, TDATA, TKEEP và TLAST.

| Bộ test | Trạng thái | Log |
|---|---|---|
| Smoke AXI | PASS, 1 job 32 token | [XSIM](build/verified-smoke/axi-smoke.log) |
| Standard, tail, reuse, epoch, representative validity, sparse | PASS, 19/19 job | [XSIM](build/verified-standard/axi-standard.log) |
| Recovery, abort trong các pha QK/AV và reuse kế tiếp | PASS, 9/9 job | [XSIM](build/verified-recovery/axi-recovery.log) |
| Directed, batch đầy workspace và hàng 64 key, 640 và 2.048 token | PASS, 2/2 job ở workspace 64 | [XSIM](build/verified-directed/axi-directed.log) |
| Workspace chunking, 65 token | PASS, workspace 2 tile, Q2 có 3 key qua hai chunk, QK/AV bit-exact và tag A8 đúng chunk | [XSIM](build/sim-2-20261210-031200-456/shapegemm_axi.log) |
| Block Design thử với AXI DMA | PASS `validate_bd_design`, stream và memory map của DMA đều 64 bit | [Vivado](build/bd-validation64/vivado.log) |
| AXI DMA vật lý, PS/DDR, llama.cpp | Chưa chạy | Cần IP triển khai và board |

Smoke còn kiểm tra AW/W độc lập, B/R stall, WSTRB, SLVERR, TLAST và TKEEP lỗi, reset điều khiển và code lỗi. Smoke còn xác nhận chỉ đổi KV epoch làm reuse thất bại, epoch gốc vẫn được nhận, và reset trong LOAD làm mất residency. Testbench dùng nhiều record trong transfer input và một TLAST cho mỗi pha đầu ra.

## Lượt chạy chẩn đoán

- Lượt recovery đầu và lượt standard đầu dừng ở phép đọc ERROR ngay sau khi record vào hàng đợi. Testbench đã sửa để đợi trạng thái sticky. [Recovery](build/sim-64-20261210-023453-306/shapegemm_axi.log), [Standard](build/sim-64-20261210-023215-058/axi-standard.log)
- Recovery tiếp theo dừng khi cấu hình job mới lúc output record của job đã abort vẫn đang chờ. Testbench đã sửa để drain record khi abort. [Recovery](build/sim-64-20261210-023705-330/shapegemm_axi.log)
- Lượt directed đầu dùng vector cũ của batch giới hạn theo cửa sổ Q bốn block. Testbench phát hiện sai bit batch_last tại Q3. Lượt kế tiếp dùng `fix_after_review/build/sim-64-directed/vectors.dat` phù hợp với batch theo capacity hiện tại. [Directed cũ](build/regression-directed/axi-directed.log)

- Lượt standard sau khi sửa trình tự test phát hiện wrapper bỏ sót lỗi CONFIG liên tiếp. Wrapper đã rearm chốt lỗi khi CONFIG được nhận. Smoke thêm hai lần CONFIG KV mismatch liên tiếp và kiểm tra lỗi, IRQ và CLEAR trong cả hai lần. [Lỗi trước sửa](build/regression-standard/axi-standard.log), [Smoke sau sửa](build/sim-64-20261210-024228-635/shapegemm_axi.log)

- Lượt standard kế tiếp dừng ở job 193 token. Case tái lập cho thấy QK_RUN và Operand Manager DRAIN giữ nguyên trong nhiều chu kỳ, trong khi Q đã nạp đủ và S2MM đang nhận. Abort và soft reset ban đầu đi qua logic tổ hợp từ AXI vào reset bất đồng bộ của mảng. Wrapper đã chuyển hai xung này sang thanh ghi cùng clock. Case 193 token tái chạy đã PASS bit-exact. [Standard trước sửa](build/regression-final/axi-standard.log), [Probe QK](build/diagnostic-qk/probe.log), [Case tái chạy](build/sim-64-20261210-030251-726/shapegemm_axi.log)

## Tái lập

```powershell
$runner = 'ShapeGEMM_V2/axi_integration/run_axi_sim.ps1'
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -Smoke
powershell -NoProfile -ExecutionPolicy Bypass -File $runner
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -Vectors ShapeGEMM_V2/fix_after_review/pipeline_optimization/build/sim-64-recovery/vectors.dat
powershell -NoProfile -ExecutionPolicy Bypass -File $runner -Vectors ShapeGEMM_V2/fix_after_review/build/sim-64-directed/vectors.dat
```








