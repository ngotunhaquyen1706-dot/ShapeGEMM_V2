# Bàn giao ShapeGEMM V2 E4 cho nhóm FPGA

Đọc [handoff E4 mới nhất](ShapeGEMM_V2_E4_FPGA_Experimental_Handoff.md). Bản trong gói được sao y từ tài liệu Markdown dành cho agent trong thư mục SETUP đo số liệu của workspace. Gói này cung cấp dữ liệu và software reference để bắt đầu tích hợp. Thành viên FPGA phụ trách build H0/H1, hook llama.cpp, RTL, driver, overlay, coefficient ROM, runner KV260 và các gate nghiệm thu trong handoff.

## Bắt đầu từ bản clone

Từ root của repo đã clone, chuyển vào `E4_SETUP`. Các lệnh dưới đây chạy tại đó.

1. Kiểm phần có trong Git bằng `python3 verify_setup.py`. Dùng `fixture-index/diagnostic.json`, `quality.json` và `timing.json` để xem 36/93/12 fixture IDs, context, nguồn và input hash. Các danh sách được chọn từ exact sealed fixture theo quy tắc §3 của handoff. Quality gồm 48 PG-19, 15 Qasper, 15 GovReport và 15 RULER; 12 timing là tập con của diagnostics. Payload chứa token IDs và đáp án cần chuyển riêng theo mục dưới.
2. Đọc `config/E4-aggressive.json` và `config/balancing.json`. Chúng giữ byte canonical. Dùng 336 assignment theo `layer*14+query_head`, KV group `query_head//7`. Bên FPGA xuất và kiểm ROM của build thực. `config/generation.json` khóa EOS **151645** và các cap E3. EOS được resolve offline bằng metadata GGUF của snapshot E3 và Transformers 4.57.6, theo fallback `GenerationConfig.from_model_config` khi snapshot không có `generation_config.json`. Giữ EOS trong generated IDs và loại special tokens khi detokenize bằng `tokenizer/`.
3. Tải đúng model và evaluator dưới đây. Sau khi có payload riêng, chạy `python3 verify_setup.py --model model/qwen2.5-0.5b-instruct-q4_k_m.gguf --evaluators evaluators --payload local-only`. Bước này kiểm byte hash model, commit/hash từng file evaluator, exact fixture counts, token hashes và target/gold hashes. Chưa chạy E4 nếu một kiểm tra bắt buộc còn thiếu.

## Model, scorer và môi trường host

```sh
mkdir -p model evaluators
curl -fL -o model/qwen2.5-0.5b-instruct-q4_k_m.gguf \
  https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/9217f5db79a29953eb74d5343926648285ec7e67/qwen2.5-0.5b-instruct-q4_k_m.gguf
git clone https://github.com/THUDM/LongBench.git evaluators/longbench
git -C evaluators/longbench checkout --detach 2e00731f8d0bff23dc4325161044d0ed8af94c1e
git clone https://github.com/NVIDIA/RULER.git evaluators/ruler
git -C evaluators/ruler checkout --detach c3f5e3b4f87f97e048793bb510a3a6b19a46bf3a
```

GGUF SHA256 là `74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db`. Tokenizer snapshot được sinh từ GGUF Qwen đã pin và giữ kèm Apache-2.0 LICENSE. Pin và SHA256 của evaluator/tokenizer nằm trong [runtime evidence](provenance/host-runtime-and-evaluators.json).

Trên host Linux, dùng Python 3.14.4 như môi trường E3. Dùng PyTorch 2.11.0 CPU để gọi golden offline; evidence E3 ghi bản CUDA 12.8 `2.11.0+cu128` cho run gốc. Không cần CUDA trên KV260. Tạo môi trường host và cài dependency version đã pin.

```sh
python3.14 -m venv .venv
. .venv/bin/activate
python -m pip install --index-url https://download.pytorch.org/whl/cpu torch==2.11.0
python -m pip install -r requirements-host.txt
setup="../Official_experiment_for_paper/attention_precision/SETUP"
PYTHONPATH="$setup:$setup/development" python - <<'PY'
from pathlib import Path
from official import metrics, replay
from official.datasets import longbench_scorer, ruler_scorer

longbench_scorer(Path("evaluators/longbench"))
ruler_scorer(Path("evaluators/ruler"))
print("PASS: golden/metrics imports and pinned scorer initialization")
PY
```

