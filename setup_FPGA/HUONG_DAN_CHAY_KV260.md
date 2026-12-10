# Hướng dẫn chạy KV260

## Chuẩn bị và kiểm tra trên WSL

Đặt bản GGUF đúng revision 9217f5db79a29953eb74d5343926648285ec7e67 trong 03_Model hoặc đặt biến SHAPEGEMM_MODEL. SHA-256 phải là 74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db. GGUF để ngoài Git.

```bash
cd ~/ShapeGEMM_V2_upload/setup_FPGA
sha256sum -c SHA256SUMS.txt
python3 -B 04_Calibration/restore_frozen.py 04_Calibration
python3 -B 05_Scripts/e4_workflow.py plan > /tmp/e4_plan.csv
```

Cung cấp ba payload nội bộ nguyên byte tại 06_Evaluation/research_e4/local-only. Nếu có fixtures.json gốc thuộc seal, xuất bằng lệnh sau. Nếu bên nghiên cứu đã giao ba payload thì kiểm trực tiếp. Giữ payload và raw outputs ngoài Git.

```bash
python3 -B 06_Evaluation/research_e4/fixture_tools.py --source /path/to/sealed/fixtures.json
python3 -B 05_Scripts/e4_workflow.py preflight --model /path/to/model.gguf
```

## Khởi động và bring-up trên KV260

Chuyển setup_FPGA lên KV260 qua kênh nội bộ. Đăng nhập board, chạy lệnh từ thư mục setup_FPGA. Image phải tương thích module aarch64 và kernel 5.15.0-1027-xilinx-zynqmp. BSP phải cung cấp FPGA manager, configfs DT overlay, symbol fpga_full và DMA mapping như MODULE_DEPLOY.md. Hai MMIO windows cần rảnh trước khi load. Chuẩn bị python3, tar, libc/loader phù hợp, libstdc++6, libgomp1, kmod, device-tree-compiler và công cụ BSP. Python 3.10 chạy verifier qua wrapper verify_research_e4.py.

```bash
bash 05_Scripts/01_check_system.sh
bash 05_Scripts/02_setup_environment.sh
bash 05_Scripts/03_load_fpga.sh
bash 05_Scripts/04_load_driver.sh
bash 05_Scripts/05_smoke_test.sh
bash 05_Scripts/06_run_h0.sh /path/to/smoke_512.tokens
bash 05_Scripts/07_run_h1.sh /path/to/smoke_512.tokens
```

Lặp hai lệnh smoke inference ở 1.024 và 2.048 token. IDs smoke là ca ngoài cohort, một số nguyên mỗi dòng. Lưu stdout/stderr và kiểm đầy đủ phạm vi offload trước khi ghi trạng thái. Bước VERSION và COEFF_COMMIT chỉ xác minh đường nạp bảng. Runner H1 sẽ tự đọc text, mã hóa và nạp lại theo session. Gate 1 yêu cầu thêm đối chiếu integer và directed cases theo đặc tả.

## Thực nghiệm và kết quả

Sau khi đạt gate 0–2, dùng đúng index đã khóa. Plan tạo 36 diagnostics H1, 24 warm-up riêng, 120 timing và 186 quality. Với timing, mỗi fixture có 5 repeat/mode và thứ tự mode đảo ở repeat chẵn. Giữ hai context/model đã load trong benchmark, reset cache mỗi lượt. Runner hiện tại chưa hỗ trợ điều phối này, chưa xuất attention breakdown hoặc timestamp đồng bộ prefill. Script 08 chặn chạy timing chính thức cho tới khi bổ sung instrumentation. Diagnostics cũng chờ trace hardware cho đủ 12.096 head records, có P5, threshold, KEEP, QK và AV theo cùng activation H1.

Khi có build và manifest đã seal, lệnh quality ghi checkpoint riêng mỗi fixture/mode. Chạy lại với cùng đường dẫn và hash để tiếp tục. Dùng user có quyền mở polling node, hoặc sudo với đường dẫn tuyệt đối. Không thay manifest hay trộn checkpoint giữa hai build.

```bash
python3 -B 05_Scripts/e4_workflow.py quality --runner runtime/kv260_software_v2_1_fixed/bin/shapegemm-e4   --model /path/to/model.gguf --manifest /path/to/e4_run_manifest.json   --evaluators /path/to/evaluators --output 07_Results/run-id
python3 -B 05_Scripts/score_e4_quality.py --research /path/to/SPRARE_GEMM   --evaluators /path/to/evaluators --payload 06_Evaluation/research_e4/local-only   --raw 07_Results/run-id --output 07_Results/run-id/scored
python3 -B 05_Scripts/e4_workflow.py report --output 07_Results/run-id
```

Scorer chạy offline với evaluator checkouts tại longbench và ruler được pin trong research_e4/provenance và dependency versions theo research_e4/requirements-host.txt. Ghi provenance, cấu hình và log theo E4_PROTOCOL.md. Đồng bộ power samples với mốc prefill start/end của chính 120 lượt, cùng rail/scope trên H0/H1, tính gross joule trong interval và chia số token thật. Khi chưa có timestamp hoặc telemetry đủ tin cậy, ghi NA và lý do theo §9.

Khi hoàn tất hoặc dừng, đóng runner và mọi descriptor polling, sau đó chạy `bash 05_Scripts/09_unload.sh`. Nếu rmmod báo busy/quarantine, giữ PL/overlay và xử lý theo MODULE_DEPLOY.md.

## Chuẩn bị commit và push riêng setup_FPGA

Từ ~/ShapeGEMM_V2_upload, kiểm tra nhánh remote và staged changes. Giữ file checksum, source, calibration, firmware đã xác minh và tài liệu. Không đưa model, local-only payload, runtime hoặc raw results lên Git.

```bash
git status --short
git diff --cached --name-only
git add -- setup_FPGA
git diff --cached --name-only -- setup_FPGA
git commit -m "Update ShapeGEMM KV260 E4 handoff" -- setup_FPGA
git push origin HEAD
```

Lệnh push gửi các commit của nhánh. Nếu nhánh có commit khác chưa push, dùng nhánh sạch dựa trên nhánh remote trước khi tạo commit setup_FPGA.

`05_Scripts/prefill_energy.py` tích phân offline khi có hai CSV đồng bộ clock. CSV samples cần `timestamp_ns,power_W,scope,clock_id`. CSV intervals giữ run/fixture/mode/repeat cùng `prefill_start_ns,prefill_end_ns,actual_n,scope,clock_id`. Dùng `--max-gap-ns` đã khóa theo thiết bị; thiếu mẫu kẹp đủ interval thì ra NA. Runner hiện tại chưa phát hai mốc thời gian cùng clock meter.
