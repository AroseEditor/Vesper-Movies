#import "FlutterRTCDesktopCapturer.h"

@implementation FlutterWebRTCPlugin (DesktopCapturer)

- (void)getDisplayMedia:(NSDictionary*)constraints result:(FlutterResult)result {
  result([FlutterError errorWithCode:@"getDisplayMediaFailed" message:@"Not on Apple TV" details:nil]);
}

- (void)getDesktopSources:(NSDictionary*)argsMap result:(FlutterResult)result {
  result(@{@"sources" : @[]});
}

- (void)updateDesktopSources:(NSDictionary*)argsMap result:(FlutterResult)result {
  result(@{@"result" : @NO});
}

- (void)getDesktopSourceThumbnail:(NSDictionary*)argsMap result:(FlutterResult)result {
  result([FlutterError errorWithCode:@"getDesktopSourceThumbnailFailed" message:@"Not on Apple TV" details:nil]);
}

@end
