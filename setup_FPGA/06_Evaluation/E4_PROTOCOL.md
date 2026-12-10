**ShapeGEMM V2 — Bàn giao triển khai và thực nghiệm FPGA (E4)**  
**Ngày:** 10/12/2026  
   
 **Người thực hiện:** Thành viên phụ trách FPGA và tích hợp llama.cpp.  
   
 **Mục đích:** Tài liệu giao việc để chuẩn bị code đo, chạy thực nghiệm và bàn giao dữ liệu dùng trực tiếp cho Full Paper. Đây là protocol E4 đề xuất dựa trên các quyết định đã thống nhất; không phải báo cáo kết quả.  
**1. Phạm vi công việc bắt buộc**  
Chỉ chạy **hai cấu hình triển khai trên Kria KV260**:  
| | | |  
|-|-|-|  
| **ID** | **Tên cấu hình** | **Định nghĩa** |   
| H0 | CPU-only Dense | llama.cpp nguyên bản trên CPU của KV260; Attention dense causal; không gọi accelerator, không dùng predictor/pruning/C11/F3 của V2. |   
| H1 | CPU + FPGA Aggressive | llama.cpp tích hợp ShapeGEMM V2; predictor và block selection trên FPGA; chỉ offload QK và AV thuộc Attention prefill; dùng profile Aggressive đã freeze, C11/F3. |   
   
**Tuyệt đối không** tạo thêm Dense FPGA, Balanced FPGA, Conservative FPGA, hoặc cấu hình offload toàn bộ MatMul. Không sử dụng đường offload GEMM chung của ShapeGEMM V1. Không dùng kết quả V1 để điền kết quả V2.  
| | | |  
|-|-|-|  
| **Công việc** | **H0** | **H1** |   
| Embedding, normalization, RoPE, Q/K/V projection | CPU | CPU |   
| Centering, pooling, balancing, quantization đầu vào Attention | Đường nguyên bản CPU | CPU theo V2 |   
| Predictor P5, D4, Max–Mean, KEEP mask | Không có | FPGA |   
| QK trong Attention prefill | CPU | FPGA, chỉ tile được giữ |   
| Softmax | CPU nguyên bản | CPU, F3 trên các key giữ lại và hợp lệ |   
| AV trong Attention prefill | CPU | FPGA, reuse đúng KEEP mask QK |   
| Dequantize Attention output | Đường nguyên bản CPU | CPU |   
| Output projection, FFN/MLP và mọi MatMul khác | CPU | CPU |   
| Decode (sinh từng token) | CPU dense | CPU dense nguyên bản, cache riêng của H1 |   
   
Không tắt các phép tính còn lại của model để tạo speedup. Không chạy H0 trên laptop/GPU rồi so với KV260. H0 có thể sử dụng đúng các tối ưu CPU sẵn có của llama.cpp; không cố tình làm chậm baseline để tách timing. Cùng bản code cơ sở, build flags, CPU threads và điều kiện chạy; nếu phải khác flag để hook attention, ghi rõ khác biệt.  
**Phạm vi đánh giá gồm 5 nhóm:** (1) tài nguyên/timing implementation; (2) sparsity; (3) thời gian xử lý Attention; (4) numerical accuracy; (5) Full LLM quality, performance và energy. Không mở rộng thành một bộ ablation phần cứng mới.  
**2. Cấu hình cố định và tài liệu nguồn**  
| | |  
|-|-|  
| **Hạng mục** | **Yêu cầu** |   
| Board | AMD/Xilinx Kria KV260; ghi board/OS/kernel thực tế |   
| Model | Qwen2.5-0.5B-Instruct Q4_K_M GGUF, giống E1–E3 |   
| Model revision | 9217f5db79a29953eb74d5343926648285ec7e67 |   
| Model SHA256 | 74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db |   
| Framework | llama.cpp, ghi commit gốc và commit tích hợp FPGA, compiler/build flags |   
| Context đầu vào | **512, 1024, 2048 token thật**; cả ba bắt buộc |   
| Model geometry | 24 layers, 14 query heads/layer, 2 KV heads/layer, head dimension 64; KV group = floor(query_head/7) |   
| Block | 32 query token × 32 key token; causal; không đếm future block hay padding vào sparsity |   
| Profile H1 | Aggressive: official GPU pipeline P3, export lịch sử E4-aggressive.json. Không nhầm tên file profile E4 với experiment FPGA E4. |   
| Quantization | R1/P5 predictor; D4 + Max–Mean; C11 (Q01-model, V per-channel); F3; signed INT8 × INT8 → INT32, shift=0 |   
| Generation | Greedy argmax, exact EOS ID set theo §8.2; input/output caps như E3; cache độc lập từng case |   
| Seed | 42 (chọn cohort và bootstrap); không sampling khi generation |   
| CPU threads / clocks / FPGA clock | Chọn đúng cấu hình khả dụng trên board trước khi chạy, ghi vào manifest và giữ cố định. Không giả định clock dự kiến là clock thực tế. |   
   
**2.1. Gói bàn giao và trách nhiệm**  
Đây là đặc tả giao việc để **chuẩn bị code, tích hợp, setup và thực hiện E4**. Có thể bàn giao trước khi có implementation. Source FPGA và llama.cpp tích hợp có thể nằm ngoài workspace. Chỉ ghi commit, lệnh và trạng thái build đã xác nhận.  
**Bên nghiên cứu cung cấp** các artifact dưới đây. Đường dẫn tính từ root SPRARE_GEMM. Trong bảng, AP là Official_experiment_for_paper/attention_precision và OFF là AP/SETUP/official.  
| | |  
|-|-|  
| **Artifact** | **Đường dẫn canonical và cách dùng** |   
| Đặc tả | Nghiên cứu thuật toán/OFFICIAL_EVALUATION_PROTOCOL_V2.md (SHA256 c4d86b15c0158d8ed6e6709f94d93de314ca04dd4647ad3ad63bd2fb5b96abe8), research_note_handoff/FROZEN_ALGORITHM_SPEC.json, research_note_handoff/HARDWARE_MODULE_SPEC.md. Hardware spec mô tả cả thiết kế và mô hình lịch chạy, cần đối chiếu với implementation thật. |   
| Profile | OFF/config/downstream_profiles/E4-aggressive.json (SHA256 4e59a7673cfe1785796f748dd617a8675e8fa60496ea1895b2ecd0d778c0de43). profile.assignments có 336 entries, 20 bộ hệ số phân biệt, không bypass head nào. Địa chỉ chuẩn layer*14+query_head, kiểm kv_group=query_head//7 và đối chiếu cả ba context với contexts["2048"] như contract.py. |   
| Balancing | OFF/config/balancing.json (SHA256 8cfa17ce56b8be48bf443a7266b52bc03272eb6971fb9175113ab1789358afb7), đúng vector 64 chiều Q01-model.factors["0"]. |   
| Model và tokenizer | OFF/assets/model/qwen2.5-0.5b-instruct-q4_k_m.gguf (revision và SHA256 ở §2), OFF/assets/tokenizer/ gồm tokenizer config, special-token map, tokenizer JSON, vocab, merges và chat template để tái lập snapshot. Đưa exact token IDs vào runner, không áp dụng lại template. |   
| Input và lineage | OFF/config/fixtures.json (khóa replay cho E1/E2, e3 cho E3), OFF/inputs/inputs.jsonl, OFF/config/dataset_manifest.json, OFF/config/exclusion_manifest.json, OFF/config/{run_manifest.json,run_manifest_e3.json} cùng hai file .sha256, và AP/RESULT/OUTPUT/official/analysis-v2/provenance/relocation.json. Giữ byte seal gốc và hash. Đọc file qua path canonical, ghi mapping sang path lịch sử, không rewrite seal. |   
| Software golden | OFF/{contract,replay,runner,metrics,datasets,ruler}.py trong source tree AP/SETUP cùng các dependency local trong SETUP/src và SETUP/development. Các entry chính gồm downstream/{fixed_replay,replay}.py, next_phase/{reference_stream,quant}.py, final_numerical/{live,fusion}.py, int8_replay/kernels.py và src/integer_attention.py. runner.py là reference thực thi GPU, không phải runner board. Dùng code cùng seal/source inventory để tạo expected values, giữ dtype/mã số tại boundary. |   
| Evaluator | OFF/assets/longbench/ tại commit 2e00731f8d0bff23dc4325161044d0ed8af94c1e, OFF/assets/ruler/ tại commit c3f5e3b4f87f97e048793bb510a3a6b19a46bf3a, cùng wrapper OFF/datasets.py và dependency scorer đã pin. Giữ provenance commit/file hash và môi trường scorer, có thể chấm offline trên host. Xem AP/RESULT/OUTPUT/official/evidence/host-runtime-and-evaluators.json và execution seal E3. |   
| Mốc đối chiếu | AP/RESULT/REPORT_E1_E2_E3_for_paper/ (ba báo cáo official), AP/RESULT/OUTPUT/official/analysis-v2/{e1b_native_summary,e2_ablation_summary}.csv, AP/RESULT/OUTPUT/official/analysis-e3/e3_cases.csv và e3_headline_{512,1024,2048}.csv cùng thư mục. Coverage tại AP/RESULT/RAW_OUTPUT/official/run-v2/coverage_e1-e2.json và run-v2-e3/coverage_e3.json trong cùng thư mục official. Không cần sao chép toàn bộ activation hoặc raw shards GPU. |   
   
