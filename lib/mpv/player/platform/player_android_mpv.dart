import '../player_native.dart';
import '../video_rect_support.dart';

class PlayerAndroidMpv extends PlayerNative with VideoRectSupport {
  PlayerAndroidMpv({super.hardwareDecoding});
}
