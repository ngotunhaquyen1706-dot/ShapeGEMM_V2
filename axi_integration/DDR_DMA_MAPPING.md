# DDR và AXI DMA trên KV260

Dùng một AXI DMA ở Direct Register Mode, có MM2S và S2MM, tắt Micro DMA, SG và Control/Status Streams. Cả hai stream rộng 64 bit. Chọn địa chỉ DMA 64 bit, data width memory-mapped 64 bit ở cả hai cổng DMA, và length width 26. SmartConnect chuyển độ rộng nếu PS HP/HPC dùng 128 bit. Một clock 100 MHz cho AXI wrapper và DMA. Peak ở mỗi stream là 800 MB/s trước overhead header, stall và DDR. Wrapper gửi 128 B kết quả trong mỗi record QK/AV 136 B. Q/K/V/A8 có 32 B dữ liệu mỗi record 40 B. [AMD PG021 về Simple DMA](https://docs.amd.com/r/en-US/axi_dma/Direct-Register-Mode-Simple-DMA)

| Bộ đệm DMA | Dung lượng yêu cầu |
|---|---:|
| Lambda/Delta MM2S | 8.064 byte, nạp một lần khi khởi tạo model hoặc khi thay bảng |
| KEEP + QK S2MM | `16 * B + 136 * 32 * B * (B+1)/2` byte với `B = ceil(tokens/32)`, tối đa 9.053.184 byte |
| AV S2MM | `272 * tokens` byte, tối đa 557.056 byte |
| A8 MM2S | `40 * 32 * tổng KEEP count` byte, tối đa 2.662.400 byte nếu gộp cả pha |
| Q, K hoặc V MM2S | Mỗi loại tối đa `40 * 64 * B` byte, 163.840 byte |

S2MM được cấp dung lượng đủ cho cả frame. DMA chốt số byte thật khi nhận TLAST. Cấp phát buffer bằng Linux DMA API hoặc cơ chế tương đương với ánh xạ DMA đúng, thực hiện đồng bộ cache trước khi trao buffer cho DMA và trước khi CPU đọc lại. Chọn địa chỉ buffer căn 64 byte để tương thích khi tắt DRE và phù hợp với cache. Giữ input, output và metadata của từng job riêng đến khi DMA báo hoàn tất. [AMD PG021 về S2MM_LENGTH](https://docs.amd.com/r/en-US/axi_dma/S2MM_LENGTH-S2MM-DMA-Buffer-Length-Register-Offset-58h)

Trong preload, gửi representatives, bốn block Q đầu, và K/V đầy đủ khi cần. Gửi Q còn lại sau START, đồng thời với S2MM, để Q stall không chặn việc nạp dữ liệu bắt buộc. Sau QK, nạp A8 khi S2MM của AV đã chạy. CPU chờ cả MM2S và S2MM theo pha trước khi tái sử dụng bộ nhớ.

Nếu IRQ báo lỗi hoặc DMA timeout, ngừng phát transfer mới và loại bỏ partial frame. Phát ABORT nếu core còn busy. Cách phục hồi xác định trên board là reset DMA cùng wrapper bằng đường reset tích hợp, nạp lại bảng hệ số, sau đó nạp descriptor và K/V. Nếu S2MM vẫn nhận, có thể drain nốt record đã chốt trước khi reset DMA. ABORT và SOFT_RESET có thể kết thúc trước TLAST, vì vậy S2MM của frame bị hủy có thể cần reset để thoát. Hoàn tất phục hồi trước CONFIG tiếp theo.

## Ví dụ nạp bảng từ CPU

Dùng DMA MM2S hiện có với một transfer. Driver giữ quyền sử dụng độc quyền MM2S và accelerator trong suốt phiên. Các helper dưới đây đại diện cho MMIO có thứ tự và DMA API của hệ điều hành hoặc SDK.

```c
// Accelerator idle, cả hai kênh DMA đã kết thúc.
int load_coefficients(const uint64_t words[1008], struct dma_buffer *buf)
{
    for (unsigned i = 0; i < 1008; ++i) {
        if (words[i] >> 39)
            return BAD_TABLE;
        buf->cpu_words[i] = cpu_to_le64(words[i]);
    }

    dma_sync_for_device(buf, 8064, DMA_TO_DEVICE);
    write32(COEFF_CTRL, COEFF_BEGIN);
    if (read32(COEFF_STATUS) != COEFF_LOADING)
        return BEGIN_FAILED;

    // Helper chỉ trả true khi MM2S hoàn tất, trả false khi lỗi hoặc timeout.
    if (!mm2s_start(buf->dma_address, 8064) ||
        !wait_mm2s_success_polling_coeff_status()) {
        mm2s_stop_or_reset_and_wait_idle();
        write32(COEFF_CTRL, COEFF_ABORT);
        return TRANSFER_FAILED;
    }

    uint32_t status = read32(COEFF_STATUS);
    if (status != ((1008u << 8) | COEFF_LOADING)) {
        write32(COEFF_CTRL, COEFF_ABORT);
        return BAD_FRAME;
    }
    write32(COEFF_CTRL, COEFF_COMMIT);
    status = read32(COEFF_STATUS);
    return status == ((1008u << 8) | COEFF_TABLE_VALID) ? OK : COMMIT_FAILED;
}

// Sau OK và CONFIG_READY, ghi JOB, MODEL, rồi COMMAND.CONFIG.
// Gửi representative và operand, đợi START_READY, rồi COMMAND.START.
// Các job tiếp theo dùng lại bảng đã COMMIT.
```

Theo dõi COEFF_STATUS.ERROR trong khi đợi DMA, vì loader hạ TREADY khi lỗi. Khi hủy, dừng hoặc reset DMA trước BEGIN tiếp theo để beat cũ không đi vào bảng mới. Nếu phục hồi bằng reset phần cứng chung của DMA và wrapper, nạp lại bảng trước CONFIG.