**Thành viên FPGA cung cấp hoặc hoàn thiện** commit llama.cpp gốc và commit/diff tích hợp H1, RTL, driver/ABI, overlay/bitstream, ROM mapping/hash, lệnh build/load và lệnh chạy từng bước §11 trên KV260. Với từng artifact, bàn giao provenance và trạng thái kiểm chứng. Ghi rõ kích thước, dtype, byte order, tensor layout/stride, địa chỉ layer/head, descriptor tile, cách reset job, đồng bộ DMA và xử lý lỗi. Tại boundary, host gửi representative INT8 + U20 và operand INT8, nhận score/KEEP evidence khi bật diagnostics, nhận QK INT32 để chạy F3, gửi A8 với KEEP tương ứng rồi nhận AV INT32. Không dùng đường MatMul V1. Gate 0–2 là điều kiện  **chạy official**, không phải điều kiện để giao tài liệu.  
**2.2. Arithmetic contract và boundary kiểm chứng**  
Đây là hợp đồng để kiểm tính đúng, không phải yêu cầu viết lại RTL nếu đã đúng. So với official source khi có điểm không rõ.  
1. Q và K lấy sau RoPE, V chưa xoay. Prefill một lượt với q_len=k_len=N>1. Q/K/V dùng đúng KV group. Decode không gọi accelerator, cache lưu K/V nguyên bản theo logic model (không dùng cache của H0 cho H1).  
2. Predictor: cast Q/K sang FP32 trước centering và pooling. Mean pooling từng block 32 token, Q gốc, K trừ mean theo channel trên toàn prefix trước pooling. **Không dùng D balancing trong predictor.** Mỗi đại diện lượng tử signed INT8 [-127,127], scale s=max(maxabs,1e-12)/127; round ties-to-even. U20 scale code S=clip(RNE(s*65536),1,1048575). Dot integer, reconstruct score S24 (12 fractional bits) bằng signed RNE(dot*S_Q*S_K/2^23), saturate S24. Software golden dùng INT32 dot/INT64 product. Với đúng 64 tích và mã [-127,127], mọi partial sum có |dot|≤1.032.256. S21 chứa đủ partial sums; hai tích có scale U20 lần lượt chứa đủ trong S41 và S61, với U20 được zero-extend đúng khi đưa vào phép nhân signed. Đây là bound số học, lựa chọn width RTL chỉ được chấp nhận khi giữ exact trước shift/RNE. RNE signed lấy độ lớn, xét phần dư và parity của quotient rồi khôi phục dấu; saturate trong [-8388608,8388607].  
3. D4: giữ distinct causal {0,i-1,i}; i<3 giữ tất cả causal. Optional j=1..i-2. Với ba score bắt buộc, S=sum, M=max; L=U15/Q14 lambda code, D_delta=S24/Q12 delta code. Cast hệ số export sang FP32 trước khi nhân 2^14 hoặc 2^12 và RNE. Tính S, 3*M−S, Tnum và vế so sánh bằng signed widened arithmetic theo chuẩn S64 của golden, hoặc chứng minh width khác cho kết quả exact. Tnum=16384*S+L*(3*M-S)-49152*D_delta. KEEP nếu 49152*score_code >= Tnum. Equality giữ. Không runtime top-K, sorting hoặc ép target sparsity. Oracle ở §5 chỉ để đánh giá offline.  
4. C11: cast Q/K/V và vector D sang FP32. Q'=Q*D; K'=K/D rồi trừ mean theo token toàn prefix. Q scale per-query-head trên toàn t* *oken/channel; K scale per-32-token block của KV head; maxabs/127, nếu maxabs=0 dùng scale 1. V scale per-output-channel qua toàn token (floor 1e-8). RNE, clip [-127,127]. QK INT32 shift=0, tích lũy 64 phần tử; bound |acc|≤64×127². CPU logits = float32(dot)* *sQ* *sK*0.125 theo thứ tự official.  
5. F3 trên CPU: từng **query token**, lấy max logits trên toàn bộ retained causal keys (không Softmax riêng theo tile). A8=RNE(127*exp(logit-rowmax)), [0,127]. Key invalid/pruned mã 0; sA=1/sum(A8_INT32), fallback 1e-8 khi hàng unusable/tổng bằng 0 theo reference. AV reuse đúng KEEP; tích lũy INT32 qua toàn retained K, không shift/requant/clear giữa các K chunks. Bound |acc|≤N×127² đến N=2048; kết quả boundary giữ INT32. Output = float32(AV_INT32)*sA*sV, cast về dtype đầu vào theo official.  
6. Chỉ các token pairs causal hợp lệ trong diagonal tile tham gia F3. Mã A8 của phần trên đường chéo bằng 0 nên không góp AV. Nếu array tính full diagonal tile, chỉ so QK INT32 trên phần hợp lệ; giữ nguyên semantics GQA. Nếu hardware schedule AV hai channel passes, mỗi output channel chỉ cộng đúng một lần qua retained keys. Không chạy predictor hoặc QK/AV cho future tile.  
Kiểm boundary theo đúng trình tự. So CPU preprocessing theo replay.scores và replay.numerical: representative codes, packed scales, Q8/K8/V8 và FP32 scales. Kiểm FPGA exact trên cùng mã đầu vào: P5 score, threshold numerator, KEEP, retained QK INT32. Kiểm CPU dequant logits, F3 A8 và sA theo final_numerical/fusion.py; rồi kiểm AV exact trên cùng A8/V8/KEEP. Cuối cùng kiểm dequant AV theo đúng thứ tự (float32(AV)*sA)*sV và cast về dtype Q đầu vào. Ghi dtype capture trước và sau cast. Tắt TF32 nếu offline golden chạy GPU. Với F3, hàng causal hợp lệ phải có max hữu hạn. Hàng rỗng/toàn −Inf dùng A8=0 và sA=1e−8 theo golden; NaN/Inf bất thường ở logits hợp lệ phải fail, không dùng fallback che lỗi. Directed checks dùng cả biên rounding ties, signed extrema, equality KEEP, mandatory, diagonal và AV qua nhiều K chunks. Khóa trước cách đánh giá sai khác FP do backend. Báo riêng parity integer và kết quả đối chiếu FP, không đặt ngưỡng sau khi nhìn kết quả.  
**3. Ma trận chạy — dùng lại dữ liệu GPU, không chạy lại E1/E2/E3**  
Cấu hình dưới đây là **kế hoạch E4 thu gọn** để tiết kiệm thời gian. Đã chốt ba context, hai mode, full layer/head và nhóm metric. Số mẫu thu gọn và quy tắc chọn dưới đây được ấn định trước khi chạy; không chọn theo kết quả. Nếu không thể hoàn thành, báo phần thiếu, không tự đổi cohort.  
**3.1. Attention diagnostics (sparsity + numerical)**  
Dùng đúng 36 fixture đã seal của E1/E2 (12 nguồn, mỗi nguồn có 3 context).  
| | | |  
|-|-|-|  
| **Dataset** | **Mẫu/context** | **Tổng fixtures** |   
| PG-19 | 3 | 9 |   
| Qasper | 3 | 9 |   
| GovReport | 3 | 9 |   
| RULER | 3 | 9 |   
| Tổng | 12 | 36 |   
   
