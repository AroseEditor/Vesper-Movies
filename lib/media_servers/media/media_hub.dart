import 'media_item.dart';

class MediaHub {
  final String id;

  final String? identifier;

  final String title;

  final String type;

  final List<MediaItem> items;

  final int size;

  final bool more;

  final String? libraryId;

  final String? serverId;
  final String? serverName;

  const MediaHub({
    required this.id,
    required this.title,
    required this.type,
    required this.items,
    this.identifier,
    this.size = 0,
    this.more = false,
    this.libraryId,
    this.serverId,
    this.serverName,
  });

  bool get isContinueWatchingHub => _anySemanticKey(_isContinueWatchingKey);

  bool get usesContinueWatchingAction => isContinueWatchingHub || _anySemanticKey(_usesContinueWatchingActionKey);

  bool _anySemanticKey(bool Function(String key) matches) {
    if (matches(id)) return true;
    final hubIdentifier = identifier;
    return hubIdentifier != null && matches(hubIdentifier);
  }

  MediaHub copyWith({List<MediaItem>? items, int? size}) {
    return MediaHub(
      id: id,
      identifier: identifier,
      title: title,
      type: type,
      items: items ?? this.items,
      size: size ?? this.size,
      more: more,
      libraryId: libraryId,
      serverId: serverId,
      serverName: serverName,
    );
  }
}

final Map<String, bool> _continueWatchingKeys = <String, bool>{};
final Map<String, bool> _continueWatchingActionKeys = <String, bool>{};
final RegExp _hubKeySeparators = RegExp(r'[^a-z0-9]+');

bool _isContinueWatchingKey(String rawKey) => _continueWatchingKeys.putIfAbsent(rawKey, () {
  final compactKey = _compactHubKey(rawKey);
  if (compactKey == 'continuewatching') return true;

  final tokens = _hubKeyTokens(rawKey);
  return tokens.contains('inprogress') || _hasTailToken(tokens, 'continue');
});

bool _usesContinueWatchingActionKey(String rawKey) => _continueWatchingActionKeys.putIfAbsent(rawKey, () {
  final tokens = _hubKeyTokens(rawKey);
  return _hasTailToken(tokens, 'nextup') || tokens.contains('ondeck');
});

List<String> _hubKeyTokens(String rawKey) {
  return rawKey.toLowerCase().split(_hubKeySeparators).where((part) => part.isNotEmpty).toList(growable: false);
}

String _compactHubKey(String rawKey) => rawKey.toLowerCase().replaceAll(_hubKeySeparators, '');

bool _hasTailToken(List<String> tokens, String token) => tokens.isNotEmpty && tokens.last == token;

({int index, MediaItem? displaced}) followFocus(
  List<MediaItem> items, {
  required MediaItem? focused,
  required MediaItem? displaced,
}) {
  if (displaced != null) {
    final index = _followItemIndex(items, displaced);
    if (index != -1) return (index: index, displaced: null);
  }
  final index = focused == null ? -1 : _followItemIndex(items, focused);
  return (index: index, displaced: index == -1 ? displaced ?? focused : displaced);
}

int _followItemIndex(List<MediaItem> items, MediaItem previous) {
  final exactIndex = items.indexWhere((item) => item.globalKey == previous.globalKey);
  if (exactIndex != -1) return exactIndex;
  final seriesKey = previous.seriesGlobalKey;
  if (seriesKey == null) return -1;
  return items.indexWhere((item) => item.seriesGlobalKey == seriesKey);
}
