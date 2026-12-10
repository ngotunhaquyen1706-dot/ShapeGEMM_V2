# Hướng dẫn chạy KV260

## 1. Khởi động và chuẩn bị runtime

Khởi động SD Ubuntu hỗ trợ BSP Kria. Có console độc lập với SSH để đọc lỗi và phục hồi. FPGA cần kernel 5.15.0-1027-xilinx-zynqmp và headers stock cùng phiên bản. Gói module hiện unsigned. Nếu kernel bắt buộc chữ ký, dừng và nhận module đã ký theo policy. Không thay boot image, kernel hoặc policy để vượt lỗi.

Từ thư mục setup_FPGA của bản release đã cập nhật:

```bash
sha256sum -c SHA256SUMS.txt --quiet
(cd 04_Calibration && sha256sum -c SHA256SUMS.txt --quiet)
for f in 05_Scripts/*.sh; do bash -n "$f" || exit 1; done
uname -a
```

**PASS:** tất cả các kiểm tra trên thành công. Nếu mismatch, lấy lại file nguyên byte từ release. Đặt GGUF tại 03_Model/qwen2.5-0.5b-instruct-q4_k_m.gguf, hoặc chọn biến SHAPEGEMM_MODEL khi setup và tham số --model khi chạy. SHA-256 bắt buộc là 74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db.

```bash
sha256sum 03_Model/qwen2.5-0.5b-instruct-q4_k_m.gguf
bash 05_Scripts/02_setup_environment.sh
```

**PASS:** cài dependency từ apt, tạo .venv, kiểm import, calibration, checksum nội bộ archive, AArch64 ELF và thư viện. Mức dự phòng chẩn đoán là 2 GiB RAM khả dụng và 512 MiB đĩa trống. Runner cần glibc 2.34, GLIBCXX_3.4.30 và libgomp. Nếu setup lỗi, xem stderr và runtime/.extract.*/ldd.log nếu đã có. Giữ nguyên archive. Kiểm ABI FPGA riêng:

```bash
bash 05_Scripts/02_setup_environment.sh --fpga
```

Nếu thiếu stock headers đúng ABI hoặc apt không có package cũ, lấy headers từ nguồn Ubuntu/BSP đúng bản, rồi thử lại. Khi kernel hoặc CRC sai, dừng.

## 2. H0 CPU Dense

```bash
bash 05_Scripts/06_run_h0.sh --context 512 --threads 4
bash 05_Scripts/06_run_h0.sh --context 512 --threads 4 --task nll
bash 05_Scripts/06_run_h0.sh --context 512 --threads 4 --task greedy --generate 8
```

**PASS:** mỗi lượt có thư mục H0-* mới trong 07_Results, chứa runner.jsonl, stderr, syscall traces và summary.json. Wrapper yêu cầu full-prefix Q đủ 24 lớp và không có polling-device activity. Các token IDs, next-token target và EOS có trong DIAGNOSTIC_ONLY/manifest.json. Nếu không có summary, đọc stderr và exit code. H0 chạy trước hoặc độc lập với PL.

## 3. Preflight trước PL

```bash
mkdir -p 07_Results/board-review
sudo bash 05_Scripts/01_check_system.sh before-pl > 07_Results/board-review/before-pl.snapshot.json
sudo dtc -I fs -O dts /sys/firmware/devicetree/base > 07_Results/board-review/before-pl.dts
sudo cat /proc/iomem > 07_Results/board-review/before-pl.iomem
cp 06_Evaluation/board_review_template.json 07_Results/board-review/before-pl.review.json
```

**PASS kiểm phần mềm:** snapshot JSON có đúng board, Ubuntu/kernel, CRC, policy, FPGA manager/configfs, DT 2/2, fpga_full, CMA và hash. Hai MMIO windows không bị claim. Nếu snapshot thiếu, dừng. Người phụ trách board điền review bằng các bằng chứng sau:

- Mục bsp_and_legacy_owners cần chứng cứ SD/BSP và live DT, app PL cũ đã dừng, các node DMA/GEMM cũ không hoạt động và không còn claim. Gom ảnh/chữ từ console và lệnh BSP vào attachment có nguồn.
- Mục dma_translation_and_cma cần chứng cứ BSP hiện chạy về HP0, dma-ranges, low DDR và CMA. Các thông số mong đợi là dma_address_ceiling 0x7fffffff, coherent_buffer_bytes_each 9437184 và hp_port HP0. CmaFree đạt ngưỡng vẫn cần xác nhận allocation qua probe.
- Chép snapshot_sha256 từ snapshot JSON. Ghi reviewer, đường tương đối đến attachment, SHA-256 của attachment và nhận xét kỹ thuật. before-pl chưa cần live_clock_and_reset. Thiếu bằng chứng thì dừng ở bước này.