Dùng [replay](../Official_experiment_for_paper/attention_precision/SETUP/official/replay.py) cho P5 và numerical reference, [metrics](../Official_experiment_for_paper/attention_precision/SETUP/official/metrics.py) cho Oracle/sparsity/mass loss/Relative-L2, [fixed replay](../Official_experiment_for_paper/attention_precision/SETUP/development/downstream/fixed_replay.py) cho packing/RNE/comparator, [F3](../Official_experiment_for_paper/attention_precision/SETUP/development/final_numerical/fusion.py) và [wrapper scorer](../Official_experiment_for_paper/attention_precision/SETUP/official/datasets.py). Dùng [runner E3](../Official_experiment_for_paper/attention_precision/SETUP/official/runner.py) để đối chiếu prefix-last NLL, finite guard, greedy và continuation-only scoring. Các script official E3 có gate cho CUDA và workspace gốc; E4 gọi hàm tham chiếu/scorer và dùng runner KV260 riêng. Dùng [protocol V2](../Nghiên%20cứu%20thuật%20toán/OFFICIAL_EVALUATION_PROTOCOL_V2.md), [frozen spec](../research_note_handoff/FROZEN_ALGORITHM_SPEC.json) và [hardware spec](../research_note_handoff/HARDWARE_MODULE_SPEC.md) để giải quyết khác biệt.

## Chuyển giao exact payload và quyền sử dụng

Bản clone chứa fixture IDs và checksum. Các file dưới đây được tạo local từ `fixtures.json` đã seal và nằm trong `local-only/`, được Git ignore.

- `diagnostic_fixtures.json`, `quality_fixtures.json`, `timing_fixtures.json` chứa input IDs, target/gold theo task và hash kiểm chứng. Digest từng payload nằm tại [payload-sha256.json](fixture-index/payload-sha256.json).
- `dataset_manifest.json` và `exclusion_manifest.json` là bản gốc local dùng khi cần đối chiếu provenance nguồn. Seal và source inventory trong [provenance/](provenance/) giữ nguyên byte; đường dẫn lịch sử được giải bằng relocation mapping. Gói E4 xác minh phần pin cần cho E4; restore/verifier E1–E3 đầy đủ cần các artifact tương ứng của run gốc.

Handoff cohort trộn PG-19, LongBench và RULER. Dataset card của bản VisionTheta và LongBench gốc được kiểm nhưng chưa xác lập được quyền phân phối lại **exact payload hỗn hợp**, gồm token IDs có thể giải mã thành text và gold answers. Giấy phép code evaluator không tự cấp quyền cho dữ liệu nguồn. Chuyển ba payload nguyên byte qua kênh nội bộ được chủ dữ liệu hoặc đơn vị nghiên cứu cho phép, kiểm SHA256 trước khi dùng. Nếu người nhận đã được quyền truy cập `fixtures.json` gốc, có thể tự xuất bằng `python3 fixture_tools.py --source /path/to/fixtures.json --payload local-only`. Script kiểm SHA256 của file seal trước khi chọn, rồi đối chiếu cả ba digest đã công bố. Không dựng prompt hoặc token hóa lại thay cho payload.

Các Parquet dataset nguồn chỉ phục vụ kiểm provenance; E4 nhận exact payload nên không cần tải lại. Không cần tải Release Assets E1/E2/E3, venv CUDA lịch sử, raw shards hay activations. Oracle E4 lấy activation của chính H1.

## Bảng đối chiếu kết quả

- [Báo cáo E1/E2/E3](../Official_experiment_for_paper/attention_precision/RESULT/REPORT_E1_E2_E3_for_paper/)
- [E1-B native](../Official_experiment_for_paper/attention_precision/RESULT/OUTPUT/official/analysis-v2/e1b_native_summary.csv), [E2 ablation](../Official_experiment_for_paper/attention_precision/RESULT/OUTPUT/official/analysis-v2/e2_ablation_summary.csv)
- [E3 case-level](../Official_experiment_for_paper/attention_precision/RESULT/OUTPUT/official/analysis-e3/e3_cases.csv) và [headlines](../Official_experiment_for_paper/attention_precision/RESULT/OUTPUT/official/analysis-e3/)
- [Coverage E1/E2](../Official_experiment_for_paper/attention_precision/RESULT/RAW_OUTPUT/official/run-v2/coverage_e1-e2.json) và [coverage E3](../Official_experiment_for_paper/attention_precision/RESULT/RAW_OUTPUT/official/run-v2-e3/coverage_e3.json)
