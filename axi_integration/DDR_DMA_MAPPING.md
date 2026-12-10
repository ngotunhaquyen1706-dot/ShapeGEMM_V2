# DDR và AXI DMA trên KV260

Dùng một AXI DMA ở Direct Register Mode, có MM2S và S2MM, tắt Micro DMA, SG và Control/Status Streams. Cả hai stream rộng 64 bit. Chọn địa chỉ DMA 64 bit, data width memory-mapped 64 bit ở cả hai cổng DMA, và length width 26. SmartConnect chuyển độ rộng nếu PS HP/HPC dùng 128 bit. Một clock 100 MHz cho AXI wrapper và DMA. Peak ở mỗi stream là 800 MB/s trước overhead header, stall và DDR. Wrapper gửi 128 B kết quả trong mỗi record QK/AV 136 B. Q/K/V/A8 có 32 B dữ liệu mỗi record 40 B. [AMD PG021 về Simple DMA](https://docs.amd.com/r/en-US/axi_dma/Direct-Register-Mode-Simple-DMA)

| Bộ đệm DMA | Dung lượng yêu cầu |
|---|---:|
| KEEP + QK S2MM | `16 * B + 136 * 32 * B * (B+1)/2` byte với `B = ceil(tokens/32)`, tối đa 9.053.184 byte |
| AV S2MM | `272 * tokens` byte, tối đa 557.056 byte |
| A8 MM2S | `40 * 32 * tổng KEEP count` byte, tối đa 2.662.400 byte nếu gộp cả pha |
| Q, K hoặc V MM2S | Mỗi loại tối đa `40 * 64 * B` byte, 163.840 byte |

S2MM được cấp dung lượng đủ cho cả frame. DMA chốt số byte thật khi nhận TLAST. Cấp phát buffer bằng Linux DMA API hoặc cơ chế tương đương với ánh xạ DMA đúng, thực hiện đồng bộ cache trước khi trao buffer cho DMA và trước khi CPU đọc lại. Chọn địa chỉ buffer căn 64 byte để tương thích khi tắt DRE và phù hợp với cache. Giữ input, output và metadata của từng job riêng đến khi DMA báo hoàn tất. [AMD PG021 về S2MM_LENGTH](https://docs.amd.com/r/en-US/axi_dma/S2MM_LENGTH-S2MM-DMA-Buffer-Length-Register-Offset-58h)

Trong preload, gửi representatives, bốn block Q đầu, và K/V đầy đủ khi cần. Gửi Q còn lại sau START, đồng thời với S2MM, để Q stall không chặn việc nạp dữ liệu bắt buộc. Sau QK, nạp A8 khi S2MM của AV đã chạy. CPU chờ cả MM2S và S2MM theo pha trước khi tái sử dụng bộ nhớ.

Nếu IRQ báo lỗi hoặc DMA timeout, ngừng phát transfer mới và loại bỏ partial frame. Phát ABORT nếu core còn busy. Cách phục hồi xác định trên board là reset DMA cùng wrapper bằng đường reset tích hợp rồi nạp lại descriptor và K/V. Nếu S2MM vẫn nhận, có thể drain nốt record đã chốt trước khi reset DMA. ABORT và SOFT_RESET có thể kết thúc trước TLAST, vì vậy S2MM của frame bị hủy có thể cần reset để thoát. Hoàn tất phục hồi trước CONFIG tiếp theo.

