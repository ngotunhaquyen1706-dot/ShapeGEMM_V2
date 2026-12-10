# Định dạng stream

Mọi beat 64 bit có TKEEP=0xFF. Header là số nguyên little-endian 64 bit, tiếp theo là payload từ word thấp lên word cao. Lane 0 ở bit thấp nhất. Host ghi 0 ở bit dành riêng. Padding token theo hợp đồng lõi. [Định dạng operand](../HOST_INTERFACE.md)

## MM2S nạp Lambda/Delta

Sau COEFF_CTRL.BEGIN, gửi một frame 8.064 byte gồm đúng 1.008 beat, từ địa chỉ coefficient 0 đến 1.007. Frame không có header. Mỗi beat có TDATA[63:39]=0, Lambda unsigned Q14 ở [38:24], Delta signed Q12 ở [23:0] và TKEEP=0xFF. Chỉ beat 1.008 đặt TLAST=1. Địa chỉ là `profile*336 + layer*14 + head`. DDR lưu mỗi beat dưới dạng uint64 little-endian.

Giữ TVALID và beat ổn định khi TREADY thấp. Chỉ handshake hợp lệ mới ghi RAM và tăng WORD_COUNT. Loader vẫn nhận beat đến trước COMMIT để báo lỗi nếu có dữ liệu thừa sau TLAST. CPU đợi DMA hoàn tất và kiểm tra COEFF_STATUS trước COMMIT.

## MM2S inference

| Loại [2:0] | Header | Payload và kích thước record |
|---|---|---|
| 0 REP | [3] K=1/Q=0, [9:4] block, [11:10] segment, [31:12] scale U20/Q16 | 16 mã S8, 24 B cả header |
| 1 Q | Chỉ có loại, thứ tự implicit | 32 mã S8, 40 B |
| 2 K | Chỉ có loại, K được transpose theo hợp đồng lõi | 32 mã S8, 40 B |
| 3 V | Chỉ có loại, thứ tự implicit | 32 mã S8, 40 B |
| 4 A8 | [18:3] job, [24:19] query, [30:25] key, [36:31] tile, [42:37] chunk, [48:43] batch, [53:49] row | 32 hệ số A8 U8, 40 B |

Scale REP đi cùng từng segment. Gửi bốn segment theo thứ tự 0–3 với cùng scale cho mỗi representative. Q/K/V dùng block tăng dần, 64 record/block. Một transfer MM2S chứa một hoặc nhiều record nguyên vẹn. Chỉ beat payload cuối của transfer có TLAST. MM2S có thể tạm dừng giữa hai transfer hoặc giữa các beat. Để chuyển pha bằng lệnh AXI-Lite, chờ transfer MM2S hoàn tất, rồi chờ bit readiness tương ứng để record cuối được lõi tiếp nhận.

## S2MM

Header chung [1:0] loại, [17:2] job, [23:18] query block.

| Loại | Trường riêng của header | Payload và kích thước record |
|---|---|---|
| 0 KEEP | [30:24] count | Mask 64 bit, bit K ứng với key block K. 16 B cả header. |
| 1 QK | [29:24] key, [35:30] tile, [41:36] chunk, [47:42] batch, [53:48] packed tile, [58:54] row, [59] chunk last, [60] query last, [61] batch last | 32 lane S32, hai lane mỗi beat, 136 B |
| 2 AV | [28:24] row, [29] half, [30] query last | 32 lane S32, hai lane mỗi beat, 136 B |

S2MM có đúng một TLAST ở cuối frame KEEP/QK và một TLAST ở cuối frame AV. Chunk/query/batch last trong header là metadata của lõi. QK gửi 32 row mỗi retained tile kể cả tail. Tính số token hợp lệ của một block `b` bằng `min(32, token_count - 32*b)`. AV chỉ gửi row hợp lệ, half 0 chứa channel 0–31 và half 1 chứa channel 32–63. Đọc từng lane như signed int32, giữ nguyên bit pattern.
