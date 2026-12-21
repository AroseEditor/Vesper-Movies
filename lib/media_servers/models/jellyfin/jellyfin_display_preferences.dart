import '../../utils/json_utils.dart';

class JellyfinDisplayPreferences {
  const JellyfinDisplayPreferences._();

  static const displayPreferencesId = 'usersettings';

  static const client = 'Vesper Movies';

  static const rewatchingInNextUpKey = 'enableRewatchingInNextUp';

  static bool? readRewatchingInNextUp(Object? dto) {
    final customPrefs = _customPrefs(dto);
    if (customPrefs == null) return null;
    final raw = customPrefs[rewatchingInNextUpKey];
    if (raw == null) return null;
    return flexibleBoolNullable(raw);
  }

  static Map<String, dynamic> mergeRewatchingInNextUp(Object? dto, bool value) {
    if (dto is! Map<String, dynamic>) {
      throw const FormatException('MediaBrowser DisplayPreferences response is not an object');
    }
    final merged = Map<String, dynamic>.from(dto);
    final customPrefs = Map<String, dynamic>.from(_customPrefs(dto) ?? const {});
    customPrefs[rewatchingInNextUpKey] = value.toString();
    merged['CustomPrefs'] = customPrefs;
    return merged;
  }

  static Map<String, dynamic>? _customPrefs(Object? dto) {
    if (dto is! Map<String, dynamic>) return null;
    final customPrefs = dto['CustomPrefs'];
    return customPrefs is Map<String, dynamic> ? customPrefs : null;
  }
}
