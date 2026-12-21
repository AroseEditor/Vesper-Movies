#include "llama.h"

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace {

struct VyseLlamaHandle {
  llama_model* model = nullptr;
  llama_context* ctx = nullptr;
  llama_batch_ext* batch = nullptr;
  const llama_vocab* vocab = nullptr;
  int n_ctx = 4096;
  int n_batch = 512;
  std::atomic<bool> abort_flag{false};
  std::mutex gen_mutex;
};

void write_err(char* buf, int len, const char* msg) {
  if (!buf || len <= 0) return;
  if (!msg) msg = "Unknown native error";
  std::snprintf(buf, static_cast<size_t>(len), "%s", msg);
}

bool batch_eval_tokens(
    llama_context* ctx,
    llama_batch_ext* batch,
    const llama_token* tokens,
    int32_t n_tokens,
    llama_pos start_pos) {
  llama_batch_ext_clear(batch);
  for (int32_t i = 0; i < n_tokens; ++i) {
    const int32_t idx = llama_batch_ext_add_token(batch, 0, tokens[i]);
    if (idx < 0) return false;
    const llama_pos pos = start_pos + i;
    llama_batch_ext_set_pos(batch, idx, &pos);
  }
  llama_batch_ext_set_output_logits(batch, n_tokens - 1, true);
  return llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch) == 0;
}

std::string format_chat_prompt(
    const llama_model* model,
    const char* system_prompt,
    const char* user_prompt) {
  const std::string sys = system_prompt ? system_prompt : "";
  const std::string usr = user_prompt ? user_prompt : "";

  std::vector<llama_chat_message> msgs;
  if (!sys.empty()) msgs.push_back({"system", sys.c_str()});
  msgs.push_back({"user", usr.c_str()});

  const char* tmpl = llama_model_chat_template(model, nullptr);
  if (!tmpl || !tmpl[0]) tmpl = "chatml";

  int32_t cap = static_cast<int32_t>(sys.size() + usr.size() + 512);
  std::vector<char> buf(static_cast<size_t>(cap));
  int32_t len = llama_chat_apply_template(
      tmpl, msgs.data(), msgs.size(), true, buf.data(), cap);
  if (len > cap) {
    buf.resize(static_cast<size_t>(len) + 16);
    len = llama_chat_apply_template(
        tmpl, msgs.data(), msgs.size(), true, buf.data(), static_cast<int32_t>(buf.size()));
  }
  if (len > 0 && len <= static_cast<int32_t>(buf.size())) {
    return std::string(buf.data(), static_cast<size_t>(len));
  }

  std::string out;
  if (!sys.empty()) {
    out += "<|im_start|>system\n";
    out += sys;
    out += "\n<|im_end|>\n";
  }
  out += "<|im_start|>user\n";
  out += usr;
  out += "\n<|im_end|>\n<|im_start|>assistant\n";
  return out;
}

}

#ifdef _WIN32
#define VYSETV_LLAMA_EXPORT __declspec(dllexport)
#else
#define VYSETV_LLAMA_EXPORT __attribute__((visibility("default")))
#endif

