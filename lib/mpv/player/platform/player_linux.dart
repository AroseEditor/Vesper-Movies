import '../player_native.dart';
import '../video_rect_support.dart';

class PlayerLinux extends PlayerNative with VideoRectSupport {
  Future<int?> vyseTextureId() async {
    try {
      return await invoke<int>('vyseTextureId');
    } catch (_) {
      return null;
    }
  }
}
