# ShapeGEMM V2.1 polling: module ngoài cây kernel cho KV260

Có thể giữ kernel Ubuntu **5.15.0-1027-xilinx-zynqmp** và `image.fit` nếu dùng đúng build ABI của kernel stock và có cách áp dụng DT overlay được hỗ trợ. Bản module nằm ở thư mục này. Bản `builtin_platform_driver` ở thư mục cha vẫn là phương án dự phòng. Chỉ dùng một driver cho hai cửa sổ MMIO. Cả hai dùng chung `../shapegemm_poll.h` và thiết bị `/dev/shapegemm-poll` mode 0600. Request ioctl 24 byte và các mã lệnh giữ nguyên.

## 1. ABI preflight

Đã đọc cây WSL. Source đúng tag `Ubuntu-xilinx-zynqmp-5.15.0-1027.31`. File `~/kv260_kernel_v2_1/output/include/config/kernel.release` hiện ghi **5.15.136+**. Cây output có `.config` và `shapegemm_poll.o` nhưng không có `Module.symvers`. Config đọc được bật `CONFIG_MODULES`, `CONFIG_MODVERSIONS`, `CONFIG_MODULE_UNLOAD`, `CONFIG_MODULE_SIG`, `CONFIG_MODULE_SIG_ALL`, `CONFIG_OF_OVERLAY` và `CONFIG_OF_FPGA_REGION`; `CONFIG_MODULE_SIG_FORCE` tắt trong config đó. Xác minh lại config và policy của kernel **đang boot**. Thành công ở bước tạo `.o` chưa kiểm tra MODPOST, CRC hay vermagic.

