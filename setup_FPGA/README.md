# ShapeGEMM V2.1 - KV260 Deployment

## Trạng thái
- Firmware V2.1: đã build.
- Kernel module ARM64: đã build.
- llama.cpp ARM64: đã build.
- Hardware validation: chưa thực hiện.
- Calibration và E4 chính thức: đang hoàn thiện.

## Chuẩn bị
- Kria KV260, Ubuntu 22.04.
- Kernel 5.15.0-1027-xilinx-zynqmp.
- Model Qwen2.5-0.5B-Instruct-Q4_K_M.gguf.
- Đặt model trong 03_Model/.

## Trình tự triển khai
1. 01_check_system.sh
2. 02_setup_environment.sh
3. 03_load_fpga.sh
4. 04_load_driver.sh
5. 05_smoke_test.sh
6. 06_run_h0.sh
7. H1 và E4: chờ calibration và runner chính thức.

Đọc MODULE_DEPLOY.md trước khi nạp phần cứng.
Không chạy các script nạp FPGA khi chưa xác minh
firmware cũ, MMIO, clock/reset và driver.

Benchmark hiện tại chỉ phục vụ kiểm thử sơ bộ,
không sử dụng làm kết quả E4 chính thức.