Chạy H1 prefill live, thu đúng Q/K/V tại đầu vào của mỗi Attention trước biến đổi C11 và predictor, mask và kết quả hardware tương ứng. Phân tích offline trên máy host/GPU (không cần CPU board tính dense FP32 để lấy Oracle). Reference cục bộ sử dụng **Q/K/V của chính H1**; không lấy activation H0 hoặc GPU B0 để làm reference cho H1 ở layer sau. E1/E2 cũ là replay từ B0, nên số E4 live không bắt buộc trùng E1/E2. So sánh numerical HW/SW trên cùng dữ liệu đầu vào, không so hai forward khác nhau để kiểm bit-exact.  
Mỗi fixture phải đủ 24×14=336 head records; mỗi context 4.032 records; toàn bộ H1 **12.096 head records**, mọi causal block và mọi query token row. Không chạy lại toàn bộ model bằng H0 chỉ để thu tensor diagnostic; H0 được chạy riêng cho benchmark/quality. Nếu dùng thêm replay cache E1 để smoke parity, ghi nhãn replay/smoke, không trộn vào live diagnostic chính thức.  
| | | | | | |  
|-|-|-|-|-|-|  
| **N** | **Blocks/head B** | **Causal tiles/head** | **Valid causal pairs/head** | **Head records/context** | **Causal tiles toàn context** |   
| 512 | 16 | 136 | 131.328 | 4.032 | 548.352 |   
| 1024 | 32 | 528 | 524.800 | 4.032 | 2.128.896 |   
| 2048 | 64 | 2.080 | 2.098.176 | 4.032 | 8.386.560 |   
| Tổng | — | — | — | 12.096 | 11.063.808 |   
   
Tổng query blocks=451.584; query token-head rows=14.450.688; valid causal pairs=11.105.353.728. Đây là coverage logic, không phải số mẫu độc lập.  
**3.2. Full LLM quality — tập con E3**  
| | | | | |  
|-|-|-|-|-|  
| **Dataset** | **Mẫu/context** | **Tổng fixtures** | **Metric** | **Max new tokens** |   
| PG-19 | 16 | 48 | Prefix-last PPL | 0 |   
| Qasper | 5 | 15 | F1 | 128 |   
| GovReport | 5 | 15 | ROUGE-L | 512 |   
| RULER niah_single_1 | 5 | 15 | Native retrieval score | 32 |   
| Tổng | 31 | 93 | — | — |   
   
