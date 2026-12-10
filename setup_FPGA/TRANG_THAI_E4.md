# Trạng thái bàn giao

- **Calibration:** 1.008 entries, 8.064 byte, Aggressive slot 2. Bảng freeze giữ nguyên byte.
- **Unload:** tắt tháo phần cứng tự động. Nhánh probe/remove quarantine và lỗi recovery lúc release cần giữ PL, xem console và controlled reboot.
- **Preflight:** kiểm kernel/CRC, policy, MMIO, DMA/HWH, configfs, hash và technical review gắn với boot/phase hiện tại. Clock/reset/HP0 thực cần board.
- **H0/H1:** có ba bộ input DIAGNOSTIC_ONLY tạo bằng tokenizer GGUF. Wrapper giữ log syscall, NLL, greedy và latency. Timing sơ bộ bao gồm trace overhead.
- **E4:** NOT READY. Thiếu sealed payload, instrumentation và xác nhận KV260. TIMING-2/4 chưa xử lý. Không có kết quả power hoặc hardware PASS.

Chưa sửa RTL, bitstream, driver, llama.cpp hay dữ liệu sealed.
