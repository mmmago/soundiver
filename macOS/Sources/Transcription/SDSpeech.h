#pragma once
#include <stdbool.h>
#include <stdint.h>

// What runs Parakeet: sherpa-onnx, and Silero's detector of voices. All of it at 16 kHz, but what `sd_voice_feed` takes. None of it is for two threads at
// once, but `sd_recognizer_read`. As in Windows/Platform/include/SDPlatform.h, with the paths in UTF-8.
#ifdef __cplusplus
extern "C" {
#endif
#pragma clang assume_nonnull begin

typedef struct SDRecognizer SDRecognizer;
typedef struct SDVoiceDetector SDVoiceDetector;

/// `folder`: where Parakeet is. It takes about a second, and as much memory as the files. NULL when it can't be read.
SDRecognizer *_Nullable sd_recognizer_create(const char *folder, int32_t threads);
void sd_recognizer_release(SDRecognizer *recognizer);
/// What is said in a passage of at most half a minute that starts at `start`, in seconds: a line for each piece of a word, when it starts and ends in
/// milliseconds, then its text, which has a space first when it begins a word. To be freed with `free`.
char *_Nullable sd_recognizer_read(SDRecognizer *recognizer, const float *samples, int32_t count, double start);

/// `threshold`: from 0 to 1, how sure it has to be. `silence`, in seconds: what ends a passage. `longest`: past it, one is cut at its first pause.
SDVoiceDetector *_Nullable sd_voice_create(const char *model, double sampleRate, float threshold, float silence, float longest);
void sd_voice_release(SDVoiceDetector *detector);
void sd_voice_feed(SDVoiceDetector *detector, const float *samples, int32_t count);
/// Nothing comes after: the last passage ends there.
void sd_voice_finish(SDVoiceDetector *detector);
/// The next passage with a voice, which stays there until the next call: when it starts, and its samples. NULL when there is none for now.
const float *_Nullable sd_voice_next(SDVoiceDetector *detector, double *start, int32_t *count);

#pragma clang assume_nonnull end
#ifdef __cplusplus
}
#endif