Chạy H0 và H1 **186 inference cases** (62/context), mỗi fixture/cấu hình một lần greedy. Không chạy đủ 5 pipeline GPU, không cần lặp generation 5 lần.  
**Quy tắc khóa tập con (không đọc điểm E3 khi chọn):** lấy từ E3 sealed manifest. PG-19 xếp sách theo SHA256 UTF-8 42|pg19|<source_id> tăng dần, lấy 16 sách và dùng cùng target đã seal ở cả 3 cap. RULER xếp family theo SHA256 42|ruler|<cluster_id>, lấy 5 family và dùng cùng family ở cả 3 cap. Qasper/GovReport chọn riêng từng cap, xếp SHA256 42|<dataset_id>|<cap>|<source_id> tăng dần lấy 5. Dùng dataset IDs và source/cluster ID canonical của manifest, tie-break theo ID rồi fixture_id. Lưu danh sách IDs, input SHA256, target/gold, source cluster và quy tắc chọn; khóa trước khi đo. Không regenerate prompt, không re-tokenize rồi thêm BOS/EOS/chat template ngoài input đã seal.  
Export ba danh sách từ đúng sealed artifact ở §2.1. Mỗi record ghi phase, fixture_id, dataset, source_id, cluster_id, context_cap, actual_n, input_ids, input_sha256, và target_id/target_position hoặc gold theo task. Check len(input_ids)==actual_n==context_cap; so từng ID với sealed record. Hash đúng contract.json_bytes: SHA256 của JSON UTF-8 với sort_keys=True, separators=(",",":"), allow_nan=False. Lưu target/gold nguyên bản và hash của chúng theo cùng serialization, cùng source manifest/hash, model/tokenizer/evaluator pins, quy tắc chọn và checksum ba danh sách. Khóa trước khi đo. Không đổi thứ tự hoặc bỏ fixture khi resume.  
**3.3. Timing, Full LLM performance và energy — dùng chung một lượt benchmark**  
Từ 36 fixture E1/E2, lấy **1 nguồn mỗi dataset** cho cả ba context: xếp SHA256 42|<dataset_id>|<source_id> tăng dần, chọn đầu tiên (RULER dùng cluster_id). Như vậy 12 fixture (4/context). Chạy H0/H1, warm-up 1 lần không tính,  **5 lần đo prefill cho mỗi fixture/cấu hình**, tổng 120 lượt timed prefill (không gồm warm-up). Dùng cùng lượt để đo attention breakdown, prefill speedup và energy; không cần thêm 36 fixture timing hoặc benchmark khác. Đây là cách thu gọn timing so với phương án trước đó để tránh lặp công việc. Nếu thay đổi do hạn chế board, xin thống nhất trước khi chạy.  
Không generation trong timed prefill; đo đến khi logits cuối của prompt sẵn sàng. Mỗi lượt reset cache/state, model và overlay đã load, không tính thời gian load model/bitstream. Không bật tensor dump, Oracle, golden/reference checks, verbose logging hay scorer. Chỉ dùng instrumentation nhẹ giống nhau qua các lượt; ghi chênh lệch overhead nếu có.  
**4. Điều kiện để READY FOR OFFICIAL E4 EXECUTION**  
**Gate 0 — Environment và hook**  
- Ghi manifest: board, OS, llama.cpp commit, build flags, bitstream/RTL commit, overlay/driver, FPGA clock thực tế, CPU threads/affinity/governor, CPU frequency policy, model/hash, tokenizer, quantization, ROM/hash, RAM/DMA buffer, nhiệt độ và power measurement setup nếu có. Không tự nhận clock 150 MHz từ mô phỏng cũ là tần số đo.  
- Kiểm tra n_ctx đủ prompt + max new tokens khi generation (2048+512 ở case dài nhất), không cắt trượt context. n_batch/n_ubatch hoặc thiết lập tương đương phải cho phép **toàn prefix N vào cùng Attention**. Không chỉ nhìn tham số CLI; log q_len, k_len, position IDs và hook coverage tại layer thật. Dừng nếu 2048 bị chia thành prefill chunks, làm sai pooling/centering/threshold; không âm thầm chạy 512-token chunk rồi ghi 2048.  
- Với H1, log số call Attention offload, layer/head IDs, profile/hash; phải đủ 24 layers × 14 query heads trong prefill. H0 không gọi FPGA. MatMul QKV/FFN/output projection vẫn CPU; decode H1 cũng CPU. Không silent fallback khi DMA lỗi hoặc context dài. Nếu có fallback, case là FAIL, ghi lý do và không tính speedup của case đó như H1 thành công.  
- Giữ H0 original dense, cùng prompt, model weights, CPU threads, n_ctx và output caps. H0 có thể dùng kernel fused/FlashAttention nếu đó là đường CPU nguyên bản; không thay đổi kernel để ép tách metric. Ghi flags thực tế (nếu H1 phải disable fused để hook, khai báo).  
Gate 0 phải xác nhận từ trace của build thật: full-prefix causal prefill với đúng position IDs, mỗi layer 0–23 đúng một lần và đủ head 0–13, không có chunked prefill hoặc silent fallback. Decode một query token mỗi bước, dùng K/V cache nguyên bản của chính case, không gọi FPGA. Với H0, đối chiếu kết quả hook quan sát với đường CPU gốc trong smoke để bảo đảm instrumentation không đổi logits.  
**Gate 1 — Smoke correctness (ngoài cohort chính)**  
Dùng input smoke nhỏ/đã có, chạy tối thiểu đủ ba context, kiểm đủ các lớp và một số directed cases sẵn có (signed âm/dương, equality threshold, diagonal/mandatory, persistent AV). Không cần tạo bộ testbench mới nếu đã có evidence tương đương. Bắt buộc score integer, mask, QK/AV integer khớp golden; không overflow ngoài contract; output FP finite. Kiểm DMA completion, QK/AV count, mask reuse, không bỏ key bắt buộc, không dùng lại state của head/job trước. Nếu sai bit-exact, sửa implementation rồi chạy lại smoke. Không điều chỉnh lambda/delta dựa trên test. Không dùng smoke làm headline.  
**Gate 2 — Seal E4**  
Lưu e4_run_manifest.json, ba danh sách cohort (diagnostic/quality/timing), expected coverage, mã code/bitstream/hash, cách đo timing và energy. Chạy smoke để kiểm file output/schema/resume. Nếu không có phương tiện đo power tin cậy, vẫn chạy các metric khác, ghi Power/Energy = NA và lý do; không ước tính từ DSP/TDP.  
Trước official E4, cả ba gate phải PASS; có build H0/H1 và lệnh chạy tái lập, bitstream báo cáo timing closure ở clock thực dùng, cohort đã khóa, golden/scorer có thể gọi và schema/resume đã kiểm. Nếu chưa có instrument chứng minh physical skipping, có thể thu evidence partial theo §5, nhưng chưa nghiệm thu kết quả sparse execution. Power/Energy có ngoại lệ NA như §9.  
**5. Sparsity — đo khả năng giữ đúng block quan trọng**  
**Mục tiêu:** FPGA thực sự bỏ những tương tác ít quan trọng trong Attention. Đối chứng là true-mass Oracle từ  **Dense FP32 Attention trên cùng Q/K/V**, không phải software predictor. Không so mask Aggressive với mask H0 full-dense để tính false-prune (H0 giữ tất cả nên cách đó vô nghĩa).  
**5.1. Chuẩn tham chiếu và đếm block**  
Với mỗi head, tính offline FP32 Z=QK^T/8, causal mask u<=t, P=softmax(Z) trên toàn bộ valid key của mỗi token. V không cần cho mass nhưng cần numerical output. Dùng Q/K gốc của H1, trước balance/quantize; FP32 dense không phải score P5. Mỗi block (i,j) có true importance W[i,j]=sum(P[t,u]) trên các cặp causal thật thuộc tile đó. Không lấy sum logits, norm QK, P5 score hoặc V magnitude thay attention mass.  
Đọc KEEP mask **thực tế do FPGA sinh**. Xác nhận tile thực sự được schedule/tính bằng count từ scheduler/host descriptor hoặc trace FPGA hiện có. Cần bằng chứng logic/trace rằng tile bị prune không được gửi vào array QK/AV, không chỉ zero sau khi đã tính dense. Bằng chứng phải nối được dispatch với completion hoặc trace/counter tại scheduler/array, theo layer/head và logical tile ID hoặc bằng invariant tương đương có thể kiểm. Descriptor host chỉ đủ khi chứng minh được tập descriptor được thực thi, không có dense compute ẩn hoặc fallback. Nếu thiếu bằng chứng, báo physical tile skipping not verified; vẫn được báo mask sparsity nhưng không gọi đó là số tile đã bỏ thực tế. Không bắt buộc thêm PE counters hay đếm từng MAC.  
- total_causal_blocks = B(B+1)/2, B=N/32. Future tile j>i không tính là prune.  
- kept_blocks = count(KEEP & causal), pruned_blocks = total-kept.  
- block_sparsity_pct = 100*pruned/total.  
- qk_executed_logical_tiles, av_executed_logical_tiles đếm logical (query block, key block) khác nhau thực sự được xử lý. Nếu AV chia hai output-channel passes, không nhân đôi logical tile; ghi raw transaction count riêng nếu dùng để xác nhận. Với dense reference, causal tile count là denominator lý thuyết, không khẳng định CPU kernel thực thi theo tile 32×32.  
- Nếu xác minh đủ physical skip: actual_skipped = total - executed_unique cho QK và AV riêng; hai count logical phải bằng kept. Nếu reuse/recompute gây lặp, ghi rõ; không dùng raw DMA descriptor count thay tile count.  
**5.2. Đúng/sai so với Oracle — cùng số KEEP**  
Với từng query block i, mandatory D4 là {0,i-1,i} distinct causal. U là optional set. Lấy K từ **số optional block H1 thực tế giữ** trong hàng đó. Oracle giữ mandatory và đúng K block trong U có W lớn nhất, tie chọn key index nhỏ trước. Oracle chỉ chạy offline; không dùng để đổi quyết định FPGA hoặc ép sparsity.  
| | |  
|-|-|  
| **Metric** | **Định nghĩa trên optional blocks** |   
| Correct KEEP (TP) | FPGA KEEP và Oracle KEEP |   
| Correct PRUNE (TN) | FPGA PRUNE và Oracle PRUNE |   
| False PRUNE (FN) | FPGA PRUNE nhưng Oracle KEEP |   
| False KEEP (FP) | FPGA KEEP nhưng Oracle PRUNE |   
| Oracle recall (%) | 100*sum(TP)/sum(K), micro qua các query blocks; mẫu số 0 → NA |   
   
Lưu cả bốn count; không cộng mandatory vào các count để thổi phồng độ đúng. TP+TN+FN+FP=optional_count, khi cùng budget và đủ mandatory thì FN=FP. Các khái niệm đúng/sai ở đây là so với Oracle có quyền biết full dense mass, không phải nhãn tuyệt đối của từng block. Không gọi false-prune là lỗi RTL nếu FPGA khớp software P5.  
**5.3. Các block/hàng bị bỏ nhầm nhưng có mass lớn**  
| | |  
|-|-|  
| **Metric** | **Công thức và mẫu số** |   
| Mean attention mass loss (%) | Với mỗi query token t, loss[t]=sum(P[t,u]) của mọi causal key bị prune; lấy 100*sum(loss)/số query token-head rows |   
| Top-block miss count/rate | Với mỗi query block, lấy tile có W lớn nhất trên **toàn causal set**, tie index nhỏ. Đếm số query blocks mà tile này bị prune; chia tổng query blocks. Đây là định nghĩa E1,  **không chia số query token**. |   
| Severe mass loss count/rate (>50%) | Đếm query token-head rows có loss[t]>0.50 (strict >); chia tổng query token-head rows. Đây là trường hợp mất quá nửa attention mass thực tế, không phải 50% block. |   
   
