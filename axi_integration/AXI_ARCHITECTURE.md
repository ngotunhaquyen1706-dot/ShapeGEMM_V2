# Kiến trúc AXI

`shapegemm_v2_axi_top` bọc `shapegemm_v2_top` qua đúng các cổng hiện có. RTL lõi giữ cơ chế clear valid của representative, kiểm tra KV residency, scheduler, workspace và tích lũy INT32. AXI-Lite 32 bit và hai stream 64 bit cùng dùng `aclk` và `aresetn`. Wrapper có một record ingress và một record egress. Nó chốt toàn bộ kết quả trước khi trả ready cho lõi, sau đó gửi header và các beat dữ liệu. Các beat đang chờ luôn giữ data, keep và last ổn định.

1. CPU ghi descriptor rồi phát CONFIG. Lõi clear valid và vào LOAD. Nạp đủ bốn segment cho mỗi Q representative, và mỗi K representative trong job nạp mới.
2. Nạp Q của tối đa bốn block đầu và toàn bộ K/V nếu không reuse. Chờ START_READY. Chuẩn bị S2MM cho pha QK trước khi phát START. MM2S có thể tiếp tục gửi Q còn lại đồng thời với S2MM. Lõi giới hạn Q tối đa hai cửa sổ bốn block, gồm cửa sổ hiện tại.
3. CPU nhận KEEP và QK qua S2MM. Khi đã thấy TLAST qua DMA và AV_READY qua AXI-Lite, CPU khôi phục logits từ scale Q/K, áp causal/tail mask, tính một max cho từng query token qua mọi chunk và lượng tử hóa A8 theo hợp đồng core. Giữ hệ số chuẩn hóa hàng để phục hồi AV. [Hợp đồng số học của host](../HOST_INTERFACE.md)
4. Chuẩn bị S2MM cho AV, phát AV_START rồi gửi A8 theo đúng tag và thứ tự của QK. S2MM phải tiếp tục nhận AV trong lúc MM2S đẩy A8, vì lõi có thể chặn A8 khi cần thoát kết quả của query trước.
5. Đợi S2MM hoàn thành AV, kiểm tra DONE và BUSY, rồi mới tái sử dụng buffer. Wrapper chặn CONFIG khi còn record đầu ra. Host quản lý hoàn tất DMA và cache.

Mỗi request START chỉ phát một lần trong job. CONFIG của job mới giữ được resident K/V nếu context, layer, group và epoch khớp. Đổi epoch khi nội dung hoặc cách tiền xử lý KV đổi. CLEAR xóa trạng thái sticky ở idle. ABORT dùng đường hủy của lõi và xóa record đang nhận. SOFT_RESET reset lõi, làm mất KV residency và xóa trạng thái sticky. ABORT và SOFT_RESET cho phép record đầu ra đã chốt thoát với AXI đúng chuẩn. Khi hủy giữa frame DMA, reset đồng bộ DMA và wrapper hoặc drain record đã chốt trước khi reset DMA. [Khôi phục DMA](DDR_DMA_MAPPING.md)
