extern void vysetv_whisper_open(void);
extern void vysetv_whisper_close(void);
extern void vysetv_whisper_abort(void);
extern void vysetv_whisper_transcribe(void);
extern void vysetv_whisper_free(void);
extern void vysetv_vad_probs(void);

__attribute__((used, visibility("default")))
void (*const vyse_whisper_keep[])(void) = {
    vysetv_whisper_open,
    vysetv_whisper_close,
    vysetv_whisper_abort,
    vysetv_whisper_transcribe,
    vysetv_whisper_free,
    vysetv_vad_probs,
};
