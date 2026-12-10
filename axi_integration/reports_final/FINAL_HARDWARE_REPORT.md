# Báo cáo phần cứng ShapeGEMM V2 AXI

## Phạm vi

Vivado 2022.2 phân tích checkpoint [`top.dcp`](../build/ooc-registered-reset/post_route/top.dcp) đã route của thiết kế out-of-context `shapegemm_v2_axi_top` trên FPGA `xck26-sfvc784-2LV-c`. SHA-256 của checkpoint là `6AC95CC7C7F535834645823A41976DC76AC1EF5853A6C3B38C4447EF4E52983A`. Phiên làm việc đọc checkpoint và chạy các lệnh báo cáo. RTL và IP được giữ nguyên.

## Tài nguyên

| Tài nguyên | Đã dùng | Khả dụng | Tỷ lệ |
|---|---:|---:|---:|
| CLB LUT | 26.700 | 117.120 | 22,80% |
| CLB register | 56.688 | 234.240 | 24,20% |
| Block RAM tile | 113,5 | 144 | 78,82% |
| UltraRAM | 15 | 64 | 23,44% |
| DSP48E2 | 1.031 | 1.248 | 82,61% |
| BUFGCE | 5 | 112 | 4,46% |
| Bonded IOB | 0 | 189 | 0,00% |

Block RAM gồm 111 RAMB36E2 và 5 RAMB18E2. [Báo cáo tài nguyên](utilization.rpt)

## Timing post-route

Clock `axi_clk` có chu kỳ **10,000 ns (100 MHz)**. Vivado xác nhận đạt toàn bộ ràng buộc timing đã khai báo.

| Kiểm tra | Slack xấu nhất (ns) | Tổng vi phạm (ns) | Endpoint vi phạm / đã kiểm tra |
|---|---:|---:|---:|
| Setup (WNS / TNS) | +0,909 | 0,000 | 0 / 275.767 |
| Hold (WHS / THS) | +0,055 | 0,000 | 0 / 275.767 |
| Pulse width (WPWS / TPWS) | +4,200 | 0,000 | 0 / 58.982 |

Báo cáo ghi nhận 0 endpoint nội bộ thiếu ràng buộc, 133 ngõ vào thiếu input delay và 107 ngõ ra thiếu output delay. Vivado cũng cảnh báo thiếu `HD.CLK_SRC` trên các cổng `aclk`, `aresetn` và `m_axis_tready`, làm giới hạn ước tính clock delay/skew ở chế độ OOC. Kết quả timing áp dụng cho các đường dẫn được ràng buộc trong checkpoint này. [Báo cáo timing](timing_summary.rpt) · [Log Vivado](export_post_route.log)

## Trạng thái định tuyến

Vivado báo **96.384 / 96.384 net cần định tuyến đã route đầy đủ**, với **0 net lỗi định tuyến**. Tổng cộng có 929.850 logical net, trong đó 833.466 net thuộc nhóm không cần định tuyến. [Báo cáo định tuyến](route_status.rpt)

## Công suất post-route

| Chỉ số | Công suất (W) |
|---|---:|
| **Total On-Chip Power** | **1,035** |
| **Device Static Power** | **0,293** |
| **Dynamic Power** | **0,741** |

Vivado làm tròn từng dòng đến 0,001 W, nên tổng các giá trị hiển thị có thể lệch 0,001 W. [Báo cáo công suất, mục 1](power.rpt)

### Công suất động theo tài nguyên

| Loại tài nguyên | Công suất (W) |
|---|---:|
| DSP | 0,289 |
| Signals (mạng tín hiệu) | 0,195 |
| Clocks (mạng clock) | 0,105 |
| CLB Logic | 0,103 |
| UltraRAM | 0,027 |
| Block RAM | 0,023 |

Trong nhóm CLB Logic, LUT logic chiếm 0,074 W, thanh ghi 0,018 W, LUT shift register 0,010 W và CARRY8 0,001 W. LUT distributed RAM và BUFG mỗi loại dưới 0,001 W. Vivado hiển thị nhóm Others và F7/F8 Muxes ở mức 0,000 W. [Báo cáo công suất, mục 1.1](power.rpt)

### Nguồn switching activity và giả định

- **Vectorless.** Log xác nhận Vivado lan truyền activity trên netlist đã route. Báo cáo ghi `Simulation Activity File = ---`, `Design Nets Matched = NA` và `Setting File = ---`. Phiên xuất dùng các ràng buộc trong checkpoint và thiết lập mặc định của Vivado. Clock `axi_clk` chạy ở 100 MHz theo ràng buộc 10 ns. Với ngõ vào thông thường thiếu activity được gán, Vivado mặc định toggle rate 12,5% và static probability 0,5. Clock và các tín hiệu điều khiển được nhận diện có quy tắc riêng. [Log Vivado](export_post_route.log) · [AMD UG907, Vectorless Power Analysis](https://docs.amd.com/r/2022.2-English/ug907-vivado-power-analysis-optimization/Vectorless-Power-Analysis) · [AMD UG907, Primary Inputs](https://docs.amd.com/r/2022.2-English/ug907-vivado-power-analysis-optimization/Primary-Inputs)
- **Điều kiện ước tính.** Mô hình linh kiện Production, cấp commercial, process typical. Nhiệt độ môi trường và bo mạch đều 25,0 °C, nhiệt độ junction ước tính 27,4 °C, θJA hiệu dụng 2,3 °C/W, lưu lượng gió 250 LFM, tản nhiệt medium và bo mạch medium 10 × 10 inch, 12–15 lớp. Ví dụ điện áp trong mô hình gồm VCCINT 0,720 V, VCCBRAM 0,850 V và VCCAUX 1,800 V. [Báo cáo công suất, mục 1.2 và 2](power.rpt)
- **Độ tin cậy tổng thể Medium theo Vivado.** Công cụ xếp trạng thái định tuyến, mô hình thiết bị và activity của clock/I/O ở mức High, còn activity của các nút nội bộ ở mức Medium vì dưới 25% được khai báo. Công suất động phụ thuộc vào workload thực tế, đặc biệt là dữ liệu và nhịp handshake AXI. Giá trị 1,035 W là ước tính on-chip cho checkpoint OOC theo các giả định trên. [Báo cáo công suất, mục 1.3](power.rpt) · [AMD UG907, Confidence Level](https://docs.amd.com/r/2022.2-English/ug907-vivado-power-analysis-optimization/Review-Your-Design-Power-Distribution)
