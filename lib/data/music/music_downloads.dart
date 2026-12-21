import 'dart:io';

import '../../models/music/music_track.dart';
import '../../services/music/music_service.dart';
import '../downloads/downloads.dart';
import 'yt_audio.dart';

abstract final class MusicDownloads {
  static bool _wired = false;

  static void ensureWired() {
    if (_wired) return;
    _wired = true;
    Downloads.resolveMusic = _resolveForDownload;
  }

  static Future<({String url, Map<String, String> headers})?> _resolveForDownload(DownloadItem d) async {
    final track = trackOf(d);
    try {
      final direct = await YtAudio.instance.find(track.id, fresh: true);
      if (direct != null && direct.url.isNotEmpty) {
        return (
          url: direct.url,
          headers: direct.userAgent == null ? const <String, String>{} : {'User-Agent': direct.userAgent!},
        );
      }
    } catch (_) {}

    final stream = await MusicService.instance.getAudioStream(track, fresh: true);
    if (stream != null && stream.url.isNotEmpty) {
      return (
        url: stream.url,
        headers: stream.userAgent == null ? const <String, String>{} : {'User-Agent': stream.userAgent!},
      );
    }
    if (track.previewUrl != null && track.previewUrl!.isNotEmpty) {
      return (url: track.previewUrl!, headers: const <String, String>{});
    }
    return null;
  }

  static MusicTrack trackOf(DownloadItem d) {
    final raw = d.meta['track'];
    if (raw is Map) {
      try {
        final parsed = MusicTrack.fromJson(Map<String, dynamic>.from(raw));
        if (parsed.id.isNotEmpty) return parsed;
      } catch (_) {}
    }
    return MusicTrack(
      id: d.url,
      title: d.title,
      artist: d.detail,
      album: '',
      coverUrl: d.poster ?? '',
      durationSeconds: d.durationMs > 0 ? d.durationMs ~/ 1000 : 0,
    );
  }

  static DownloadItem? itemFor(String trackId) =>
      Downloads.instance.items.where((d) => d.kind == DownloadKind.music && d.url == trackId).firstOrNull;

  static bool isDownloaded(String trackId) =>
      Downloads.instance.savedMusic(trackId) != null;

  static Future<String?> localPathFor(String trackId) async {
    ensureWired();
    try {
      await Downloads.instance.initialize();
      final saved = Downloads.instance.savedMusic(trackId);
      if (saved != null && await File(saved.path).exists()) return saved.path;
    } catch (_) {}
    return null;
  }

  static DownloadRequest _requestFor(MusicTrack t) => DownloadRequest(
    title: t.title,
    detail: t.artist,
    poster: t.coverUrl.isNotEmpty ? t.coverUrl : null,
    kind: DownloadKind.music,
    url: t.id,
    extension: YtAudio.wantsAac ? 'm4a' : 'webm',
    meta: {'track': t.toJson()},
  );

  static Future<DownloadItem> downloadTrack(MusicTrack track) {
    ensureWired();
    return Downloads.instance.add(_requestFor(track));
  }

  static Future<int> downloadTracks(List<MusicTrack> tracks) {
    ensureWired();
    return Downloads.instance.addAll([for (final t in tracks) _requestFor(t)]);
  }

  static Future<void> removeTrack(String trackId) async {
    final item = itemFor(trackId);
    if (item != null) await Downloads.instance.remove(item);
  }
}