Trên KV260, xác nhận `uname -r` và lấy version package kernel/headers. Ưu tiên lấy cây headers ABI đúng từ `/lib/modules/5.15.0-1027-xilinx-zynqmp/build` nếu đã có, hoặc giải nén bộ Ubuntu Jammy **5.15.0-1027.31** gồm `linux-xilinx-zynqmp-headers-5.15.0-1027` và `linux-headers-5.15.0-1027-xilinx-zynqmp:arm64` vào staging. Lấy đúng cả hai phần, giữ liên kết giữa thư mục chung và thư mục flavor, xác minh `Module.symvers` và generated headers đến từ đúng bản stock. Kiểm tra symlink tuyệt đối sau khi staging. Chỉ sao chép/giải nén headers; không cài hoặc nâng cấp kernel trên MicroSD cho bước build. [Ubuntu package archive](https://security.ports.ubuntu.com/ubuntu-ports/pool/universe/l/linux-xilinx-zynqmp/) · [Linux 5.15 external modules](https://origin.kernel.org/doc/html/v5.15/kbuild/modules.html)

Ví dụ lệnh chỉ tải trên Ubuntu ARM64 có repository Jammy phù hợp:

```bash
apt download linux-xilinx-zynqmp-headers-5.15.0-1027=5.15.0-1027.31 \
    linux-headers-5.15.0-1027-xilinx-zynqmp:arm64=5.15.0-1027.31
```

Chuyển hai file `.deb` sang WSL và chạy `dpkg-deb -x FILE.deb "$HOME/kv260-stock-headers"` cho từng file. Kiểm tra chính xác release và checksum của gói trước khi sử dụng.

`CONFIG_MODVERSIONS=y` cần CRC symbol stock, đặc biệt `module_layout`. `modules_prepare` có thể tạo headers và công cụ build native nhưng không sinh `Module.symvers`. Không đổi release bằng tay, tự tạo CRC, bật `KBUILD_MODPOST_WARN` để lờ symbol thiếu hoặc dùng force-load. Nếu không lấy được `Module.symvers` chính xác từ headers/bộ build Ubuntu, dừng ở đây. Tạo lại file này từ source cần build kernel với recipe/config tương ứng và phải được phê duyệt riêng.

Trên WSL x86-64, kiểm tra các executable mà Kbuild sẽ gọi, chẳng hạn `scripts/basic/fixdep`, `scripts/mod/modpost` và `scripts/genksyms/genksyms`. Nếu headers ARM64 mang executable dành cho AArch64, không thể chạy trực tiếp trên WSL x86-64. Dùng các **host tools x86-64** được build từ đúng source tag trong cây chuẩn bị WSL rồi stage vào bản sao headers, hoặc dùng một cây build đúng ABI đã chuẩn bị native host tools. Có thể dùng `make ... modules_prepare` trên một cây source/output WSL riêng để tạo tools; bước đó không thay thế generated ABI files và CRC của headers stock. Kiểm tra executable bằng `file -L` trước khi chạy Kbuild.

## 2. Cross-compile riêng module trên WSL

Đặt working copy trên ext4, giữ cấu trúc `linux/module/` và header thư mục cha. `KDIR` bên dưới là cây headers/prepared build stock dành cho WSL, đã có host tools chạy được trên x86-64. Không trỏ vào output **5.15.136+** hiện tại.

```bash
set -e
repo=/mnt/d/GEMM/KV260_V2_1/kernel_polling
work="$HOME/kv260-shapegemm-module"
mkdir -p "$work"
cp -a "$repo/linux" "$work/"
mod="$work/linux/module"
KDIR="$HOME/kv260-stock-headers/usr/src/linux-headers-5.15.0-1027-xilinx-zynqmp"

bash "$mod/check-kbuild.sh" "$KDIR"
file -L "$KDIR/scripts/basic/fixdep" "$KDIR/scripts/mod/modpost"
make -C "$KDIR" M="$mod" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- HOSTCC=gcc modules
file "$mod/shapegemm_poll.ko"
aarch64-linux-gnu-readelf -h "$mod/shapegemm_poll.ko"
modinfo -F vermagic "$mod/shapegemm_poll.ko"
modinfo -F signer "$mod/shapegemm_poll.ko"
modprobe --dump-modversions "$mod/shapegemm_poll.ko" | grep module_layout
```

So toàn bộ vermagic với một module stock của kernel đang boot và kiểm CRC imported symbols với `Module.symvers` đúng bản. ELF phải là AArch64 relocatable. Chỉ cài bản `.ko` đã kiểm. `MODPOST` báo symbol/CRC thiếu là lỗi build cần xử lý. `CONFIG_MODULE_SIG_ALL` trong config không khiến artifact tự động được ký bằng key Ubuntu tin cậy. Nếu kernel thực thi signature hoặc lockdown, ký artifact cuối bằng key đã được kernel đích tin cậy, ví dụ với `scripts/sign-file sha512 key.pem cert.x509 shapegemm_poll.ko`. Kiểm `modinfo -F signer` và policy đích trước khi nạp. Không strip hoặc chỉnh bytes sau khi ký. Không hạ policy hay dùng force-load để vượt lỗi ABI/signature. [Linux module signing](https://docs.kernel.org/admin-guide/module-signing.html)

## 3. PL và device tree, theo đúng thứ tự

Hai overlay tách riêng bước cấu hình PL và bước tạo platform device. **PL, clock và reset phải sẵn sàng trước khi xuất hiện node polling**, kể cả khi udev tự động nạp module theo OF alias. Driver sẽ đọc VERSION tại probe, nên đọc thử MMIO khi PL chưa sẵn sàng có thể gây lỗi bus. DTC build dưới đây chỉ tạo DTBO rời và không sửa FIT.

```bash
dtc -@ -I dts -O dtb -o "$work/shapegemm-pl.dtbo" "$mod/shapegemm-pl.dtso"
dtc -@ -I dts -O dtb -o "$work/shapegemm-poll.dtbo" "$mod/shapegemm-poll.dtso"
```

1. Trên board, xác minh BSP có loader hỗ trợ DTBO và FPGA manager/region. Overlay PL mẫu cần symbol `fpga_full`, cần firmware chính xác `shapegemm_v2_1.bit.bin` trong firmware path của kernel và cơ chế FPGA region thực sự xử lý `firmware-name`. Nếu boot hiện tại đã nạp đúng PL, bỏ qua overlay PL. Nếu BSP không hỗ trợ thêm DTBO khi giữ nguyên FIT, bước deploy vẫn bị chặn cho tới khi có cơ chế boot overlay được hỗ trợ.
2. Xác minh node cũ và MMIO từ DT đang chạy cùng `/proc/iomem`. Các node DMA/accelerator cũ phải disabled hoặc không tồn tại **trước** bước tạo polling node; sửa fragment theo path/label thật của BSP nếu cần. Không giả định compatible cũ hoặc name nào là đúng trên mọi board. Không dùng overlay app cũ cùng overlay này. Module dùng request_mem_region cho DMA `0xA0000000/64 KiB` và accelerator `0xA0010000/4 KiB`; nếu đã bị giữ, probe từ chối.
3. Nạp PL đúng V2.1 bằng cơ chế BSP. Kiểm state của FPGA manager, clock/reset và provenance của ảnh. Xác minh root DT có address/size cells 2/2 trước khi áp dụng overlay polling. Giữ HP0 noncoherent, không thêm `dma-coherent` hay IRQ. Kiểm DMA translation và vùng allocation liên tục dưới 2 GiB.
4. Cài `.ko` đã xác minh vào `/lib/modules/$(uname -r)/extra/`, chạy `depmod -a`. Áp dụng overlay polling, rồi `modprobe shapegemm_poll` nếu module chưa tự nạp. Kiểm dmesg, `/dev/shapegemm-poll` và chạy VERSION probe bằng client hiện có. Sau đó chạy smoke DMA và coefficient table đã duyệt. [Linux OF overlay notes](https://www.kernel.org/doc/html/latest/devicetree/overlay-notes.html)

Nếu kernel đang chạy có Xilinx OF configfs và đã mount configfs, có thể dùng ví dụ sau từ shell root trên board. Chỉ chạy đoạn PL khi cần nạp ảnh và đã xác minh `fpga_full`. Hoàn thành kiểm tra bước 2–3 trước khi chạy đoạn polling.

```bash
overlays=/sys/kernel/config/device-tree/overlays
test -d "$overlays"
mkdir "$overlays/shapegemm-pl"
cat shapegemm-pl.dtbo > "$overlays/shapegemm-pl/dtbo"
cat "$overlays/shapegemm-pl/status"
# Kiểm tra FPGA manager báo PL đã sẵn sàng trước đoạn kế tiếp.
```

```bash
mkdir "$overlays/shapegemm-poll"
cat shapegemm-poll.dtbo > "$overlays/shapegemm-poll/dtbo"
cat "$overlays/shapegemm-poll/status"
modprobe shapegemm_poll
test -c /dev/shapegemm-poll
```

Không tạo node polling nếu PL overlay lỗi, FPGA manager chưa báo sẵn sàng, hoặc MMIO còn xung đột. Source tag hiện có FPGA-region notifier chạy ở PRE_APPLY và OF configfs có thuộc tính nhị phân `dtbo`. Đây là bằng chứng từ source/config, không phải kết quả áp dụng trên board đang boot.

## 4. Lifecycle và tháo module

- `sg_open` độc quyền một phiên; `fops.owner` giữ module trong suốt lifetime của fd. Khóa phiên tuần tự hóa ioctl, thao tác DMA và đóng. `sg_release` thực hiện reset/drain như phiên built-in, nhưng để DMA halted khi trả phiên. Mở lần sau khởi tạo lại và nạp lại coefficient table theo contract hiện tại.
- Mỗi lần ghi LENGTH đánh dấu DMA có thể truy cập bộ nhớ. Reset chỉ xác nhận quiescence sau khi RESET đã clear và cả hai channel báo HALTED. Nếu recovery lỗi, fd kế tiếp bị từ chối và một module ref bổ sung chặn `rmmod` thông thường cho đến khi reboot. Các DMA buffers được cấp phát thủ công để không bị devres giải phóng khi chưa xác nhận halt.
- Remove huỷ misc registration trước khi lấy mutex để tránh đảo lock với `misc_open`. Remove chặn ioctl mới, chờ thao tác đang giữ mutex, xác nhận/đưa DMA về halted rồi mới giải phóng. Nếu platform bị detach khi vẫn còn fd, fd cũ giữ state bằng kref và ioctl trả `ENODEV`. Close sau detach không đọc MMIO.
- Linux 5.15 không cho driver dựa vào return code của remove để ngăn unbind. Nếu DMA halt vẫn không xác nhận được, callback giữ DMA buffers và giữ cả hai MMIO reservations đến reboot. Tên reservation được cấp phát riêng để không tham chiếu module đã unload. Nếu reset thất bại ngay tại probe, driver giữ reservations, chưa cấp phát DMA buffers và không xuất device node. Đường shutdown cố halt DMA mà không giải phóng buffers.
- Quy trình thường: dừng inference, đóng toàn bộ fd, chạy `rmmod shapegemm_poll`, kiểm đã unload sạch, sau đó mới gỡ overlay polling. Chỉ gỡ overlay PL hoặc đổi ảnh sau cùng. **Không gỡ overlay, reprogram PL, tháo clock/reset hoặc force-unload khi bound.** Driver có thể xử lý platform detach khi MMIO vẫn còn sống; phần mềm không thể bảo vệ giao dịch MMIO nếu PL đã bị tháo trước. Nếu thấy quarantine hoặc rmmod bị giữ do recovery, reboot có kiểm soát với PL giữ nguyên cho đến reset hệ thống.

Kiểm thử cần trên board: probe VERSION, single open, `rmmod` khi fd mở phải bị từ chối, RX đang armed rồi đóng fd phải drain/halt và unload được, mở lại phải nạp bảng mới. Với fault recovery, kiểm quarantine/no reopen/no unload thường trong môi trường thử có thể reboot. Bản này chưa được build thành `.ko`, nạp lên board hoặc tích hợp vào FIT.

Kiểm tra offline đã thực hiện: DTC 1.6.1 build cả hai DTBO vào vùng tạm WSL. `fdtget` xác nhận fixup `fpga_full` và hai resource đúng thứ tự. Kiểm cú pháp Bash của preflight và đối chiếu hash bản built-in/UAPI với E4 đều đạt.
