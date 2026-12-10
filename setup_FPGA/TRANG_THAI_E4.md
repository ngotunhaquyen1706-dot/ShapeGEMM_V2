# Trạng thái bàn giao E4

| Hạng mục | Trạng thái |
| --- | --- |
| Calibration | Khôi phục 1.008 dòng freeze, verified encoder software. Aggressive slot 2. |
| KV260 | Chưa chạy board. Cần xác minh BSP/configfs, mapping DMA, module ABI, clock thực và timing closure trước official. |
| Runner H0/H1 | Native CPU dense H0, H1 polling và split decode CPU có trong source hiện tại. Runner xuất prefill_total_ms, prefix-last NLL, greedy IDs và stop reason. |
| Diagnostics 36 | Plan/index đủ. Cần exact sealed payload và hook live 24×14 với Q/K/V, scales, integer P5/threshold, KEEP, retained QK/A8/AV. |
| Benchmark 120 | Plan 5 repeats/mode và 24 warm-up. Cần runner giữ model/session khi xen kẽ mode, bracket prefill, xuất timing breakdown và scope overlap. |
| Quality 186 | Trình điều phối checkpoint và scorer wrapper đã chuẩn bị. Chờ token/target/gold, evaluator checkouts, gate 0–2 và board. |
| Power | NA ở lần kiểm tra này. Cần telemetry/meter cùng rail trên hai mode, interval prefill đồng bộ. |
| Physical skipping | Chưa có evidence đủ. KEEP và output tile headers chỉ chứng minh ý định/KQ quan sát được. Cần chứng cứ thực thi QK/AV theo logical tile và đối chiếu schedule/count. |
| Kết quả official | Chưa có raw outputs trên board và chưa thể tạo báo cáo kết quả hoàn chỉnh. |

Đề xuất thay đổi cần duyệt: thêm chế độ persistent cho runner và trace có cấu trúc theo run/fixture/mode/repeat/layer/head. Thêm timestamp clock chung, wall Attention và stage timing nhẹ, log số offload theo layer/head, C11/F3 và DMA service interval. Diagnostics cần hardware P5 code/threshold và witness QK/AV/KEEP với cùng input. Nếu thanh ghi/stream hiện có không làm lộ các giá trị nội bộ, cần phương án capture được duyệt (ví dụ ILA/probe và counter với provenance bitstream riêng). Không dùng recompute từ mask để thay trace hardware. Kiểm post-route và clock thực trước khi đóng gate.

Repository freeze có cohort index 36/93/12 và checksum payload. File sealed fixtures.json gốc và ba payload local-only chưa có trong clone hoặc cây WSL đã kiểm tra. Cần chuyển qua kênh nội bộ đã được phép. Không đổi cohort, không sửa sealed E1–E3. Calib cùng hardware files giữ nguyên nguồn.

Kiểm tra offline WSL Ubuntu, Python 3.10.6: checksum bàn giao, package E4, seal, GGUF, mnemonic coefficient và 10/10 unit tests host đã qua. Plan kiểm 36 diagnostics, 24 warm-up, 120 timed prefill và 186 quality. Runner và module đều aarch64. Runner tham chiếu GLIBC_2.34. Firmware và module trên WSL trùng các byte trong DEPLOY_KV260. WSL hiện thiếu các dependency scorer và evaluator checkouts chưa được xác minh, nên chưa chấm quality. Kiểm tra aggregate offline khi chưa có checkpoint ghi trạng thái partial.
