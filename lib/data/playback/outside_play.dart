
import 'dart:async';

import 'package:http/http.dart' as http;

import '../../screens/player/player_episodes.dart' show EpisodeStore;
import '../../screens/player/player_page.dart' show PlayerEpisode;
import 'intro_db.dart' show Segment;
import '../net.dart';
import '../sources/sources.dart' show StreamSource;
import 'stream_proxy.dart';
import '../subtitles/subtitles.dart' as sub;
import '../catalog/tmdb.dart' show Media;

class ServerStream {
  const ServerStream({required this.source, this.resumeAt, this.subtitles = const [], this.segments, this.moreSubtitles});
  final StreamSource source;
  final Duration? resumeAt;
  final List<sub.SubtitleTrack> subtitles;

  final Future<List<sub.SubtitleTrack>>? moreSubtitles;

  final Future<List<Segment>>? segments;
}

abstract class OutsidePlayback {
  Media get media;

  PlayerEpisode? get episode;

  EpisodeStore? get episodes;

  String get label;

  String get note;

  String? get logo;

  Future<ServerStream> open(PlayerEpisode? ep);

  void progress(Duration position, Duration duration, {required bool paused});

  Future<void> close();
}

const _browser = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

class DirectPlayback implements OutsidePlayback {
  DirectPlayback({
    required String title,
    required this.url,
    this.headers = const {},
    this.label = 'Link',
    this.note = 'A link you pasted',
    this.hls,
    this.resumeAt,
    this.onProgress,
    this.onClose,
    this.downloadable = true,
    this.subtitles = const [],
    this.lookup,
    String? poster,
    String? backdrop,
  }) : media = Media(id: url.hashCode & 0x3fffffff, title: title, isTv: false, posterPath: poster, backdropPath: backdrop);

  final String url;

  final Map<String, String> headers;

  final bool? hls;

  final Duration? resumeAt;

  final bool downloadable;

  final List<sub.SubtitleTrack> subtitles;

  final Map<String, Object?>? lookup;

  final void Function(Duration position, Duration duration)? onProgress;
  final FutureOr<void> Function()? onClose;

  @override
  final Media media;
  @override
  final String label;
  @override
  final String note;
  @override
  PlayerEpisode? get episode => null;
  @override
  EpisodeStore? get episodes => null;
  @override
  String? get logo => null;

  bool get isLocal => !url.startsWith('http://') && !url.startsWith('https://');

  @override
  Future<ServerStream> open(PlayerEpisode? ep) async {
    final isHls = !isLocal && (hls ?? await _isPlaylist());
    final sent = {
      if (!isLocal && !headers.keys.any((k) => k.toLowerCase() == 'user-agent')) 'User-Agent': _browser,
      ...headers,
    };
    if (isHls) StreamProxy.instance.useHeaders(url, sent, exact: true);
    String? pick(String key) => sent.entries.where((e) => e.key.toLowerCase() == key).firstOrNull?.value;
    return ServerStream(
      source: StreamSource(
        url: url,
        server: label,
        quality: '',
        referrer: pick('referer') ?? '',
        userAgent: pick('user-agent') ?? '',
        headers: isLocal ? const {} : sent,
        hls: isHls,
      ),
      resumeAt: resumeAt,
      subtitles: subtitles,
      moreSubtitles: _lookUp(),
    );
  }

  Future<List<sub.SubtitleTrack>>? _lookUp() {
    final l = lookup;
    final id = (l?['tmdb'] as num?)?.toInt();
    if (l == null || id == null) return null;
    return sub
        .fetchSubtitlesFor(id, tv: l['tv'] == true, season: (l['season'] as num?)?.toInt(), episode: (l['episode'] as num?)?.toInt())
        .catchError((Object _) => <sub.SubtitleTrack>[]);
  }

  Future<bool> _isPlaylist() async {
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
    if (path.endsWith('.m3u8') || path.endsWith('.m3u')) return true;
    if (RegExp(r'\.(mp4|mkv|webm|avi|mov|m4v|ts|mpd|flv|wmv|mp3|m4a|flac)$').hasMatch(path)) return false;
    try {
      final rq = http.Request('GET', Uri.parse(url))
        ..headers.addAll({'User-Agent': _browser, ...headers, 'Range': 'bytes=0-511'});
      final res = await netClient.send(rq).timeout(const Duration(seconds: 8));
      final type = (res.headers['content-type'] ?? '').toLowerCase();
      final first = await res.stream.first.timeout(const Duration(seconds: 8), onTimeout: () => const <int>[]);
      if (type.contains('mpegurl')) return true;
      return String.fromCharCodes(first.take(16)).trimLeft().startsWith('#EXTM3U');
    } catch (_) {
      return false;
    }
  }

  @override
  void progress(Duration position, Duration duration, {required bool paused}) => onProgress?.call(position, duration);

  @override
  Future<void> close() async => await onClose?.call();
}

String titleOfLink(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return 'Link';
  final file = uri.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
  var name = Uri.decodeComponent(file).replaceAll(RegExp(r'\.(m3u8?|mp4|mkv|webm|avi|mov|m4v|ts|mpd)$', caseSensitive: false), '');
  name = name.replaceAll(RegExp(r'[._]+'), ' ').trim();
  if (name.length < 3 || RegExp(r'^(index|master|playlist|video|stream|manifest)$', caseSensitive: false).hasMatch(name)) {
    return uri.host.isEmpty ? 'Link' : uri.host.replaceFirst(RegExp(r'^www\.'), '');
  }
  return name;
}
