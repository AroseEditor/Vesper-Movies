import 'package:flutter/services.dart';

enum TransportCommand { play, pause, toggle }

TransportCommand? classifyTransportKey(LogicalKeyboardKey key) {
  if (key == LogicalKeyboardKey.mediaPlay) return TransportCommand.play;
  if (key == LogicalKeyboardKey.mediaPause) return TransportCommand.pause;
  if (key == LogicalKeyboardKey.mediaPlayPause) return TransportCommand.toggle;
  return null;
}

enum MediaSeekDirection { forward, backward }

MediaSeekDirection? classifyMediaSeekKey(LogicalKeyboardKey key) {
  if (key == LogicalKeyboardKey.mediaFastForward || key == LogicalKeyboardKey.mediaSkipForward) {
    return MediaSeekDirection.forward;
  }
  if (key == LogicalKeyboardKey.mediaRewind || key == LogicalKeyboardKey.mediaSkipBackward) {
    return MediaSeekDirection.backward;
  }
  return null;
}

MediaSeekDirection? classifyMediaTrackKey(LogicalKeyboardKey key) {
  if (key == LogicalKeyboardKey.mediaTrackNext) return MediaSeekDirection.forward;
  if (key == LogicalKeyboardKey.mediaTrackPrevious) return MediaSeekDirection.backward;
  return null;
}

MediaSeekDirection? classifyPlayerSkipKey(LogicalKeyboardKey key) =>
    classifyMediaSeekKey(key) ?? classifyMediaTrackKey(key);
