#!/usr/bin/env bash
RUNNER="${SHAPEGEMM_E4_RUNNER:-$ROOT/runtime/kv260_software_v2_1_fixed/bin/shapegemm-e4}"
MODEL="${SHAPEGEMM_MODEL:-$ROOT/03_Model/qwen2.5-0.5b-instruct-q4_k_m.gguf}"
if [[ ! -f "$MODEL" && -z ${SHAPEGEMM_MODEL:-} ]]; then
    MODEL="$ROOT/03_Model/Qwen2.5-0.5B-Instruct-Q4_K_M.gguf"
fi
test -x "$RUNNER"
verify_model() {
    local expected=74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db actual
    actual="$(sha256sum "$MODEL")"
    test "${actual%% *}" = "$expected"
}