extern "C" {

VYSETV_LLAMA_EXPORT
void* vysetv_llama_open(
    const char* model_path,
    int n_ctx,
    int n_threads,
    char* err_buf,
    int err_len) {
  if (!model_path || !model_path[0]) {
    write_err(err_buf, err_len, "Model file path is empty");
    return nullptr;
  }

  static std::once_flag init_once;
  std::call_once(init_once, []() {
    llama_log_set([](enum ggml_log_level level, const char* , void* ) {
      (void)level;
    }, nullptr);
    llama_backend_init();
  });

  llama_model_params mparams = llama_model_default_params();
  mparams.n_gpu_layers = 0;

  llama_model* model = llama_model_load_from_file(model_path, mparams);
  if (!model) {
    write_err(err_buf, err_len, "Failed to load GGUF model (invalid file or insufficient memory)");
    return nullptr;
  }

  const llama_vocab* vocab = llama_model_get_vocab(model);
  if (!vocab) {
    llama_model_free(model);
    write_err(err_buf, err_len, "Failed to read GGUF vocabulary");
    return nullptr;
  }

  const int eff_ctx = std::clamp(n_ctx > 0 ? n_ctx : 4096, 512, 8192);
  const int eff_batch = std::min(512, eff_ctx);
  int hw_threads = static_cast<int>(std::thread::hardware_concurrency());
  if (hw_threads <= 0) hw_threads = 4;
  const int eff_threads = n_threads > 0
      ? std::clamp(n_threads, 1, 8)
      : std::clamp(std::max(2, hw_threads / 2), 2, 6);

  llama_context_params cparams = llama_context_default_params();
  cparams.n_ctx = static_cast<uint32_t>(eff_ctx);
  cparams.n_batch = static_cast<uint32_t>(eff_batch);
  cparams.n_ubatch = static_cast<uint32_t>(eff_batch);
  cparams.n_threads = eff_threads;
  cparams.n_threads_batch = eff_threads;

  llama_context* ctx = llama_init_from_model(model, cparams);
  if (!ctx) {
    llama_model_free(model);
    write_err(err_buf, err_len, "Failed to allocate llama context (try a smaller model or context)");
    return nullptr;
  }

  llama_batch_ext* batch = llama_batch_ext_init(ctx);
  if (!batch) {
    llama_free(ctx);
    llama_model_free(model);
    write_err(err_buf, err_len, "Failed to initialize llama batch");
    return nullptr;
  }

  auto* h = new VyseLlamaHandle();
  h->model = model;
  h->ctx = ctx;
  h->batch = batch;
  h->vocab = vocab;
  h->n_ctx = eff_ctx;
  h->n_batch = eff_batch;
  return h;
}

VYSETV_LLAMA_EXPORT
void vysetv_llama_close(void* raw_handle) {
  if (!raw_handle) return;
  auto* h = static_cast<VyseLlamaHandle*>(raw_handle);
  h->abort_flag.store(true);
  std::lock_guard<std::mutex> lock(h->gen_mutex);
  if (h->batch) llama_batch_ext_free(h->batch);
  if (h->ctx) llama_free(h->ctx);
  if (h->model) llama_model_free(h->model);
  delete h;
}

VYSETV_LLAMA_EXPORT
void vysetv_llama_abort(void* raw_handle) {
  if (!raw_handle) return;
  static_cast<VyseLlamaHandle*>(raw_handle)->abort_flag.store(true);
}

VYSETV_LLAMA_EXPORT
int vysetv_llama_generate(
    void* raw_handle,
    const char* system_prompt,
    const char* user_prompt,
    float temperature,
    int max_tokens,
    char* out_buf,
    int out_len,
    char* err_buf,
    int err_len) {
  if (!raw_handle) {
    write_err(err_buf, err_len, "Model is not loaded");
    return -1;
  }
  if (!out_buf || out_len <= 1) {
    write_err(err_buf, err_len, "Output buffer too small");
    return -1;
  }

  auto* h = static_cast<VyseLlamaHandle*>(raw_handle);
  std::lock_guard<std::mutex> lock(h->gen_mutex);
  h->abort_flag.store(false);

  llama_memory_clear(llama_get_memory(h->ctx), true);

  const std::string prompt = format_chat_prompt(h->model, system_prompt, user_prompt);
  const int n_needed = -llama_tokenize(
      h->vocab, prompt.c_str(), static_cast<int32_t>(prompt.size()), nullptr, 0, true, true);
  if (n_needed <= 0) {
    write_err(err_buf, err_len, "Failed to measure prompt tokens");
    return -1;
  }

  if (n_needed >= h->n_ctx - 32) {
    write_err(err_buf, err_len, "Input chunk exceeds offline context window");
    return -1;
  }

  std::vector<llama_token> prompt_tokens(static_cast<size_t>(n_needed));
  if (llama_tokenize(
          h->vocab,
          prompt.c_str(),
          static_cast<int32_t>(prompt.size()),
          prompt_tokens.data(),
          n_needed,
          true,
          true) < 0) {
    write_err(err_buf, err_len, "Failed to tokenize translation prompt");
    return -1;
  }

  llama_pos pos = 0;
  for (int32_t offset = 0; offset < n_needed; offset += h->n_batch) {
    if (h->abort_flag.load()) {
      write_err(err_buf, err_len, "Translation cancelled");
      return -1;
    }
    const int32_t chunk = std::min(h->n_batch, n_needed - offset);
    if (!batch_eval_tokens(h->ctx, h->batch, prompt_tokens.data() + offset, chunk, pos)) {
      write_err(err_buf, err_len, "Failed evaluating prompt tokens");
      return -1;
    }
    pos += chunk;
  }

  llama_sampler* smpl = llama_sampler_chain_init(llama_sampler_chain_default_params());
  if (!smpl) {
    write_err(err_buf, err_len, "Failed creating sampler");
    return -1;
  }
  if (temperature <= 0.01f) {
    llama_sampler_chain_add(smpl, llama_sampler_init_greedy());
  } else {
    llama_sampler_chain_add(smpl, llama_sampler_init_min_p(0.05f, 1));
    llama_sampler_chain_add(smpl, llama_sampler_init_temp(temperature));
    llama_sampler_chain_add(smpl, llama_sampler_init_dist(LLAMA_DEFAULT_SEED));
  }

  const int budget = std::clamp(max_tokens > 0 ? max_tokens : 2048, 32, h->n_ctx - pos - 1);
  std::string response;
  response.reserve(2048);

  for (int step = 0; step < budget; ++step) {
    if (h->abort_flag.load()) {
      llama_sampler_free(smpl);
      write_err(err_buf, err_len, "Translation cancelled");
      return -1;
    }

    const llama_token tok = llama_sampler_sample(smpl, h->ctx, -1);
    if (llama_vocab_is_eog(h->vocab, tok)) break;

    char piece_buf[256];
    const int piece_len = llama_token_to_piece(h->vocab, tok, piece_buf, sizeof(piece_buf), 0, true);
    if (piece_len > 0) {
      response.append(piece_buf, static_cast<size_t>(piece_len));
    }

    if (pos + 1 >= h->n_ctx) break;
    if (!batch_eval_tokens(h->ctx, h->batch, &tok, 1, pos)) {
      llama_sampler_free(smpl);
      write_err(err_buf, err_len, "Failed decoding next token");
      return -1;
    }
    ++pos;
  }

  llama_sampler_free(smpl);

  const int copy_len = std::min(static_cast<int>(response.size()), out_len - 1);
  if (copy_len > 0) {
    std::memcpy(out_buf, response.data(), static_cast<size_t>(copy_len));
  }
  out_buf[copy_len] = '\0';
  return copy_len;
}

}
