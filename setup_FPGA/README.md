# ShapeGEMM V2.1 trên Kria KV260

Đọc [hướng dẫn chạy KV260](HUONG_DAN_CHAY_KV260.md). Gói có firmware V2.1, runner AArch64, calibration freeze Aggressive slot 2 và ba input smoke DIAGNOSTIC_ONLY. Chuẩn bị riêng GGUF đã pin và SD Ubuntu tương thích BSP.

Preflight chặn polling overlay khi thiếu bằng chứng clock/reset, MMIO hoặc DMA. Script unload giữ nguyên PL vì driver không công bố bằng chứng DMA-halted đủ tin cậy để tháo tự động. Xem [trạng thái E4](TRANG_THAI_E4.md).
