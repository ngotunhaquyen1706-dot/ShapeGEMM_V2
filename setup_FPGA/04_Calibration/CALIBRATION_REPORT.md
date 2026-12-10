# Kiểm tra calibration Lambda/Delta ShapeGEMM V2.1

**Trạng thái: chưa đủ bằng chứng để phát hành bảng chính thức.** Đã chạy pipeline llama.cpp V2.1 với đúng Qwen2.5-0.5B-Instruct Q4_K_M GGUF, SHA-256 `74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db`. Hash khớp E4 manifest. Lần chạy sử dụng fixture mandatory-only có sẵn để kiểm tra pipeline.

## Nguồn và khả năng tái sử dụng

- `ONLINE-PRUNING` chứa ba notebook Llama7B hiện hành và các notebook norm/threshold đời trước trong lịch sử Git. Các notebook này dùng kiến trúc/model khác với Qwen V2.1.
- Hai bản notebook Qwen `Qwen25_0p5B_Q4KM_LongBench_ThresholdT_RTL_Golden_v4.ipynb` trong `NORM_PROXY/GOLDEN_MODEL` và `ONLINE-PRUNING/NORM_PROXY_Qwen2.5-0.5B/GOLDEN_MODEL` có cùng SHA-256 `a420993f86cf44927e84a40d89aaa11b777b9824cfa7337420996d44708f7047`. Các thư mục `output/results`, `predictions`, `threshold_traces`, `vivado_testdata` và `verification` lưu benchmark LongBench, ngưỡng top-k, mask, norm và vector RTL. Bốn mức mục tiêu của nghiên cứu này là 50%, 70%, 80%, 90%. Ví dụ, macro LongBench của dense là 6,41 và của mức 50% là 4,71.
- `GEMM_final_DSP/ShapeGEMM_V2_Bao_cao_nghien_cuu.docx` (phần 3, 5, 11) và `ShapeGEMM_V2_02_Tong_the_ky_thuat.docx` mô tả nghiên cứu gần V2.1 hơn. Báo cáo ghi 15 tài liệu fit, 9 tài liệu chọn phương pháp, 12 tài liệu kiểm tra và 336 cặp layer/head. Ở 2.048 token, ba điểm vận hành floating-point đã khóa ghi pruning/mass loss/L2 lần lượt 34,47%/0,50%/0,98%, 48,27%/1,97%/2,90% và 61,73%/4,72%/6,25%. Mức 2,00% được dẫn là tiêu chí development của một ứng viên Balanced. Chưa có căn cứ áp mức này cho ba profile, cho tay chạy KV260 hay cho các metric khác.
- Tìm theo tên file, nội dung, lịch sử `ONLINE-PRUNING`, tài liệu Office và các gói KV260 liên quan chưa tìm được `OFFICIAL_EVALUATION_PROTOCOL_V2.md`, `SHAPEGEMM_V2_MASTER_HANDOFF(1).md`, `LAYER_HEAD_ADAPTIVE_THRESHOLD_REPORT.md`, archive development gốc, mã fitter, danh sách ID đã khóa hay bảng Λ/Δ và D đầy đủ. `E4_FPGA_EVALUATION/SETUP/{diagnostic_fixtures,quality_fixtures}.json` đánh dấu các fixture chính thức đang chờ dữ liệu đã niêm phong. Các bản `coefficients.mem` trong ROM cũ và testbench là cùng dòng fixture; handoff KV260 cũng ghi thiếu calibration, balancing và profile được duyệt.

## Đối chiếu phương pháp

| Thành phần | NORM_PROXY Qwen v4 | ShapeGEMM V2.1 |
| --- | --- | --- |
| Đầu vào và Center K | Q và K lặp theo GQA sau RoPE, lượng tử per-head. Proxy tính từ năng lượng các lane đã lượng tử. | P5 center K trên toàn prefix của KV head. Đường QK cân bằng Q×D, K÷D theo kênh rồi center K. |
| Representative pooling | Tổng bình phương các lane INT8 của block 32 token. | Trung bình có dấu từng kênh của token hợp lệ trong block 32 token, một vector 64 kênh cho mỗi block. |
| INT8 và điểm | S8 động per-head, proxy là tích hai norm bình phương, mã U64. | Đại diện S8 RNE với scale riêng U20/Q16. Dot S21, nhân hai scale, dịch 23 bit RNE và bão hòa về S24/Q12. QK thật dùng scale Q per-head, K per-block, tích lũy S32. F3 và A8/V8 chạy riêng ở đường AV. |
| Mandatory keep | Bảo vệ diagonal. | D4 giữ block đầu, liền trước và diagonal. Ba hàng đầu giữ mọi block nhân quả. |
| Ngưỡng | Chọn top-k optional theo budget, xuất ngưỡng U64, KEEP mọi điểm bằng ngưỡng. | Với S là tổng và M là max của ba điểm bảo vệ, KEEP nếu `49152*score >= 16384*S + Lambda*(3*M-S) - 49152*Delta`. Λ và Δ riêng cho profile/layer/head. |

