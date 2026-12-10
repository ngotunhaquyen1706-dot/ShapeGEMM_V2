# ABI module và FPGA

Module AArch64 được đóng gói cho Ubuntu Kria 5.15.0-1027-xilinx-zynqmp với MODVERSIONS. Dùng hai MMIO 0xA0000000/64 KiB và 0xA0010000/4 KiB, hai coherent buffers 9 MiB và mask 31 bit. DT root 2/2. PL overlay cần symbol fpga_full. Polling overlay tạo platform device với compatible shapegemm,v2-1-poll.

Probe đọc VERSION rồi reset DMA. Release gọi recovery nhưng không cung cấp kết quả halt để userspace xác nhận detach. Remove có thể quarantine buffers/MMIO và vẫn trả thành công. Script unload giữ PL và yêu cầu controlled reboot theo hướng dẫn.

Chỉ dùng module khớp ABI/hash và policy board. Artifact hiện unsigned. Nếu policy yêu cầu chữ ký hoặc ABI khác, nhận release module đúng policy từ nhóm tích hợp. Không dùng force hoặc đổi signing policy.
