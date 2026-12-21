
import 'package:flutter/foundation.dart';

import '../../core/layout.dart' show isDesktopNative;
import 'discord_activity.dart';

export 'discord_activity.dart' show NowWatching, NowChannel, NowReading, discordImage;

class PresenceSlot<T extends Object> extends ChangeNotifier {
  final _by = <Object, T>{};

  T? get value => _by.isEmpty ? null : _by.values.last;

  void show(Object owner, T v) {
    _by.remove(owner);
    _by[owner] = v;
    notifyListeners();
  }

  void hide(Object owner) {
    if (_by.remove(owner) == null) return;
    notifyListeners();
  }

  void clear() {
    if (_by.isEmpty) return;
    _by.clear();
    notifyListeners();
  }
}

abstract final class DiscordStatus {
  static bool get here => debugHere ?? isDesktopNative;

  @visibleForTesting
  static bool? debugHere;

  static final section = ValueNotifier<String>('home');

  static final inSettings = ValueNotifier<bool>(false);

  static final video = PresenceSlot<NowWatching>();
  static final channel = PresenceSlot<NowChannel>();
  static final reading = PresenceSlot<NowReading>();

  static final Listenable changes = Listenable.merge([section, inSettings, video, channel, reading]);
}
