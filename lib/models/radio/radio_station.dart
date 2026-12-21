import 'dart:convert';

class RadioStation {
  const RadioStation({
    required this.id,
    required this.name,
    required this.streamUrl,
    this.playlistUrl,
    this.logoUrl,
    this.genre = '',
    this.tags = const [],
    this.country = '',
    this.countryCode = '',
    this.codec = '',
    this.bitrate = 0,
    this.votes = 0,
    this.listeners = 0,
    this.homepage,
    this.nowPlaying,
    this.description,
    this.source = 'radiobrowser',
    this.stationUuid,
  });

  final String id;
  final String name;
  final String streamUrl;
  final String? playlistUrl;
  final String? logoUrl;
  final String genre;
  final List<String> tags;
  final String country;
  final String countryCode;
  final String codec;
  final int bitrate;
  final int votes;
  final int listeners;
  final String? homepage;
  final String? nowPlaying;
  final String? description;
  final String source;
  final String? stationUuid;

  bool get isSomaFm => source == 'somafm';
  bool get isCustom => source == 'custom';

  String get displayArt => logoUrl ?? '';

  String get subtitle {
    final parts = <String>[];
    if (genre.trim().isNotEmpty) {
      parts.add(genre.trim());
    } else if (tags.isNotEmpty) {
      parts.add(tags.take(2).join(' · '));
    }
    if (codec.trim().isNotEmpty) {
      parts.add(bitrate > 0 ? '${codec.trim().toUpperCase()} ${bitrate}k' : codec.trim().toUpperCase());
    } else if (bitrate > 0) {
      parts.add('${bitrate}k');
    }
    if (countryCode.trim().isNotEmpty) {
      parts.add(countryCode.trim().toUpperCase());
    } else if (country.trim().isNotEmpty) {
      parts.add(country.trim());
    }
    if (parts.isEmpty) return isCustom ? 'Custom Stream' : 'Live Radio';
    return parts.join(' · ');
  }

  String get artistLine {
    final np = nowPlaying?.trim();
    if (np != null && np.isNotEmpty) return np;
    return subtitle;
  }

  RadioStation copyWith({
    String? id,
    String? name,
    String? streamUrl,
    String? playlistUrl,
    String? logoUrl,
    String? genre,
    List<String>? tags,
    String? country,
    String? countryCode,
    String? codec,
    int? bitrate,
    int? votes,
    int? listeners,
    String? homepage,
    String? nowPlaying,
    String? description,
    String? source,
    String? stationUuid,
    bool clearNowPlaying = false,
  }) =>
      RadioStation(
        id: id ?? this.id,
        name: name ?? this.name,
        streamUrl: streamUrl ?? this.streamUrl,
        playlistUrl: playlistUrl ?? this.playlistUrl,
        logoUrl: logoUrl ?? this.logoUrl,
        genre: genre ?? this.genre,
        tags: tags ?? this.tags,
        country: country ?? this.country,
        countryCode: countryCode ?? this.countryCode,
        codec: codec ?? this.codec,
        bitrate: bitrate ?? this.bitrate,
        votes: votes ?? this.votes,
        listeners: listeners ?? this.listeners,
        homepage: homepage ?? this.homepage,
        nowPlaying: clearNowPlaying ? null : (nowPlaying ?? this.nowPlaying),
        description: description ?? this.description,
        source: source ?? this.source,
        stationUuid: stationUuid ?? this.stationUuid,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'streamUrl': streamUrl,
        if (playlistUrl != null) 'playlistUrl': playlistUrl,
        if (logoUrl != null) 'logoUrl': logoUrl,
        if (genre.isNotEmpty) 'genre': genre,
        if (tags.isNotEmpty) 'tags': tags,
        if (country.isNotEmpty) 'country': country,
        if (countryCode.isNotEmpty) 'countryCode': countryCode,
        if (codec.isNotEmpty) 'codec': codec,
        if (bitrate > 0) 'bitrate': bitrate,
        if (votes > 0) 'votes': votes,
        if (listeners > 0) 'listeners': listeners,
        if (homepage != null) 'homepage': homepage,
        if (nowPlaying != null) 'nowPlaying': nowPlaying,
        if (description != null) 'description': description,
        'source': source,
        if (stationUuid != null) 'stationUuid': stationUuid,
      };

  factory RadioStation.fromJson(Map<String, dynamic> j) {
    final rawTags = j['tags'];
    final tags = rawTags is List
        ? [for (final t in rawTags) if ('$t'.trim().isNotEmpty) '$t'.trim()]
        : const <String>[];
    return RadioStation(
      id: '${j['id'] ?? ''}',
      name: '${j['name'] ?? 'Unknown Station'}',
      streamUrl: '${j['streamUrl'] ?? ''}',
      playlistUrl: _optStr(j['playlistUrl']),
      logoUrl: _optStr(j['logoUrl']),
      genre: '${j['genre'] ?? ''}',
      tags: tags,
      country: '${j['country'] ?? ''}',
      countryCode: '${j['countryCode'] ?? ''}',
      codec: '${j['codec'] ?? ''}',
      bitrate: (j['bitrate'] as num?)?.toInt() ?? 0,
      votes: (j['votes'] as num?)?.toInt() ?? 0,
      listeners: (j['listeners'] as num?)?.toInt() ?? 0,
      homepage: _optStr(j['homepage']),
      nowPlaying: _optStr(j['nowPlaying']),
      description: _optStr(j['description']),
      source: '${j['source'] ?? 'radiobrowser'}',
      stationUuid: _optStr(j['stationUuid']),
    );
  }

  static String? _optStr(Object? v) {
    if (v == null) return null;
    final s = '$v'.trim();
    return s.isEmpty || s == 'null' ? null : s;
  }

  factory RadioStation.custom({
    required String name,
    required String streamUrl,
    String genre = '',
    String? logoUrl,
  }) {
    final cleanUrl = streamUrl.trim();
    final hash = base64Url.encode(utf8.encode(cleanUrl)).replaceAll('=', '');
    final shortId = hash.length > 24 ? hash.substring(0, 24) : hash;
    return RadioStation(
      id: 'custom:$shortId',
      name: name.trim().isEmpty ? 'Custom Radio' : name.trim(),
      streamUrl: cleanUrl,
      logoUrl: logoUrl?.trim().isEmpty ?? true ? null : logoUrl!.trim(),
      genre: genre.trim(),
      source: 'custom',
    );
  }

  @override
  bool operator ==(Object other) => other is RadioStation && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