Lưu witness: fixture/layer/head/query block hoặc token index, key block bị bỏ, W hoặc row mass, predictor score, threshold và KEEP nếu có; ít nhất mọi severe row và mọi top-block miss. Lưu query_token_id cho severe row, query_block_id cho top miss, pruned key-block IDs và mass tương ứng hoặc tham chiếu capture có thể truy vết. Với lỗi parity lưu boundary, chỉ số, expected/actual, dtype và input hash. Có thể lưu compressed index records, không cần lưu cả dense attention matrix. Không đặt ngưỡng “block sai có value lớn” mới khi đã có top-block miss và severe loss. Nếu muốn đọc mức độ rủi ro của false-prune, dùng chính W đã lưu, không tính thêm metric chính thức.  
**Output:** bảng theo context (3 dòng H1; H0 full causal không pruning, sparsity/mass loss 0 theo định nghĩa), count và tỷ lệ; thêm breakdown dataset nếu lấy được từ cùng raw records. Không cần chạy thêm Random/Norm/Positional, không sweep budget, không lặp E1-A. H0 Oracle recall không có ý nghĩa so sánh vì không có budget pruning; ghi NA.  
**6. Timing — đo thời gian xử lý thực tế**  
Dùng timed cohort §3.3, cùng input token IDs và điều kiện H0/H1. Dùng monotonic clock trên CPU; nếu đọc cycle counter FPGA thì đổi bằng clock thực đo, xác nhận reset/counter wrap. Đồng bộ đúng completion trước khi đóng timer. Không lấy thời gian launch bất đồng bộ làm thời gian tính xong.  
| | |  
|-|-|  
| **Trường** | **Ranh giới đo** |   
| preprocess_ms | H1: từ Q/K/V post-RoPE có sẵn đến chuẩn bị xong đại diện/scale và operand INT8 (centering, pooling, balancing, quantization). H0: chỉ công việc preparation thực có trong CPU Attention. Không tính QKV projection ở đây. |   
| predictor_score_ms | Thời gian predictor tính score đến score hợp lệ (FPGA). Không bao gồm reference/Oracle offline. |   
| selection_ms | Tính threshold + chọn KEEP/PRUNE + tạo mask, theo instrumentation thực có. H0 = 0 (không thực hiện). |   
| qk_ms | Thời gian xử lý QK thực tế; H1 gồm hoạt động array trên tile giữ lại; H0 là QK CPU nếu đo tách được. |   
| softmax_ms | H0 native Softmax; H1 dequant logits + F3 trên CPU, tạo A8 và sA. |   
| av_ms | Tính AV/tích lũy output; H1 trên FPGA, H0 CPU nếu đo tách được. |   
| dma_sync_ms | Transfer và chờ đồng bộ CPU–FPGA, gồm operands/metadata/QK output/A8/AV output theo thực tế; không đếm cùng thời gian hai lần khi có overlap. |   
| postprocess_ms | Dequantize AV và chuẩn bị Attention output trước output projection. |   
| attention_total_ms | Wall-clock từ Q/K/V sẵn sàng sau RoPE đến output Attention sẵn sàng trước output projection, đo theo interval của 24 layers trong một prefill. Chỉ cộng interval loại trừ nhau; nếu có overlap, lấy hợp interval theo cùng đồng hồ. Lưu scope và interval/timer ID để kiểm lại; không lấy tổng head elapsed làm layer wall time. |   
   
Các stage FPGA có thể chạy chồng lấp CPU/DMA; nếu đo được riêng chỉ báo service time, ghi overlap/scope rõ, không cộng thành total. Nếu predictor score và block selection dùng chung FSM và không có timer riêng, báo prediction_selection_ms gộp, hai cột riêng NA; không yêu cầu thêm counter phức tạp. Nếu CPU dùng fused kernel, báo cpu_fused_attention_ms, QK/Softmax/AV riêng NA, không sửa baseline để ép tách. Nếu hardware chỉ đo được từ issue đến completion gồm DMA, đặt tên qk_offload_inclusive_ms/av_offload_inclusive_ms và ghi rõ DMA đã nằm trong số này; không giả định compute-only.  
**Breakdown:** dùng stacked bar chỉ khi phân bổ các interval loại trừ nhau, có kiểm tra tổng bằng wall time (có thể thêm unattributed_ms); nếu có overlap không tách được, dùng grouped bars/service time riêng + total wall time, không ép tỷ trọng thành 100%. Không lấy tổng elapsed giữa các head có chạy song song làm layer wall time.  
Attention speedup = attention_total_ms(H0)/attention_total_ms(H1) trên cùng fixture/context. Tính median 5 lượt của mỗi mode/fixture, sau đó báo median qua 4 fixture/context (kèm min–max hoặc IQR); lưu đủ raw 5 lượt. Không làm tròn trước khi chia. Speedup <1 là chậm hơn, phải giữ nguyên.  
Không cần GOPS, PE utilization, stall cycle breakdown, FSM cycles. DMA bytes có thể lưu nếu đã có counter/descriptor bytes, nhưng không phải yêu cầu thiết kế thêm instrumentation. Không lấy timing GPU E3, timing mô phỏng hay thời gian diagnostics làm FPGA benchmark.  
**7. Numerical accuracy — tách lỗi triển khai khỏi sai số thuật toán**  
Dùng cohort §3.1. H1 phải thu đủ dữ liệu tại các boundary thật hoặc stream/check theo chunk để kiểm offline. Golden chạy cùng frozen arithmetic, cùng input. Tensors dùng để compare phải align đúng layer/head/token/channel/key và dtype/layout; không so vùng padding/masked -Inf.  
| | | |  
|-|-|-|  
| **Đối tượng** | **Metric bắt buộc** | **Reference và acceptance** |   
| P5 score | RMSE trên real score = code/4096; lưu count mismatch integer | Software P5 trên cùng rep codes/scales, kỳ vọng RMSE=0 và mismatch=0 với các score thực sự tính. Không so score không được tính ở early rows. |   
| KEEP mask | Agreement (%) và mismatch count | Software P5+D4+Max–Mean trên cùng input/coefficient; kỳ vọng 100%, 0 mismatch trên full causal. Đây là kiểm numerical correctness, khác Oracle recall. |   
| QK INT32 | Element mismatch rate (%) | Cùng mã Q8/K8 và retained causal pairs; exact INT32 dot, shift=0. Kỳ vọng 0%. |   
| AV INT32 | Element mismatch rate (%) | Cùng mã A8/V8 và KEEP, cộng hết retained K trước dequantization; đủ 64 output channels, kỳ vọng 0%. |   
| Final Attention output | Mean token Relative-L2 (%) so với SW C11/F3 | Cùng Q/K/V và cùng frozen policy, output cast tương đương. Kiểm sai số triển khai đầu ra; nếu CPU floating-point khác thứ tự phép tính thì báo thực tế và giải thích, không tự đặt ngưỡng để pass sau khi xem kết quả. |   
| Final Attention output | Mean token Relative-L2 (%) so với dense causal FP32 | Q/K/V cùng trạng thái H1 trước quantization. Đo sai số gộp pruning + số học + implementation; không gọi là sai số hardware riêng. |   
   
