import '../utils/language_codes.dart';
import 'media_server_user_profile.dart';

enum AccountPreferenceKey {
  preferredAudioLanguage(AccountPreferenceValueKind.languageCode),

  autoSelectAudio(AccountPreferenceValueKind.boolean),

  preferredSubtitleLanguage(AccountPreferenceValueKind.languageCode),

  subtitleMode(AccountPreferenceValueKind.subtitleMode),

  rememberAudioSelections(AccountPreferenceValueKind.boolean),

  rememberSubtitleSelections(AccountPreferenceValueKind.boolean),

  autoPlayNextEpisode(AccountPreferenceValueKind.boolean),

  displayMissingEpisodes(AccountPreferenceValueKind.boolean),

  hidePlayedInLatest(AccountPreferenceValueKind.boolean),

  displayCollectionsView(AccountPreferenceValueKind.boolean),

  watchedIndicator(AccountPreferenceValueKind.watchedIndicator),

  mediaReviewsVisibility(AccountPreferenceValueKind.mediaReviewsVisibility),

  subtitleAccessibility(AccountPreferenceValueKind.subtitleAccessibility),

  forcedSubtitles(AccountPreferenceValueKind.forcedSubtitles),

  rewatchingInNextUp(AccountPreferenceValueKind.boolean);

  const AccountPreferenceKey(this.valueKind);

  final AccountPreferenceValueKind valueKind;

  bool get appliedByServer => switch (this) {
    AccountPreferenceKey.preferredAudioLanguage ||
    AccountPreferenceKey.autoSelectAudio ||
    AccountPreferenceKey.preferredSubtitleLanguage ||
    AccountPreferenceKey.subtitleMode ||
    AccountPreferenceKey.displayMissingEpisodes ||
    AccountPreferenceKey.hidePlayedInLatest ||
    AccountPreferenceKey.displayCollectionsView => true,
    AccountPreferenceKey.rememberAudioSelections ||
    AccountPreferenceKey.rememberSubtitleSelections ||
    AccountPreferenceKey.autoPlayNextEpisode ||
    AccountPreferenceKey.watchedIndicator ||
    AccountPreferenceKey.mediaReviewsVisibility ||
    AccountPreferenceKey.subtitleAccessibility ||
    AccountPreferenceKey.forcedSubtitles ||
    AccountPreferenceKey.rewatchingInNextUp => false,
  };
}

enum AccountPreferenceValueKind {
  boolean,

  languageCode,
  subtitleMode,
  watchedIndicator,
  mediaReviewsVisibility,
  subtitleAccessibility,
  forcedSubtitles,
}

enum WatchedIndicatorScope {
  none(0),
  moviesAndShows(1),
  movies(2),
  shows(3);

  const WatchedIndicatorScope(this.plexValue);
  final int plexValue;

  static WatchedIndicatorScope? fromPlexValue(int? value) =>
      value == null ? null : WatchedIndicatorScope.values.where((v) => v.plexValue == value).firstOrNull;
}

enum MediaReviewsVisibility {
  usersAndCritics(0),
  usersOnly(1),
  criticsOnly(2),
  nobody(3);

  const MediaReviewsVisibility(this.plexValue);
  final int plexValue;

  static MediaReviewsVisibility? fromPlexValue(int? value) =>
      value == null ? null : MediaReviewsVisibility.values.where((v) => v.plexValue == value).firstOrNull;
}

enum SubtitleAccessibilityPreference {
  preferNonSdh(0),
  preferSdh(1),
  onlySdh(2),
  onlyNonSdh(3);

  const SubtitleAccessibilityPreference(this.plexValue);
  final int plexValue;

  static SubtitleAccessibilityPreference? fromPlexValue(int? value) =>
      value == null ? null : SubtitleAccessibilityPreference.values.where((v) => v.plexValue == value).firstOrNull;
}

enum ForcedSubtitlePreference {
  preferNonForced(0),
  preferForced(1),
  onlyForced(2),
  onlyNonForced(3);

  const ForcedSubtitlePreference(this.plexValue);
  final int plexValue;

  static ForcedSubtitlePreference? fromPlexValue(int? value) =>
      value == null ? null : ForcedSubtitlePreference.values.where((v) => v.plexValue == value).firstOrNull;
}

