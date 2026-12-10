# Checkpoint tích hợp ShapeGEMM V2 AXI

| Giai đoạn | Trạng thái |
|---|---|
| Phân tích | Chọn AXI-Lite 32 bit, một AXI DMA và hai stream 64 bit, chung clock 100 MHz. |
| RTL | Đã thêm wrapper, tập lệnh phần mềm, bộ thu record và bộ phát record KEEP/QK/AV. |
| Smoke XSIM | PASS, một job 32 token và các phép thử giao thức. |
| Regression XSIM | PASS standard 19/19, recovery 9/9, directed 2/2 tới 2.048 token và chunking workspace 2. |
| Synthesis và route | PASS post-synthesis và post-route OOC ở 10 ns trên các đường đã constraint. WNS +0,909 ns, WHS +0,055 ns sau route. Cả 96.384 net cần route đã được route. |
| IP Packager | PASS integrity và Vivado Validate Design với gói thử cùng AXI DMA 7.1. |
| Gói IP triển khai | BLOCKED, thiếu bảng Lambda/Delta chính thức. |
| KV260 và llama.cpp | Chờ IP triển khai và kiểm thử phần cứng. |

## Tệp bàn giao

- `shapegemm_v2_axi_top.sv` chứa wrapper AXI.
- `tb_shapegemm_v2_axi.sv` và `run_axi_sim.ps1` chạy kiểm chứng qua AXI với Golden vectors sẵn có.
- `axi_ooc.xdc` và `run_axi_ooc.tcl` đo synthesis, route và STA với part KV260.
- `package_axi_ip.tcl` đóng gói IP và kiểm tra integrity.
- Tài liệu giao tiếp gồm [kiến trúc](AXI_ARCHITECTURE.md), [register map](AXI_REGISTER_MAP.md), [định dạng packet](AXI_PACKET_FORMAT.md) và [DDR/DMA](DDR_DMA_MAPPING.md).
- Kết quả và thao tác tái lập gồm [verification](AXI_VERIFICATION_REPORT.md), [timing/tài nguyên](AXI_TIMING_RESOURCE_REPORT.md) và [đóng gói/Block Design](IP_PACKAGING_GUIDE.md).

Mọi source mới, báo cáo và checkpoint nằm trong thư mục này. Lõi, Golden Model và kết quả các lượt verification trước vẫn dùng nguyên bản. Bảng hệ số duy nhất tìm được là fixture trong `../sim/coefficients_test.mem` và các bản sao trong build. Gói thử nghiệm dùng vendor `fixture.invalid` và nằm dưới `build`. Gói chính thức tại `D:/GEMM/IP_Repository/ShapeGEMM_V2_AXI` chờ bảng hiệu chuẩn.
