#ifndef NEXTPLAYER_FFCOMMON_H
#define NEXTPLAYER_FFCOMMON_H

#include <jni.h>
#include <android/log.h>

extern "C" {
#include <libavcodec/avcodec.h>
#include "libswresample/swresample.h"
};

#define LOG_TAG "ffmpeg_jni"
#define LOGE(...) \
  ((void)__android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__))
#define ERROR_STRING_BUFFER_LENGTH 256


void releaseContext(AVCodecContext *context);

AVCodec *getCodecByName(JNIEnv *env, jstring codecName);

void logError(const char *functionName, int errorNumber);

#endif