```bash
sudo bash 05_Scripts/03_load_fpga.sh 07_Results/board-review/before-pl.review.json
```

**PASS:** báo load-pl và pl-ready. Nếu apply lỗi hoặc SSH ngắt sau applying-pl, giữ PL, xem console và controlled reboot theo BSP. Tránh thử lại thay PL trên cùng boot khi trạng thái đã chuyển tiếp.

## 4. Clock/reset và bind module

```bash
sudo bash 05_Scripts/01_check_system.sh after-pl > 07_Results/board-review/after-pl.snapshot.json
cp 06_Evaluation/board_review_template.json 07_Results/board-review/after-pl.review.json
```

Tạo review khớp snapshot mới. Bổ sung mục live_clock_and_reset với tên probe/clock, rate đo được 99999001 hoặc 100000000 Hz, observation reset deasserted và attachment SHA-256. Ghi nguồn đọc trạng thái từ BSP hoặc ILA của đúng miền DMA/accelerator. Clock report tĩnh hay FPGA manager operating riêng lẻ chưa đủ. Nếu BSP chưa làm lộ trạng thái cần thiết, dừng và liên hệ người phụ trách board. Không dò MMIO vật lý.

```bash
sudo bash 05_Scripts/04_load_driver.sh 07_Results/board-review/after-pl.review.json
sudo bash 05_Scripts/05_smoke_test.sh
```

**PASS:** báo driver-ready. version.json xác nhận V2.1 polling và coefficient.json xác nhận commit bảng đúng hash. Khi probe không tạo node, VERSION sai, DMA timeout hoặc log báo quarantine, dừng, giữ PL và lưu dmesg/console. Không load lại trong cùng boot. Đây là smoke VERSION/upload, chưa xác nhận integer parity E4.

## 5. H1 và benchmark sơ bộ

```bash
sudo bash 05_Scripts/07_run_h1.sh --context 512 --threads 4
sudo bash 05_Scripts/07_run_h1.sh --context 512 --threads 4 --task nll
sudo bash 05_Scripts/07_run_h1.sh --context 512 --threads 4 --task greedy --generate 8
```

**PASS:** có summary.json. Wrapper dùng calibration.txt freeze và numeric slot 2. Kiểm Q full-prefix 24 lớp và 672 RX_FINISH thành công trên đúng polling device cho mỗi prefill. Exit 0 nhưng thiếu bằng chứng vẫn bị reject. Native single-token decode được phép ở greedy. Nếu lỗi giữa chừng, giữ PL và log. State khóa lượt H1 tiếp theo trong boot đó. Sau 512, thử 1024 rồi 2048. Dùng cùng threads trên H0/H1.

Với benchmark sơ bộ, chạy cả hai mode task prefill với cùng context và --repeats 3. Dùng đường dẫn thư mục thực đã in trên terminal:

```bash
sudo python3 -B 05_Scripts/run_diagnostic.py compare 07_Results/H0-THU_MUC_THUC/summary.json 07_Results/H1-THU_MUC_THUC/summary.json 07_Results/diagnostic_prefill_comparison.csv
```

CSV chứa median latency, throughput và speedup. Đây là DIAGNOSTIC_ONLY_WITH_TRACE vì strace và Q capture thêm overhead. NLL/greedy chỉ kiểm chức năng trên input chẩn đoán.

## 6. Kết thúc hoặc phục hồi

Dừng inference, đóng toàn bộ fd polling và lưu log. Chạy `bash 05_Scripts/09_unload.sh` để nhận trạng thái. Exit 2 là dự kiến: script giữ nguyên module, overlay và PL. Driver có thể quarantine sau khi node/module đã biến mất; dmesg im lặng hoặc rmmod exit 0 chưa đủ bằng chứng DMA halt.

Khi cần kết thúc phiên hoặc có lỗi, giữ PL và dùng controlled reboot theo BSP với console sẵn sàng. Chỉ chạy `sudo systemctl reboot` sau khi người phụ trách board xác nhận có thể reboot an toàn. Khi Linux không phản hồi, dùng đường phục hồi của BSP. Không force unload hoặc reprogram PL trong lúc DMA chưa được xác nhận dừng.

## 7. E4 chính thức

Xem plan bằng `python3 -B 05_Scripts/e4_workflow.py plan`. Chờ sealed payload, instrumentation, timing sign-off và các gate board. Không chuyển input hoặc kết quả DIAGNOSTIC_ONLY sang cohort E4.