Mã đối chiếu gồm `llama.cpp-master/src/shapegemm/shapegemm.cpp`, `integration.cpp`, `wire.cpp`, Golden Model trong `GEMM_final_DSP/ShapeGEMM_V2/model` và `E4_FPGA_EVALUATION/HARDWARE_SOFTWARE_CONTRACT.md`.

## Kết quả đã chạy

- **Software.** Chạy native dense và V2.1 CPU sparse với 512 ID token chẩn đoán và fixture mandatory-only. Relative L2 Attention trước projection so với native, lấy trung bình trên 336 head/tầng, là 56,03%, cao nhất 99,08%. Hai head được replay mask trên Q/K của chính đường CPU sparse đều bỏ 91/136 block nhân quả (66,91%). Attention mass loss trên cùng Q/K, bình quân theo query token, là 2,16% ở L0/H0 và 40,07% ở L23/H13. Mọi block nhân quả tại hai head này khớp giữa fixed-point C++ và Golden Model.
- **Đối chiếu số học và encoder.** 10.015 vector fixed-point và 190 hàng KEEP directed/random khớp Golden Model. Cùng bảng fixture có sẵn, encoder từ loader llama.cpp xuất 8.064 byte trùng Golden Model. Đây là kiểm tra dựa trên fixture chẩn đoán.
- **Mock.** Test V2.1 wire mock 512 token khớp logits, KV state và native decode với CPU sparse. Đường kiểm tra riêng ghi cùng hai ID greedy `1011,1012` cho native, CPU sparse và wire mock. Tổng NLL trên hai ID đích chẩn đoán là 28,57665 cho native và 24,56645 cho CPU sparse/wire mock. Hai ID đích này không đủ để đánh giá perplexity hoặc chất lượng đầu ra trên cohort độc lập.
- **Hardware.** Chưa chạy KV260. Chưa có đo mask/AV, trạng thái coefficient RAM, DMA hoặc kết quả chất lượng từ board.

Số liệu chi tiết có trong `diagnostic_results.json`. Agreement ở đây là parity KEEP/DROP giữa predictor C++ và Golden Model trên cùng representatives. Các thống kê 512 token dùng fixture chẩn đoán, với native Attention của llama.cpp làm đối chứng.

## Calibration và xuất bảng

Notebook `ShapeGEMM_V21_Calibration.ipynb` và gói `colab_source.zip` chuẩn bị đường chạy CPU trên Colab. Notebook kiểm hash GGUF, build source V2.1, thu Q/K/V sau RoPE, thực thi fitter đã phê duyệt trên fit/select, chạy lại native và từng profile trên test/quality, ghi pruning, mass loss, KEEP/DROP agreement, Attention relative L2, NLL/perplexity và kết quả scorer nghiên cứu. Phần hướng dẫn trong notebook định nghĩa hợp đồng `research_inputs.zip`. Cần khôi phục mã fit Lambda/Delta và D, cohort/token/reference, scorer và quy tắc chấp nhận từ nghiên cứu. Chưa chạy notebook trên Colab. Cú pháp các cell Python và harness Windows đã được kiểm tra.

`export_coefficients.py` và `verify_coefficients.py` đã có sẵn. Khi có đánh giá được duyệt gắn với hash của candidate CSV, protocol, report và GGUF, exporter tạo package mới. Word 39 bit lưu ở `profile*336 + layer*14 + head`, Lambda U15/Q14 tại [38:24], Delta S24/Q12 tại [23:0]. BIN gồm 1.008 word LE64 liên tiếp, 8.064 byte, bit [63:39] bằng 0. Khi gửi qua AXI, TKEEP=0xFF và TLAST chỉ ở beat cuối. File bổ sung `llama_calibration.txt` giữ 64 giá trị D dương FP32 mỗi record để loader V2.1 tự sinh frame. Verifier so sánh CSV, MEM, BIN, text loader và SHA-256, có tùy chọn đối chiếu Golden Model và encoder llama.cpp qua harness.

