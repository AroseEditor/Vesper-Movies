
#include <atomic>
#include <cstdlib>
#include <cstring>
#include <string>
#include <thread>
#include <algorithm>

#include "whisper.h"

#if defined(_WIN32)
#define VYSETV_WHISPER_EXPORT __declspec(dllexport)
#else
#define VYSETV_WHISPER_EXPORT __attribute__((visibility("default")))
#endif

namespace {

struct Handle {
    whisper_context * ctx = nullptr;
    std::atomic<bool> abort{false};
};

void quiet(enum ggml_log_level, const char *, void *) {}

void add_json_string(std::string & out, const char * s) {
    out += '"';
    for (const unsigned char * p = (const unsigned char *) s; *p; ++p) {
        const unsigned char c = *p;
        if (c == '"' || c == '\\') {
            out += '\\';
            out += (char) c;
        } else if (c < 0x20) {
            char buf[8];
            snprintf(buf, sizeof buf, "\\u%04x", c);
            out += buf;
        } else {
            out += (char) c;
        }
    }
    out += '"';
}

char * dup(const std::string & s) {
    char * out = (char *) malloc(s.size() + 1);
    if (out) memcpy(out, s.c_str(), s.size() + 1);
    return out;
}

}

extern "C" {

VYSETV_WHISPER_EXPORT
void * vysetv_whisper_open(const char * model_path, int aheads) {
    whisper_log_set(quiet, nullptr);
    whisper_context_params cp = whisper_context_default_params();
    cp.use_gpu = false;
    cp.flash_attn = false;
    if (aheads > 0) {
        cp.dtw_token_timestamps = true;
        cp.dtw_aheads_preset = (whisper_alignment_heads_preset) aheads;
    }
    whisper_context * ctx = whisper_init_from_file_with_params(model_path, cp);
    if (!ctx) return nullptr;
    Handle * h = new Handle();
    h->ctx = ctx;
    return h;
}

VYSETV_WHISPER_EXPORT
void vysetv_whisper_close(void * handle) {
    Handle * h = (Handle *) handle;
    if (!h) return;
    whisper_free(h->ctx);
    delete h;
}

VYSETV_WHISPER_EXPORT
void vysetv_whisper_abort(void * handle) {
    Handle * h = (Handle *) handle;
    if (h) h->abort.store(true);
}

VYSETV_WHISPER_EXPORT
char * vysetv_whisper_transcribe(void * handle, const float * pcm, int n, const char * lang, int threads) {
    Handle * h = (Handle *) handle;
    if (!h || !pcm || n <= 0) return nullptr;
    h->abort.store(false);
    whisper_full_params p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    const int hw = (int) std::max(1u, std::thread::hardware_concurrency());
    p.n_threads = threads > 0 ? threads : std::min(4, hw);
    p.no_context = true;
    p.single_segment = false;
    p.print_special = false;
    p.print_progress = false;
    p.print_realtime = false;
    p.print_timestamps = false;
    p.token_timestamps = true;
    p.suppress_nst = true;
    p.language = (lang && *lang) ? lang : "auto";
    p.detect_language = false;
    p.abort_callback = [](void * data) { return ((Handle *) data)->abort.load(); };
    p.abort_callback_user_data = h;
    if (whisper_full(h->ctx, p, pcm, n) != 0 || h->abort.load()) return nullptr;

    std::string out = "{\"lang\":";
    add_json_string(out, whisper_lang_str(whisper_full_lang_id(h->ctx)));
    out += ",\"words\":[";
    const whisper_token eot = whisper_token_eot(h->ctx);
    bool first = true;
    std::string word;
    double w0 = 0, w1 = 0, wd = -1, wp = 0;
    int pieces = 0;
    auto flush = [&]() {
        size_t a = 0, b = word.size();
        while (a < b && word[a] == ' ') a++;
        while (b > a && word[b - 1] == ' ') b--;
        if (b > a) {
            char head[96];
            snprintf(head, sizeof head, "%s[%.2f,%.2f,%.2f,", first ? "" : ",", w0, w1, wd);
            out += head;
            add_json_string(out, word.substr(a, b - a).c_str());
            char tail[32];
            snprintf(tail, sizeof tail, ",%.3f]", pieces ? wp / pieces : 0.0);
            out += tail;
            first = false;
        }
        word.clear();
        pieces = 0;
        wp = 0;
        wd = -1;
    };
    const int segments = whisper_full_n_segments(h->ctx);
    for (int i = 0; i < segments; i++) {
        const int tokens = whisper_full_n_tokens(h->ctx, i);
        for (int j = 0; j < tokens; j++) {
            const whisper_token_data t = whisper_full_get_token_data(h->ctx, i, j);
            if (t.id >= eot) continue;
            const char * text = whisper_full_get_token_text(h->ctx, i, j);
            if (!text || !*text) continue;
            if (text[0] == ' ' && !word.empty()) flush();
            if (word.empty()) {
                w0 = t.t0 / 100.0;
                wd = t.t_dtw >= 0 ? t.t_dtw / 100.0 : -1;
            }
            w1 = t.t1 / 100.0;
            word += text;
            wp += t.p;
            pieces++;
        }
        flush();
    }
    out += "]}";
    return dup(out);
}

VYSETV_WHISPER_EXPORT
void vysetv_whisper_free(char * s) {
    free(s);
}

VYSETV_WHISPER_EXPORT
int vysetv_vad_probs(const char * model_path, const float * pcm, int n, float * out, int max) {
    whisper_log_set(quiet, nullptr);
    whisper_vad_context_params cp = whisper_vad_default_context_params();
    cp.use_gpu = false;
    cp.n_threads = 1;
    whisper_vad_context * v = whisper_vad_init_from_file_with_params(model_path, cp);
    if (!v) return -1;
    int written = -1;
    if (whisper_vad_detect_speech(v, pcm, n)) {
        const int k = whisper_vad_n_probs(v);
        const float * probs = whisper_vad_probs(v);
        written = std::min(k, max);
        memcpy(out, probs, sizeof(float) * written);
    }
    whisper_vad_free(v);
    return written;
}

}