class AccountPreferences implements MediaServerUserProfile {
  const AccountPreferences({
    this.preferredAudioLanguage,
    this.selectAudioByLanguage,
    this.preferredSubtitleLanguage,
    this.subtitlePlaybackMode,
    this.rememberAudioSelections,
    this.rememberSubtitleSelections,
    this.autoPlayNextEpisode,
    this.displayMissingEpisodes,
    this.hidePlayedInLatest,
    this.displayCollectionsView,
    this.watchedIndicator,
    this.mediaReviewsVisibility,
    this.subtitleAccessibility,
    this.forcedSubtitles,
    this.rewatchingInNextUp,
  });

  static const empty = AccountPreferences();

  final String? preferredAudioLanguage;
  final bool? selectAudioByLanguage;
  final String? preferredSubtitleLanguage;
  final SubtitlePlaybackMode? subtitlePlaybackMode;
  final bool? rememberAudioSelections;
  final bool? rememberSubtitleSelections;
  final bool? autoPlayNextEpisode;
  final bool? displayMissingEpisodes;
  final bool? hidePlayedInLatest;
  final bool? displayCollectionsView;
  final WatchedIndicatorScope? watchedIndicator;
  final MediaReviewsVisibility? mediaReviewsVisibility;
  final SubtitleAccessibilityPreference? subtitleAccessibility;
  final ForcedSubtitlePreference? forcedSubtitles;
  final bool? rewatchingInNextUp;

  String? get preferredAudioLanguageCode1 => _code1(preferredAudioLanguage);

  String? get preferredSubtitleLanguageCode1 => _code1(preferredSubtitleLanguage);

  static String? _code1(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    return LanguageCodes.getIso6391Code(raw) ?? raw;
  }

  Object? operator [](AccountPreferenceKey key) => switch (key) {
    AccountPreferenceKey.preferredAudioLanguage => preferredAudioLanguageCode1,
    AccountPreferenceKey.autoSelectAudio => selectAudioByLanguage,
    AccountPreferenceKey.preferredSubtitleLanguage => preferredSubtitleLanguageCode1,
    AccountPreferenceKey.subtitleMode => subtitlePlaybackMode,
    AccountPreferenceKey.rememberAudioSelections => rememberAudioSelections,
    AccountPreferenceKey.rememberSubtitleSelections => rememberSubtitleSelections,
    AccountPreferenceKey.autoPlayNextEpisode => autoPlayNextEpisode,
    AccountPreferenceKey.displayMissingEpisodes => displayMissingEpisodes,
    AccountPreferenceKey.hidePlayedInLatest => hidePlayedInLatest,
    AccountPreferenceKey.displayCollectionsView => displayCollectionsView,
    AccountPreferenceKey.watchedIndicator => watchedIndicator,
    AccountPreferenceKey.mediaReviewsVisibility => mediaReviewsVisibility,
    AccountPreferenceKey.subtitleAccessibility => subtitleAccessibility,
    AccountPreferenceKey.forcedSubtitles => forcedSubtitles,
    AccountPreferenceKey.rewatchingInNextUp => rewatchingInNextUp,
  };


  @override
  bool get autoSelectAudio => selectAudioByLanguage ?? true;

  @override
  String? get defaultAudioLanguage => preferredAudioLanguage;

  @override
  String? get defaultSubtitleLanguage => preferredSubtitleLanguage;

  @override
  SubtitlePlaybackMode? get subtitleMode => subtitlePlaybackMode;
}

class AccountPreferencesPatch {
  AccountPreferencesPatch(Map<AccountPreferenceKey, Object?> values)
    : _values = Map.unmodifiable({for (final entry in values.entries) entry.key: _checked(entry.key, entry.value)});

  AccountPreferencesPatch.of(AccountPreferenceKey key, Object? value) : this({key: value});

  final Map<AccountPreferenceKey, Object?> _values;

  Map<AccountPreferenceKey, Object?> get values => _values;

  Iterable<AccountPreferenceKey> get keys => _values.keys;

  bool get isEmpty => _values.isEmpty;

  bool get isNotEmpty => _values.isNotEmpty;

  bool contains(AccountPreferenceKey key) => _values.containsKey(key);

  Object? operator [](AccountPreferenceKey key) => _values[key];

  bool? boolAt(AccountPreferenceKey key) => _values[key] as bool?;

  String? languageAt(AccountPreferenceKey key) => _values[key] as String?;