Tại thời điểm báo cáo, chưa xuất `coefficients.csv`, `coefficients.bin`, `coefficients.mem`, `calibration_metadata.json` hay `SHA256SUMS.txt` của bảng chính thức. RTL, bitstream, driver và source llama.cpp không có chỉnh sửa trong công việc này.

## Đầu mối khôi phục gói nghiên cứu gốc

Đặc tả `ShapeGEMM_V2_E4_setup_đo_số_liệu_trên_fpga_cho_agent_đọc.md`, mục 2.1, trỏ đến workspace nguồn `SPRARE_GEMM`. Trong đó `OFF=Official_experiment_for_paper/attention_precision/SETUP/official`. Đặc tả pin Aggressive tại `OFF/config/downstream_profiles/E4-aggressive.json`, SHA-256 `4e59a7673cfe1785796f748dd617a8675e8fa60496ea1895b2ecd0d778c0de43`, với 336 assignment và 20 cặp hệ số phân biệt. Vector cân bằng Q01-model tại `OFF/config/balancing.json`, SHA-256 `8cfa17ce56b8be48bf443a7266b52bc03272eb6971fb9175113ab1789358afb7`. Cũng có đường dẫn tới `OFF/config/fixtures.json`, `OFF/inputs/inputs.jsonl`, `OFF/datasets.py` và seal E3. Tìm theo các tên canonical trong D:/GEMM chưa thấy các tệp này. Ưu tiên khôi phục và kiểm hash trước khi quyết định tái fit.

Đặc tả E4 đã quy định mask parity full causal 100% với cùng input/mã hệ số, perplexity prefix-last với một target đã seal, và greedy dùng EOS ID đã khóa. Đây là tiêu chí đối chiếu triển khai và giao thức tính điểm. Các tệp hiện có chưa đủ để duyệt chất lượng cho cả ba profile. Notebook giữ riêng Relative L2 theo token so với dense FP32 trên cùng tensor Q/K/V của sparse và Relative L2 theo head so với output của graph native độc lập.

## Khôi phục từ repository SPRARE_GEMM

Bản clone mới cung cấp đủ ba profile đã freeze, được pin trong `SETUP/official/contract.py`. Các hash của E2-conservative, E3-regularized-balanced, E4-aggressive, balancing và protocol V2 đã khớp từng byte. E1-model-balanced là biến thể development khác với Balanced P2. Mapping llama.cpp và RAM gồm Conservative/P1 slot 0, Balanced/P2 slot 1, Aggressive/P3 slot 2. Cả ba profile có đủ 336 assignment với cùng policy ở 512/1.024/2.048 và không có bypass. Các profile có lần lượt 19/14/20 cặp hệ số phân biệt. D là vector chung `Q01-model.factors["0"]` gồm 64 chiều, được lặp theo contract loader.

Đã xuất `coefficients.csv`, `coefficients.bin`, `coefficients.mem`, `calibration_metadata.json`, `calibration.txt` và `llama_calibration.txt` từ các giá trị freeze. `restore_frozen.py` kiểm các nguồn pin và chuyển FP32 sang U15/Q14, S24/Q12 theo `official/replay.py`. Text có header và 1.008 record theo thứ tự profile, layer, query head. Mỗi record chứa hai mã integer và 64 số FP32. BIN SHA-256 `fe2f71b55d180fc0f3bcfd63c2784908a942aa6d252147182d359f3527717a62`. Cả 8.064 byte khớp encoder llama.cpp và Python Golden Model. File text alias giống từng byte.

Đã chạy GGUF trên native và CPU sparse với cả ba profile freeze. Aggressive CPU và wire mock cho cùng NLL prefix-last 19,2348417074 và cùng hai greedy IDs trên ca smoke 512 token. Native cho NLL 19,1425665818. Đây là ca chẩn đoán, không dùng để kết luận chất lượng. Log trích trong `frozen_software_smoke.json`.

Gói E4_SETUP đã xác minh hash profile, balancing, tokenizer, seal E1–E3 và GGUF. Bản clone có index cohort và checksum, chưa có ba payload token/target/gold trong `local-only` hay `fixtures.json` gốc. Independent validation và KV260 vẫn chờ dữ liệu/evidence dù chuyển đổi coefficient đã hoàn thành. Phần trước của báo cáo ghi trạng thái tại lần kiểm tra đầu tiên, trước khi có repository nguồn.

Toàn bộ 1.008 entry freeze đã qua replay predictor C++ đối chiếu Golden Model trên Q/K thu từ GGUF với prefix chẩn đoán 512 token. Khớp 16.128 hàng KEEP và 137.088 quyết định causal. Kết quả này kiểm xác định mã và quyết định trên input giống nhau.
