# Bàn giao ShapeGEMM V2.1 trên KV260

Firmware, module và runner đóng gói ở 01_Firmware và 02_Software. Calibration khôi phục từ research freeze ở 04_Calibration. H1 đọc calibration.txt với numeric slot 2. Model GGUF và payload sealed được chuẩn bị riêng.

Đọc HUONG_DAN_CHAY_KV260.md để kiểm tra hệ thống, nạp board, smoke và chuẩn bị E4. Đặc tả bắt buộc là 06_Evaluation/E4_PROTOCOL.md. Repo nghiên cứu được dùng để xác minh cohort và scorer nằm trong 06_Evaluation/research_e4.

**Trạng thái:** Đã xác minh bảng và encoder bằng software. Chưa chạy KV260. Gói hiện tại phục vụ kiểm tra offline và bring-up. E4 chính thức còn chặn bởi payload sealed, evidence board và instrumentation. Xem TRANG_THAI_E4.md.
