import 'package:json_annotation/json_annotation.dart';

import '../utils/json_utils.dart';
import 'media_grab_operation.dart';

part 'media_subscription.g.dart';

List<MediaSubscription> _parseSubscriptions(Object? raw) => parseFlexibleJsonList(raw, MediaSubscription.fromJson);

List<SubscriptionSetting> _parseSettings(Object? raw) => parseFlexibleJsonList(raw, SubscriptionSetting.fromJson);

List<MediaGrabOperation> _parseGrabOperations(Object? raw) => parseFlexibleJsonList(raw, MediaGrabOperation.fromJson);

Map<String, dynamic>? _mapFromJson(Object? raw) => firstFlexibleMap(raw);

Object? _readSubscriptionKey(Map json, String key) => (json['key'] ?? json['id'])?.toString();

@JsonSerializable(createToJson: false)
class SubscriptionTemplate {
  @JsonKey(name: 'MediaSubscription', fromJson: _parseSubscriptions)
  final List<MediaSubscription> subscriptions;

  const SubscriptionTemplate({this.subscriptions = const []});

  factory SubscriptionTemplate.fromJson(Map<String, dynamic> json) => _$SubscriptionTemplateFromJson(json);
}

@JsonSerializable(createToJson: false)
class MediaSubscription {
  static const int typeSeries = 2;
  static const int typeEpisode = 4;

  @JsonKey(defaultValue: '', readValue: _readSubscriptionKey)
  final String key;
  @JsonKey(fromJson: flexibleInt)
  final int? type;
  final String? provider;
  @JsonKey(fromJson: flexibleInt)
  final int? targetLibrarySectionID;
  @JsonKey(fromJson: flexibleInt)
  final int? targetSectionLocationID;
  final String? title;
  @JsonKey(fromJson: flexibleBoolNullable)
  final bool? selected;
  final String? parameters;
  @JsonKey(fromJson: flexibleInt)
  final int? createdAt;
  @JsonKey(fromJson: flexibleInt)
  final int? storageTotal;
  @JsonKey(fromJson: flexibleInt)
  final int? durationTotal;
  final String? airingsType;
  final String? librarySectionTitle;
  final String? locationPath;
  @JsonKey(name: 'Video', fromJson: _mapFromJson)
  final Map<String, dynamic>? video;
  @JsonKey(name: 'Directory', fromJson: _mapFromJson)
  final Map<String, dynamic>? directory;
  @JsonKey(name: 'Playlist', fromJson: _mapFromJson)
  final Map<String, dynamic>? playlist;
  @JsonKey(name: 'Setting', fromJson: _parseSettings)
  final List<SubscriptionSetting> settings;
  @JsonKey(name: 'MediaGrabOperation', fromJson: _parseGrabOperations)
  final List<MediaGrabOperation> grabOperations;

  const MediaSubscription({
    required this.key,
    this.type,
    this.provider,
    this.targetLibrarySectionID,
    this.targetSectionLocationID,
    this.title,
    this.selected,
    this.parameters,
    this.createdAt,
    this.storageTotal,
    this.durationTotal,
    this.airingsType,
    this.librarySectionTitle,
    this.locationPath,
    this.video,
    this.directory,
    this.playlist,
    this.settings = const [],
    this.grabOperations = const [],
  });

  Map<String, Object?> validatePrefs(Map<String, Object?> prefs) {
    for (final entry in prefs.entries) {
      final setting = settings.where((setting) => setting.id == entry.key).firstOrNull;
      if (setting == null || !setting.isEditable) throw UnsupportedError('Unsupported recording rule option');
      setting.validateValue(entry.value);
    }
    return Map.of(prefs);
  }

  factory MediaSubscription.fromJson(Map<String, dynamic> json) => _$MediaSubscriptionFromJson(json);
}

@JsonSerializable(createToJson: false)
class SubscriptionSetting {
  @JsonKey(defaultValue: '')
  final String id;
  final String? label;
  final String? summary;
  final String? type;
  @JsonKey(name: 'default')
  final Object? defaultValue;
  final Object? value;
  @JsonKey(fromJson: flexibleBool)
  final bool hidden;
  @JsonKey(fromJson: flexibleBool)
  final bool advanced;
  final String? group;
  final String? enumValues;
  @JsonKey(includeFromJson: false)
  final int? minimum;

