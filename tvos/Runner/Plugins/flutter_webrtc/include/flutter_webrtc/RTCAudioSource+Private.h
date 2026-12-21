#ifdef __cplusplus
#import "WebRTC/RTCAudioSource.h"
#include "media_stream_interface.h"

@interface RTCAudioSource ()

@property(nonatomic, readonly) rtc::scoped_refptr<webrtc::AudioSourceInterface> nativeAudioSource;

@end
#endif
