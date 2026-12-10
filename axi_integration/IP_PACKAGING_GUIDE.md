# Đóng gói và đưa IP vào Block Design

IP `user.org:accelerator:ShapeGEMM_V2_AXI:2.1` dùng `coefficient_ram` được CPU nạp qua DMA. Tcl đóng gói và IP triển khai không cần `coefficients.mem`. Testbench vẫn dùng `sim/coefficients_test.mem` làm dữ liệu kiểm thử.

Sau khi regression PASS, chạy Vivado 2022.2 từ workspace để đóng gói trong project tạm độc lập.

```powershell
& C:/VIVADO/Vivado/2022.2/bin/vivado.bat -mode batch -nojournal -log ShapeGEMM_V2/axi_integration/build/package-v2.1.log -source ShapeGEMM_V2/axi_integration/package_axi_ip.tcl
```

Đích mặc định là `ShapeGEMM_V2/ip_repo/ShapeGEMM_V2_AXI_v2_1`. Có thể truyền đích riêng qua `-tclargs <IP destination>`. Script từ chối ghi đè đích đã tồn tại. Metadata clock cho phép Vivado lấy tần số từ nguồn clock nối với `aclk`.

1. Thêm `ShapeGEMM_V2/ip_repo` vào IP Repository, refresh catalog và chọn IP phiên bản 2.1.
2. Với KV260, thêm Zynq UltraScale+ MPSoC, ShapeGEMM V2 AXI, AXI DMA, SmartConnect và Processor System Reset.
3. Cấu hình DMA Simple Mode, stream và memory map 64 bit, địa chỉ 64 bit, length width 26. Nối PS AXI master qua SmartConnect đến `s_axi` của ShapeGEMM và S_AXI_LITE của DMA. Nối M_AXI_MM2S và M_AXI_S2MM đến PS S_AXI_HP/HPC qua SmartConnect. Nối `M_AXIS_MM2S` → `s_axis` và `m_axis` → `S_AXIS_S2MM`.
4. Dùng clock PL 100 MHz chung và reset đồng bộ active-low. Nối IRQ nếu driver dùng ngắt.
5. Assign Address hai bus AXI-Lite, cập nhật địa chỉ base trong driver và Validate Design. Thực hiện synthesis, implementation và kiểm tra timing ở giai đoạn triển khai board.
6. Driver kiểm tra VERSION 0x00020001 và nạp bảng hiệu chuẩn của model từ DDR trước CONFIG đầu tiên. [Quy trình DMA và ví dụ CPU](DDR_DMA_MAPPING.md)