  const SubscriptionSetting({
    required this.id,
    this.label,
    this.summary,
    this.type,
    this.defaultValue,
    this.value,
    this.hidden = false,
    this.advanced = false,
    this.group,
    this.enumValues,
    this.minimum,
  });

  factory SubscriptionSetting.fromJson(Map<String, dynamic> json) => _$SubscriptionSettingFromJson(json);

  bool get isEditable =>
      !hidden &&
      id.isNotEmpty &&
      (type == null || type == 'bool' || type == 'int' || type == 'string' || type == 'text');

  String get domainType => type == 'bool'
      ? 'boolean'
      : options.isNotEmpty
      ? 'string'
      : type == 'int'
      ? 'integer'
      : 'string';

  Object? domainValue(Object? raw) {
    if (raw == null) return null;
    if (domainType == 'boolean') {
      if (raw is bool) return raw;
      final booleanText = raw is String ? raw.toLowerCase() : raw;
      if (booleanText == 1 || booleanText == '1' || booleanText == 'true') return true;
      if (booleanText == 0 || booleanText == '0' || booleanText == 'false') return false;
      throw const FormatException('Invalid recording option boolean');
    }
    if (domainType == 'integer') {
      if (raw is int) return raw;
      if (raw is String) {
        final parsed = int.tryParse(raw);
        if (parsed != null) return parsed;
      }
      throw const FormatException('Invalid recording option integer');
    }
    if (raw is String) return raw;
    if (raw is bool || (raw is num && raw.isFinite)) return raw.toString();
    throw const FormatException('Invalid recording option scalar');
  }

  void validateValue(Object? value) {
    if (!isEditable) throw UnsupportedError('Unsupported recording rule option');
    final valid = switch (domainType) {
      'boolean' => value is bool,
      'integer' => value is int && (minimum == null || value >= minimum!),
      _ => value is String,
    };
    if (!valid) throw ArgumentError('Invalid recording rule option value');
    final choices = options;
    if (choices.isNotEmpty && !choices.any((option) => option.value == value.toString())) {
      throw ArgumentError('Invalid recording rule option choice');
    }
  }

  List<SubscriptionSettingOption> get options {
    final raw = enumValues;
    if (raw == null || raw.isEmpty) return const [];
    return raw.split('|').map((entry) {
      final separator = entry.indexOf(':');
      if (separator < 0) {
        return SubscriptionSettingOption(value: Uri.decodeComponent(entry), label: Uri.decodeComponent(entry));
      }
      return SubscriptionSettingOption(
        value: Uri.decodeComponent(entry.substring(0, separator)),
        label: Uri.decodeComponent(entry.substring(separator + 1)),
      );
    }).toList();
  }
}

class SubscriptionSettingOption {
  final String value;
  final String label;

  const SubscriptionSettingOption({required this.value, required this.label});
}

class MediaSubscriptionCreateRequest {
  final int? targetLibrarySectionID;
  final int? targetSectionLocationID;
  final int? type;
  final String? parameters;
  final Map<String, Object?> prefs;

  const MediaSubscriptionCreateRequest({
    this.targetLibrarySectionID,
    this.targetSectionLocationID,
    this.type,
    this.parameters,
    this.prefs = const {},
  });

  factory MediaSubscriptionCreateRequest.fromTemplate(
    MediaSubscription subscription, {
    int? targetLibrarySectionID,
    int? targetSectionLocationID,
    Map<String, Object?> prefs = const {},
  }) {
    final templatePrefs = <String, Object?>{
      for (final setting in subscription.settings)
        if (setting.id.isNotEmpty) setting.id: setting.value ?? setting.defaultValue,
    };
    final overridingSection =
        targetLibrarySectionID != null && targetLibrarySectionID != subscription.targetLibrarySectionID;
    return MediaSubscriptionCreateRequest(
      targetLibrarySectionID: targetLibrarySectionID ?? subscription.targetLibrarySectionID,
      targetSectionLocationID:
          targetSectionLocationID ?? (overridingSection ? null : subscription.targetSectionLocationID),
      type: subscription.type,
      parameters: subscription.parameters,
      prefs: {...templatePrefs, ...prefs},
    );
  }
}