Công thức:  
- RMSE=sqrt(sum((score_hw_code-score_sw_code)^2)/(count*4096^2)). Tính widened/int64 hoặc float64 tránh overflow phép trừ/bình phương.  
- mismatch_pct=100*mismatch_count/compared_elements; lưu numerator/denominator, max absolute integer difference để debug (không cần headline metric riêng). AV so đủ output rows/channels; QK bỏ invalid/padding.  
- rel_L2[t]=norm2(Y_hw[t]-Y_ref[t])/max(norm2(Y_ref[t]),1e-12) trên 64 channels; headline 100*sum(rel_L2)/row_count. Dùng FP32 reference, cộng thống kê đủ precision. Không lấy mean L2 theo từng head rồi trộn với pooled tensor L2. Report từng context và reference ID riêng.  
Kiểm parity end-to-end preprocessing (representatives, scales, Q/K/V codes), F3 A8 và sA khi cần để xác định nguồn sai nếu mismatch, nhưng không tạo thêm nhóm metric. Lưu NaN/Inf, overflow/saturation theo contract (intentional clamp không đồng nghĩa overflow). Nếu bit-exact fail, log witness, sửa lỗi thực hiện và rerun phần bị ảnh hưởng với run version mới; không loại mẫu sai. Không bắt buộc thêm cosine/MSE/MAE hoặc đo lại P0–P6/C0–C11.  
**Coverage và khóa đối chiếu.** Định danh từng record bằng fixture/layer/query head, kiểm KV head theo mapping. P5 phải so đủ ba mandatory reference scores và mọi optional score của mỗi hàng i≥3, tổng B(B+1)/2−6 score bắt buộc/head với profile Aggressive. Các hàng i<3 do D4 quyết định; nếu hardware vẫn tính score ở đó, báo riêng khỏi denominator bắt buộc. Fail nếu thiếu key, có bản ghi trùng hoặc thiếu bất kỳ so sánh bắt buộc nào dù mismatch count bằng 0. Mask so toàn bộ causal tiles và kiểm future bits bằng 0 riêng. QK so toàn bộ retained causal token pairs, mỗi cặp một INT32. AV so đủ N×64 INT32 elements/head sau khi tích lũy mọi K chunk. Kiểm counts expected/compared bằng mask, geometry và actual N.  
Dùng reference ID p5_sw_same_codes, attention_sw_frozen_same_inputs và attention_dense_fp32_same_h1_inputs. RMSE P5 ở đây đo parity HW–SW, khác RMSE P5–FP32 trong E2. Lưu tổng bình phương code difference và số score so được; kiểm exact mismatch riêng. Hai Relative-L2 lưu sum/count riêng theo reference và aggregate theo token-head rows. Giữ count nghiêm trọng severe_gt_050_count riêng khỏi rate và khỏi top_block_miss_count. E4 báo ngưỡng >0,50 đã thống nhất. Các ngưỡng khác trong E1–E3 nằm ngoài bảng E4.  
**8. Full LLM — Quality trên board**  
Cùng cohort §3.2, H0 và H1 **forward độc lập** qua toàn bộ model, mọi layer. Không inject activation GPU/B0/H0 vào H1 ở chất lượng end-to-end. Predictor mask được sinh lại từ activation H1; không copy mask GPU P3. Cache riêng từng fixture/mode; decode dense CPU, không tính pruning cho decode.  
**8.1. PG-19 — Prefix-last PPL**  
Dùng exact token IDs ids[t-N:t] đã seal; token mục tiêu ids[t] **không nằm trong input**, không có suffix. Không gọi perplexity tool mặc định nếu nó đánh giá full-window/all positions khác protocol. Chỉ lấy logits của token cuối prefix, chuyển FP32, stable log-softmax; NLL=-log_softmax(logits)[target_id]. Không generate. Không teacher-force target vào prefix. Nếu llama.cpp cần cache để chạy prefill, dùng cache mới độc lập và không dùng nó để score các vị trí khác; báo khác biệt runtime, vẫn giữ đúng boundary prefix-last.  
Lưu NLL mỗi fixture/mode; PPL=exp(mean(NLL)). Gộp ba cap bằng mean NLL rồi exp, không trung bình ba PPL; cùng 16 sách được lặp qua 3 cap. Ghi rõ đây là prefix-last PPL trên subset, không phải corpus-standard full-text PPL. PPL_delta_pct=100*(PPL_H1/PPL_H0-1).  
**8.2. Qasper, GovReport, RULER**  
- Qasper: greedy max 128 token mới; F1 bằng qa_f1_score đã pin, max qua gold references theo E3.  
- GovReport: greedy max 512 token mới; ROUGE-L bằng rouge_score đã pin, max qua gold references. ROUGE-L dựa trên dãy con chung dài nhất. Input đã crop theo official, reference gốc; không gọi full-context LongBench score.  
- RULER niah_single_1: greedy max 32 token mới, native retrieval scorer và parser pinned như E3; không tự thay bằng exact match. Giữ đúng needle/family/target. Lưu score raw và thang 0–100.  
- Trước mỗi argmax, kiểm logits hữu hạn, kể cả logits đầu và các bước decode sau. Dùng greedy argmax (tie chọn index nhỏ nhất theo reference), không sampling. Khóa tập EOS ID đã resolve từ model.generation_config.eos_token_id của snapshot/runtime E3 vào E4 manifest trước Gate 2. Không suy ra tập này chỉ từ tokenizer EOS hoặc llama.cpp EOG mặc định. Giữ token EOS trong generated IDs như E3. Dừng khi gặp ID trong tập EOS hoặc đạt cap, không dừng thủ công theo chất lượng. **Chỉ chấm continuation mới sinh, không chấm prompt+continuation.** Detokenize continuation bằng tokenizer đã pin với skip_special_tokens=True, dùng đúng wrapper datasets.py (max qua golds cho LongBench, parser native RULER). Lưu generated IDs, text, stop reason, length, gold/reference ID và raw score 0–1. Điểm trình bày bằng raw score ×100. Không sửa output hay thêm gold vào prompt.  
Báo từng context H0/H1 và delta F1/ROUGE-L/RULER theo điểm trên thang 0–100 (pp), PPL theo % tương đối. Tính paired delta từ các case đã chấm bằng evaluator E3; mỗi H0/H1 pair cùng fixture. Gộp task score bằng trung bình case trong cùng task; gộp PPL bằng pooled NLL theo §8.1 rồi mới tính tỷ lệ. Không dùng chênh lệch điểm giữa task khác đơn vị. Có thể reuse code paired cluster bootstrap E3 (4.000 draws, seed42; PG-19 book và RULER family qua context cùng cluster; Qasper/GovReport phân tầng cap) để kèm CI 95%, không chạy thêm inference. Nếu không có runner bootstrap sẵn, ưu tiên raw scores và descriptive paired delta, ghi rõ chưa có CI thay vì tự suy đoán. Nếu dùng GPU B0/P3 để đối chiếu tham khảo, chỉ join exact 93 fixture IDs và không kỳ vọng text/logit giống tuyệt đối do backend CPU/CUDA khác. Kết luận chính là H0 so H1 trên KV260.  
**9. Full LLM — Performance và Energy**  
Dùng đúng 120 lượt benchmark §3.3 (không phải timing generation/diagnostics).  
| | |  
|-|-|  
| **Metric** | **Định nghĩa** |   
| Prefill latency (ms) | Wall time từ token IDs đã có, bắt đầu full prompt forward đến logits cuối sẵn sàng. Bao gồm toàn bộ model compute, preprocessing, DMA, sync; không gồm load/tokenize, không decode. |   
| Prefill throughput (token/s) | N / prefill_seconds, N là token thật của prompt, không đếm padding. |   
| Prefill speedup (×) | median latency H0 / median latency H1 cùng fixture. |   
| Average board power (W) | Mean theo thời gian trong đúng khoảng prefill, cùng phạm vi nguồn điện của board. |   
| Prefill energy/token (J/token) | Tích phân P(t) trong prefill chia N. Nếu đo tổng năng lượng J trực tiếp, dùng E/N. |   
   