  AccountPreferencesPatch merge(AccountPreferencesPatch other) =>
      AccountPreferencesPatch({..._values, ...other._values});

  static Object? _checked(AccountPreferenceKey key, Object? value) {
    final ok = switch (key.valueKind) {
      AccountPreferenceValueKind.boolean => value is bool,
      AccountPreferenceValueKind.languageCode => value == null || value is String,
      AccountPreferenceValueKind.subtitleMode => value is SubtitlePlaybackMode,
      AccountPreferenceValueKind.watchedIndicator => value is WatchedIndicatorScope,
      AccountPreferenceValueKind.mediaReviewsVisibility => value is MediaReviewsVisibility,
      AccountPreferenceValueKind.subtitleAccessibility => value is SubtitleAccessibilityPreference,
      AccountPreferenceValueKind.forcedSubtitles => value is ForcedSubtitlePreference,
    };
    if (!ok) {
      throw ArgumentError('Invalid value for account preference ${key.name}');
    }
    return value;
  }

  @override
  String toString() => 'AccountPreferencesPatch(${_values.keys.map((k) => k.name).join(',')})';
}

class AccountPreferencesCapabilities {
  const AccountPreferencesCapabilities({required this.supportedKeys, required this.subtitleModes});

  static const jellyfin = AccountPreferencesCapabilities(
    supportedKeys: {
      AccountPreferenceKey.preferredAudioLanguage,
      AccountPreferenceKey.autoSelectAudio,
      AccountPreferenceKey.preferredSubtitleLanguage,
      AccountPreferenceKey.subtitleMode,
      AccountPreferenceKey.rememberAudioSelections,
      AccountPreferenceKey.rememberSubtitleSelections,
      AccountPreferenceKey.displayMissingEpisodes,
      AccountPreferenceKey.hidePlayedInLatest,
      AccountPreferenceKey.displayCollectionsView,
      AccountPreferenceKey.rewatchingInNextUp,
    },
    subtitleModes: _mediaBrowserSubtitleModes,
  );

  static const emby = AccountPreferencesCapabilities(
    supportedKeys: {
      AccountPreferenceKey.preferredAudioLanguage,
      AccountPreferenceKey.autoSelectAudio,
      AccountPreferenceKey.preferredSubtitleLanguage,
      AccountPreferenceKey.subtitleMode,
      AccountPreferenceKey.displayMissingEpisodes,
      AccountPreferenceKey.hidePlayedInLatest,
      AccountPreferenceKey.displayCollectionsView,
    },
    subtitleModes: _mediaBrowserSubtitleModes,
  );

  static const _mediaBrowserSubtitleModes = {
    SubtitlePlaybackMode.defaultMode,
    SubtitlePlaybackMode.always,
    SubtitlePlaybackMode.onlyForced,
    SubtitlePlaybackMode.none,
    SubtitlePlaybackMode.smart,
  };

  static const plex = AccountPreferencesCapabilities(
    supportedKeys: {
      AccountPreferenceKey.preferredAudioLanguage,
      AccountPreferenceKey.autoSelectAudio,
      AccountPreferenceKey.preferredSubtitleLanguage,
      AccountPreferenceKey.subtitleMode,
      AccountPreferenceKey.watchedIndicator,
      AccountPreferenceKey.mediaReviewsVisibility,
      AccountPreferenceKey.subtitleAccessibility,
      AccountPreferenceKey.forcedSubtitles,
    },
    subtitleModes: {SubtitlePlaybackMode.none, SubtitlePlaybackMode.smart, SubtitlePlaybackMode.always},
  );

  static const unsupported = AccountPreferencesCapabilities(supportedKeys: {}, subtitleModes: {});

  final Set<AccountPreferenceKey> supportedKeys;

  final Set<SubtitlePlaybackMode> subtitleModes;

  bool supports(AccountPreferenceKey key) => supportedKeys.contains(key);

  void validate(AccountPreferencesPatch patch) {
    for (final key in patch.keys) {
      if (!supports(key)) throw UnsupportedError('Unsupported account preference ${key.name}');
      if (key == AccountPreferenceKey.subtitleMode && !subtitleModes.contains(patch[key])) {
        throw ArgumentError('Unsupported subtitle mode for this account');
      }
    }
  }

  bool get isEmpty => supportedKeys.isEmpty;
}
