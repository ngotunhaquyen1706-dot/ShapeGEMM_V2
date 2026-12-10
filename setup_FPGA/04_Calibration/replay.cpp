#define main shapegemm_existing_test_main
#include "test-shapegemm-model.cpp"
#undef main

#include "shapegemm.h"
#include "wire.h"
#include <cstdlib>
#include <iomanip>
#include <sstream>
#include <iterator>

namespace {
void write_trace(const capture & trace, int n, const char * path) {
    std::ofstream out(path, std::ios::binary);
    for (const auto & layer : trace) {
        for (int i = 0; i < 4; ++i) {
            const auto & values = layer.tensors[i];
            require(values.size() == size_t(n) * (i == 0 || i == 3 ? 14 : 2) * 64,
                    "incomplete attention capture");
            out.write(reinterpret_cast<const char *>(values.data()), values.size() * sizeof(float));
        }
    }
    require(bool(out), "trace write failed");
}

int run_model(int argc, char ** argv) {
    require(argc == 10, "run MODEL PREFIX TARGET BACKEND PROFILE TABLE TRACE GENERATE");
    std::ifstream prefix(argv[3]), target(argv[4]);
    require(bool(prefix) && bool(target), "cannot read token files");
    std::vector<llama_token> prompt{std::istream_iterator<llama_token>(prefix), {}};
    std::vector<llama_token> continuation{std::istream_iterator<llama_token>(target), {}};
    require(prefix.eof() && target.eof(), "invalid token file");
    const int n = int(prompt.size());
    require(n == 512 || n == 1024 || n == 2048, "unsupported prefix length");
    std::vector<llama_token> eos;
    if (const char * configured = std::getenv("SHAPEGEMM_REPLAY_EOS_IDS")) {
        std::istringstream ids(configured);
        eos.assign(std::istream_iterator<llama_token>(ids), {});
        require(ids.eof() && !eos.empty(), "invalid pinned EOS IDs");
    }
    const int generate = std::stoi(argv[9]);
    require(generate >= 0, "invalid generation length");
    auto model_params = llama_model_default_params();
    model_params.n_gpu_layers = 0;
    llama_backend_init();
    std::unique_ptr<llama_model, decltype(&llama_model_free)> model(
        llama_model_load_from_file(argv[2], model_params), llama_model_free);
    require(bool(model), "model load failed");
    const auto * vocab = llama_model_get_vocab(model.get());
    const int vocab_size = llama_vocab_n_tokens(vocab);
    for (auto token : prompt) require(token >= 0 && token < vocab_size, "invalid prefix token");
    for (auto token : continuation) require(token >= 0 && token < vocab_size, "invalid target token");
    capture trace;
    auto params = llama_context_default_params();
    params.n_ctx = std::max(2560, n + int(continuation.size()) + generate + 1);
    params.n_batch = params.n_ubatch = n;
    params.n_threads = params.n_threads_batch = 4;
    params.flash_attn_type = LLAMA_FLASH_ATTN_TYPE_DISABLED;
    const std::string backend = argv[5];
    params.shapegemm.enabled = backend != "native";
    params.shapegemm.backend = argv[5];
    params.shapegemm.profile = argv[6];
    params.shapegemm.test_coefficients = params.shapegemm.enabled ? argv[7] : nullptr;
    const bool tracing = std::string(argv[8]) != "-";
    require(!tracing || backend != "wire-mock", "capture native and CPU paths only");
    if (tracing) {
        params.cb_eval = capture_attention;
        params.cb_eval_user_data = &trace;
    }
    const auto pass = [&](bool greedy) {
        context ctx(llama_init_from_model(model.get(), params), llama_free);
        require(bool(ctx), "context init failed");
        const auto decode = [&](const llama_token * tokens, int count, int offset) {
            std::unique_ptr<llama_batch_ext, decltype(&llama_batch_ext_free)> batch(
                llama_batch_ext_init(ctx.get()), llama_batch_ext_free);
            require(bool(batch), "batch allocation failed");
            for (int i = 0; i < count; ++i) {
                const llama_pos pos = offset + i;
                const int index = llama_batch_ext_add_token(batch.get(), 0, tokens[i]);
                require(index >= 0 && llama_batch_ext_set_pos(batch.get(), index, &pos)
                        && llama_batch_ext_set_output_logits(batch.get(), index, i == count - 1),
                        "batch construction failed");
            }
            require(llama_process(ctx.get(), LLAMA_PROCESS_TYPE_DECODE, batch.get()) == 0, "decode failed");
            const float * logits = llama_get_logits_ith(ctx.get(), -1);
            require(logits && std::all_of(logits, logits + vocab_size, [](float x) { return std::isfinite(x); }),
                    "invalid logits");
            return logits;
        };
        auto logits = decode(prompt.data(), n, 0);
        if (!greedy && tracing) write_trace(trace, n, argv[8]);
        if (greedy) {
            std::cout << ",\"generated_tokens\":[";
            std::string generated_text;
            for (int i = 0; i < generate; ++i) {
                const auto token = llama_token(std::max_element(logits, logits + vocab_size) - logits);
                if (eos.empty() && llama_vocab_is_eog(vocab, token)) break;
                if (i) std::cout << ',';
                std::cout << token;
                if (std::find(eos.begin(), eos.end(), token) != eos.end()) break;
                std::array<char, 1024> piece{};
                int len = llama_token_to_piece(vocab, token, piece.data(), piece.size(), 0, false);
                require(len >= 0, "token piece too long");
                generated_text.append(piece.data(), len);
                if (i + 1 < generate) logits = decode(&token, 1, n + i);
            }
            std::cout << "],\"generated_utf8_hex\":\"";
            for (unsigned char byte : generated_text) {
                std::cout << std::hex << std::setw(2) << std::setfill('0') << int(byte);
            }
            std::cout << std::dec << "\"";
        } else {
            double nll = 0;
            for (size_t i = 0; i < continuation.size(); ++i) {
                const double peak = *std::max_element(logits, logits + vocab_size);
                double denom = 0;
                for (int j = 0; j < vocab_size; ++j) denom += std::exp(logits[j] - peak);
                nll += std::log(denom) + peak - logits[continuation[i]];
                if (i + 1 < continuation.size()) logits = decode(&continuation[i], 1, n + int(i));
            }
            std::cout << "{\"target_tokens\":" << continuation.size()
                      << ",\"nll_sum\":" << std::setprecision(17) << nll;
        }
    };
    pass(false);
    if (generate) pass(true);
    std::cout << "}\n";
    return 0;
}
}

int main(int argc, char ** argv) {
    try {
        require(argc >= 2, "expected encode or run");
        if (std::string(argv[1]) == "encode") {
            require(argc == 4, "encode CALIBRATION_TEXT BINARY");
            const auto data = shapegemm::encode_coefficients(*shapegemm::read_calibration(argv[2]));
            std::ofstream out(argv[3], std::ios::binary);
            out.write(reinterpret_cast<const char *>(data.data()), data.size());
            require(bool(out), "could not write encoded coefficients");
            return 0;
        }
        require(std::string(argv[1]) == "run", "expected encode or run");
        return run_model(argc, argv);
    } catch (const std::exception & e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}

