# Register map AXI4-Lite

Địa chỉ byte tương đối, dữ liệu 32 bit, little-endian. AW và W có thể đến theo thứ tự bất kỳ. B và R giữ đến handshake. Các byte được chọn bởi WSTRB. Truy cập offset không hợp lệ, ghi thanh ghi RO hoặc phát lệnh sai điều kiện trả SLVERR. Byte ngoài WSTRB được xem là 0 khi giải mã lệnh.

| Offset | Thanh ghi | Truy cập | Bit |
|---|---|---|---|
| 0x00 | COMMAND | WO | [0] CONFIG, [1] START, [2] AV_START, [3] ABORT, [4] SOFT_RESET, [5] CLEAR. Mỗi lần ghi chọn một lệnh. Ghi 0 là no-op. |
| 0x04 | STATUS | RO | [0] BUSY, [1] DONE sticky, [2] ERROR sticky, [3] START_READY, [4] AV_READY, [5] CONFIG_READY, [11:8] ERROR_CODE. Các bit còn lại đọc 0. |
| 0x08 | JOB | RW | [15:0] job ID, [27:16] token count 1–2048, [31:28] KV group [3:0]. |
| 0x0C | MODEL | RW | [15:0] KV epoch, [20:16] layer 0–23, [24:21] head 0–13, [26:25] profile 0–2, [30:27] KV group [7:4], [31] KV reuse. |
| 0x10 | STATUS_JOB | RO | [15:0] job ID mà lõi chốt tại CONFIG. |
| 0x14 | CYCLES | RO | Số chu kỳ BUSY kể từ CONFIG, gồm thời gian chờ phần mềm và drain output, modulo 2^32. |
| 0x18 | VERSION | RO | 0x00020001. |
| 0x1C | COEFF_CTRL | WO | [0] BEGIN, [1] COMMIT, [2] ABORT. Ghi một lệnh mỗi lần. Ghi 0 là no-op. |
| 0x20 | COEFF_STATUS | RO | [0] LOADING, [1] TABLE_VALID, [2] ERROR, [18:8] WORD_COUNT. Các bit khác đọc 0. |

JOB và MODEL chỉ ghi khi lõi idle và serializer trống. CONFIG xóa DONE và làm mới bộ đếm. CLEAR chỉ hợp lệ ở idle và xóa DONE/ERROR. ERROR phải được clear hoặc reset trước CONFIG tiếp theo. START chỉ gửi sau khi nạp xong dữ liệu ban đầu và START_READY=1. START sớm trong LOAD có thể tạo core error 3. AV_READY lên khi lõi đợi AV và record QK cuối đã ra stream. BUSY giữ trong khi lõi chạy hoặc serializer còn dữ liệu. DONE ghi nhận hoàn thành ở lõi, vì vậy CPU vẫn cần đợi S2MM hoàn tất. IRQ mức cao khi DONE hoặc ERROR sticky.

BEGIN chỉ hợp lệ khi lõi idle, serializer trống và phiên nạp trước đã kết thúc. BEGIN xóa TABLE_VALID, ERROR và WORD_COUNT. CONFIG_READY giữ 0 cho đến khi COMMIT thành công. CONFIG và START bị từ chối khi chưa có bảng hợp lệ. STATUS.BUSY, STATUS.ERROR và IRQ vẫn theo job inference. Phần mềm theo dõi phiên nạp qua COEFF_STATUS.

WORD_COUNT đếm số beat đã ghi. Sai framing hoặc có beat thừa trước COMMIT sẽ đặt ERROR và dừng TREADY. COMMIT yêu cầu phiên đang mở, đúng 1.008 word và framing hợp lệ. COMMIT sớm hoặc sau lỗi trả SLVERR, kết thúc phiên và giữ bảng invalid. ABORT kết thúc phiên, đặt ERROR và giữ bảng invalid. SOFT_RESET hủy phiên đang nạp, đồng thời bảo toàn bảng đã COMMIT khi không có phiên nạp. Hardware reset xóa TABLE_VALID và WORD_COUNT.

| Mã lỗi | Ý nghĩa |
|---|---|
| 1 | Descriptor ngoài miền |
| 2 | KV reuse không khớp residency |
| 3 | Lỗi LOAD, representative không hợp lệ hoặc START sớm |
| 4 | A8 sai tag hoặc dữ liệu ở lane bị mask khác 0 |
| 5 | ABORT |
| 8 | Sai loại record, TKEEP hoặc TLAST ở giữa record |