**Đo power/energy:** ưu tiên thiết bị đo nguồn cấp board hoặc telemetry có khả năng đo cùng rail/phạm vi ở H0 và H1. Ghi model thiết bị, rail/phạm vi (board input hay rail cụ thể), sample rate, timestamp, cách sync bắt đầu/kết thúc và đơn vị. Không so power toàn board H0 với riêng PL H1. Giữ overlay/power state hợp lý nhất quán và khai báo trạng thái thực tế. Warm-up ổn định; log CPU governor/temperature, không chạy workload khác; thứ tự 5 repeats luân phiên H0/H1 khi khả dụng (chẵn đảo thứ tự), reset cache mỗi lượt. Nếu sampling quá chậm, có thể tích phân trên chuỗi lặp. Chỉ ghi là prefill energy/token nếu tách được đúng các interval prefill. Nếu tích phân gồm reset hoặc idle gaps, lưu dưới scope chuỗi lặp riêng, ghi rõ tổng token và để prefill-only energy là NA khi không thể tách. Không lấy TDP, số DSP hoặc power mô phỏng Vivado để điền board power đo. Không trừ idle tùy ý; headline dùng gross measured energy trong cùng boundary, nếu chỉ đo rail ghi đúng rail. energy_reduction_pct=100*(1-(E/token_H1)/(E/token_H0)); giá trị âm là tiêu tốn hơn, phải giữ.  
Power/energy không đo được đáng tin → NA, lý do. Không bắt buộc đo thêm decode throughput, TTFT, total generation latency hay năng lượng decode; mục tiêu chỉ prefill. Lưu raw samples nếu đo được và đủ căn cứ tính tích phân; tính median từng metric trên 5 lượt hợp lệ theo mode/fixture. Tính speedup và energy reduction từ các median paired của từng fixture rồi báo median qua 4 fixture/context, kèm min–max hoặc IQR. Lưu đủ 5 lượt và raw power samples khi khả dụng.  
**10. FPGA implementation — bảng tài nguyên và timing closure**  
Trích từ báo cáo **post-implementation** của bitstream thực dùng cho H1 (không lấy V1, không dùng dự toán Stage 1).  
| | |  
|-|-|  
| **Metric** | **Cách báo** |   
| LUT, FF, DSP, BRAM, URAM | Used / Available / %; cùng scope design top; ghi đơn vị BRAM18/36 hoặc block equivalents theo report |   
| Operating frequency (MHz) | Clock thực cấu hình trên board, đối chiếu constraints |   
| WNS (ns), TNS (ns) | Setup timing sau implementation, ghi clock/path scope và timing corner nếu có; lưu timing report gốc |   
   
Nếu report đã có utilization theo hierarchy thì cung cấp để tham khảo, không bắt buộc tách từng module hoặc synthesis lại. Nếu clock/timing không closure, ghi rõ; không nghiệm thu headline official từ build có timing violation ở clock thực dùng. Đối chiếu timing report, clocks/constraints và hash bitstream với run manifest. Không suy Fmax trực tiếp từ frequency target. Không cần ASIC/PPA, GOPS hay thiết kế lại kiến trúc để hoàn thành E4.  
**11. Code cần chuẩn bị và trình tự chạy**  
Tận dụng code llama.cpp/driver/reference đang có; tên script dưới đây là giao diện chức năng đề xuất, không phải khẳng định file đã tồn tại. Người thực hiện có thể đổi tên nhưng giữ schema/contract.  
| | |  
|-|-|  
| **Công việc** | **Kết quả** |   
| Export cohort | prepare_e4_inputs lấy sealed inputs, khóa 36/93/12 danh sách, verify token/hash/IDs |   
| Runner H0/H1 | Hai mode runtime rõ ràng, log path CPU/FPGA thực dùng; nhận exact token IDs, context, fixture ID, không fallback im lặng |   
| Diagnostic | run_attention_diagnostics thu full coverage H1, stream/chunk golden offline, xuất sparsity/numerical counts và witnesses |   
| Benchmark | run_prefill_benchmark thực hiện 12 fixture × 2 × 5, timing nhẹ, power nếu có |   
| Quality | run_llm_quality thực hiện 93 × 2, prefix-last NLL hoặc continuation, chấm bằng pinned evaluator |   
| Aggregate | analyze_e4 check coverage, tính bảng tổng hợp theo context, giữ raw và đơn vị |   
   
Thứ tự:  
1. Kiểm artifact/config, xác nhận offload scope và batch geometry, trích report implementation.  
2. Smoke correctness và seal E4 (§4). Nếu FAIL thì sửa lỗi thực sự trước khi chạy chính thức.  
3. Chạy diagnostics H1 trên 36 fixture, stream kết quả kiểm chứng; không dump toàn bộ attention matrices hoặc full model tensors không cần thiết. Có thể dùng head/chunk, lưu statistics và failure witnesses sau khi kiểm checksum. Không bỏ bất kỳ layer/head/row trong cohort.  
4. Chạy prefill timing/energy 12 fixture × 2 × 5 sau warm-up, tắt debug. H0/H1 dùng cùng inputs. Kết quả này dùng chung cho attention timing và full LLM speedup/energy.  
5. Chạy quality 93 fixture × 2, mỗi mode/case cache mới. Scoring offline. Không chạy thêm official GPU cases.  
6. Tổng hợp, validate, bàn giao report, CSV, scripts, manifest và provenance. Chỉ chạy lại phần thật sự lỗi; không lặp toàn bộ nếu đã đủ evidence.  
Nếu thời gian chạy kéo dài, checkpoint theo fixture/mode/repeat, ghi status rõ. Resume đúng hash/config, không overwrite kết quả tốt bằng một run khác. Nếu đổi code/bitstream/arithmetic, tách run version và rerun những kết quả bị ảnh hưởng. Không trộn run có implementation khác nhau. Không đụng worker backup hoặc xóa dữ liệu E1–E3.  
**12. File kết quả phải bàn giao**  
Đề xuất một folder riêng E4_FPGA_EVALUATION/ (đặt trong khu vực thực nghiệm V2 hoặc đường dẫn team thống nhất), không sửa các báo cáo sealed E1–E3.  
E4_FPGA_EVALUATION/  
   SETUP/  
     e4_run_manifest.json  
     diagnostic_fixtures.json  
     quality_fixtures.json  
     timing_fixtures.json  
     expected_coverage.json  
     scripts/                  # runner, capture, analysis, scoring, hướng dẫn chạy  
   RESULT/  
     RAW_OUTPUT/  
       attention_head_metrics.csv  
       failure_witnesses.jsonl.gz  
       timing_repeats.csv  
       quality_cases.jsonl  
       power_samples.csv       # nếu đo được  
       implementation/         # report Vivado, clock/bitstream provenance  
     OUTPUT/  
       sparsity_by_context.csv  
       numerical_by_context.csv  
       attention_timing_by_context.csv  
       llm_quality_by_context.csv  
       llm_prefill_energy_by_context.csv  
       fpga_utilization.csv  
       validation.json  
     REPORT/  
       E4_FPGA_REPORT.md  
     LOG/  
       run.log  
   
**Schema tối thiểu (có thể dùng CSV/JSONL/Parquet tương đương)**  
- Tất cả record: run_id, fixture_id, dataset, source_id/cluster_id, context_cap, actual_n, input_sha256, mode, status. Diagnostic thêm layer_id, query_head_id, kv_head_id.  
- attention_head_metrics: total/kept/pruned/optional, qk/av executed logical tiles (NA nếu chưa xác minh), TP/TN/FP/FN, oracle denominator, mass_loss_sum,row_count,top_block_miss_count,query_block_count,severe_gt_050_count, P5 required/compared counts, squared code-error sum và code mismatch count, mask expected/compared/mismatch counts, QK/AV expected/compared/mismatch counts, token Relative-L2 sum/count theo reference ID, saturation/overflow/NaN counters. Giữ integer counts và sums chưa làm tròn.  
- timing_repeats: repeat_id,warmup,stage_ms...,attention_total_ms,prefill_total_ms,prefill_tokens,power_W,energy_J,measurement_scope,overlap_notes. Ghi NA với metric không đo được, không điền 0 thay missing; có thể lưu layer stage raw rồi aggregate.  
- quality_cases: input/target/gold hashes, NLL hoặc generated IDs/text/stop reason/length, raw score, scorer/version, prefill coverage summary. H0/H1 đúng fixture pair.  
- validation.json: expected/completed/failed/missing counts, duplicate keys, hash checks, numerical mismatch summary, actual offload coverage, physical skipping evidence status, power availability, blockers và các deviation được ghi rõ.  
**13. Nghiệm thu và báo cáo cho paper**  
Bảng cần có (không bắt buộc tạo nhiều figure):  
1. **FPGA implementation:** LUT/FF/DSP/BRAM/URAM, frequency, WNS/TNS.  
2. **Sparsity:** ba context, total/kept/pruned, actual skip evidence, Oracle TP/TN/FP/FN/recall, mass loss, top-block miss, severe rate.  
3. **Attention timing:** H0/H1 theo context, breakdown stage, total và speedup (chú thích overlap/NA).  
4. **Numerical:** RMSE predictor, mask agreement, QK/AV mismatch, final Attention L2 vs SW và FP32.  
5. **Full LLM:** PPL/F1/ROUGE-L/RULER theo mode/context; prefill latency/tok/s/speedup/power/energy per token. Một bảng quality và một bảng performance-energy đủ.  
Các tỷ lệ block/recall/mismatch dùng sum numerator / sum denominator (micro). Mass loss và mean token L2 dùng sum theo tất cả query token-head rows; severe rate chia đúng rows, top-block miss chia query blocks. Không lấy trung bình % của head để thay số gộp. Lưu count denominator để nhóm viết paper đối chiếu. Không gộp PPL với F1 hoặc retrieval. CI nếu có phải theo nguồn độc lập, không coi millions tokens/heads là independent samples.  
**Completion gates:**  
- Diagnostics: 36/36 H1 fixture, 12.096/12.096 head records, đủ mọi causal block/query row; mask/score/QK/AV đủ coverage và integer parity đạt; D4 và causal invariants đạt. Thiếu trace đủ chứng minh physical skip chỉ được nghiệm thu mask sparsity và ghi partial cho sparse execution.  
- Quality: đủ 186/186 cases, đúng pair input hash/target, score finite và evaluator đúng. Giữ kết quả xấu. Không dùng mục tiêu E3 làm điều kiện loại mẫu E4.  
- Timing: đủ 120 timed records hợp lệ (60/mode, 20/mode/context), warm-up tách riêng, stage scope và wall time hợp lệ; offload thực tế đúng scope. Power/energy có dữ liệu đo đáng tin hoặc ghi NA/lý do.  
- Manifest/implementation: model/coefficients/bitstream/config hash đúng, report tài nguyên/timing đúng build thực chạy, timing closure ở clock thực và provenance đầy đủ.  
- Không ghi COMPLETE nếu thiếu metric bắt buộc hoặc coverage; báo partial và blocker. Power/energy NA có giải trình nếu không có thiết bị là một giới hạn đo, không điền số ảo.  
**Giới hạn kết luận khoa học:** H0→H1 đo  **tác động kết hợp** của dynamic pruning, số học C11/F3, offload predictor/QK/AV và overhead CPU–FPGA. Vì không có Dense FPGA, không thể tách riêng speedup do sparsity khỏi lợi ích FPGA/quantization. E1/E2 là replay có đối chứng trên activation dense. E3 forward độc lập, dùng local FP32 reference theo từng pipeline và thực thi QK/AV dense-masked trên GPU. E4 đánh giá implementation trên KV260 và không lặp ablation. Nếu H1 chậm hơn H0, báo đúng; không lấy phần trăm sparsity hoặc MAC tiết kiệm lý thuyết làm speedup thực tế. Không tuyên bố cải thiện chất lượng chung nếu chỉ một số metric tốt hơn; báo degradation trên từng task. H1 là Aggressive duy nhất trong E4, không suy kết quả cho Balanced/Conservative hay model khác.  
**Bàn giao cuối:** gửi bảng kết quả, report và raw/reference evidence nêu trên cho người viết paper; kèm danh sách mọi blocker/deviation, đo chưa được và run IDs. Không cần báo cáo dài về lịch sử nghiên cứu, không cần chạy thêm FPGA mode, không benchmark MatMul V1.  
**14. Trạng thái bàn giao**  
- **READY FOR FPGA HANDOFF.** Có phạm vi, gói nguồn canonical, contract theo boundary, trình tự triển khai, schema và tiêu chí nghiệm thu để thành viên FPGA bắt đầu công việc.  
- **READY FOR OFFICIAL E4 EXECUTION** chỉ được xác nhận sau khi thành viên FPGA điền provenance của build/driver/bitstream, khóa input và generation settings, chứng minh full-context/offload scope, vượt parity smoke và timing closure, rồi seal run theo §4. Tài liệu này chưa xác nhận các gate đó đã đạt.  
   
   
### **Bắt buộc ghi nhận cấu hình thực nghiệm (Reproducibility)**  
Trước và trong quá trình chạy thực nghiệm, phải tạo file E4_RUN_CONFIGURATION.md để ghi nhận đầy đủ cấu hình thực tế, bao gồm:  
- Phiên bản source code, commit hash, compiler và build flags.  
- Toàn bộ câu lệnh chạy, runtime flags, biến môi trường và tham số được sử dụng.  
- Số CPU threads, CPU affinity, CPU governor, tần số CPU và FPGA.  
- Model, context length, batch size, micro-batch size và seed.  
- Các tính năng, optimization và backend được bật/tắt.  
- Trạng thái hệ thống, nhiệt độ, điều kiện đo power và các tiến trình chạy nền có thể ảnh hưởng kết quả.  
- Bitstream, driver, overlay và cấu hình FPGA tương ứng.  
- Trạng thái thực thi, cảnh báo, lỗi, fallback và mọi thay đổi cấu hình trong từng lượt chạy.  
Khi hoàn thành thực nghiệm CPU-only Dense (H0), phải sử dụng chính file cấu hình đã ghi nhận làm mốc để thiết lập CPU + FPGA Aggressive (H1).  
Đảm bảo hai cấu hình có cùng điều kiện thực nghiệm, ngoại trừ những khác biệt bắt buộc do thuật toán Sparse Attention và cơ chế offload FPGA. Mọi khác biệt phải được ghi rõ và giải thích lý do; không tự ý thay đổi số CPU threads, compiler optimization, runtime flags hoặc điều kiện đo giữa hai cấu hình để tạo lợi thế cho một bên.  
Lưu cấu hình thực tế, command line và log tương ứng với từng run ID. Tất cả phải được bàn giao cùng kết quả thực nghiệm để phục vụ kiểm chứng, tái lập thực nghiệm, đối chiếu kết quả và cung cấp minh chứng khi viết paper hoặc phản biện.  
   
