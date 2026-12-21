import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../models/music/music_track.dart';
import 'convertytmp3_client.dart';
import 'youtube_audio_extractor.dart';
import 'youtube_rate_limit_guard.dart';

class YoutubeStreamResolver {
  static final YoutubeStreamResolver instance = YoutubeStreamResolver._internal();
  YoutubeStreamResolver._internal();

  final Map<String, String> _cache = <String, String>{};
  final Map<String, ({String url, String userAgent, DateTime? expires})> _streamCache = {};

  static final _ytIdRe = RegExp(r'^[A-Za-z0-9_-]{11}$');

  static DateTime? _expiryOf(String url) {
    final uri = Uri.tryParse(url);
    final q = int.tryParse(uri?.queryParameters['expire'] ?? '');
    if (q != null) return DateTime.fromMillisecondsSinceEpoch(q * 1000);
    final p = RegExp(r'/expire/(\d+)(?:/|$)').firstMatch(uri?.path ?? '');
    final pe = p == null ? null : int.tryParse(p.group(1)!);
    return pe == null ? null : DateTime.fromMillisecondsSinceEpoch(pe * 1000);
  }

  static bool _isFreshEntry(({String url, String userAgent, DateTime? expires}) e) {
    final exp = e.expires;
    return exp == null || DateTime.now().isBefore(exp.subtract(const Duration(minutes: 2)));
  }

  Future<({String url, String? userAgent})?> resolveUrl(
    MusicTrack track, {
    bool verifyStream = false,
    bool fresh = false,
  }) async {
    YoutubeRateLimitGuard.throwIfLimited();

    final directId = _cache[track.id] ?? (_ytIdRe.hasMatch(track.id) ? track.id : null);
    if (fresh) {
      _streamCache.remove(track.id);
      if (directId != null) YoutubeAudioExtractor.instance.invalidate(directId);
    }

    final cached = _streamCache[track.id];
    if (cached != null) {
      if (_isFreshEntry(cached)) {
        return (url: cached.url, userAgent: cached.userAgent);
      }
      _streamCache.remove(track.id);
    }

    if (directId != null) {
      try {
        final res = await YoutubeAudioExtractor.instance
            .getAudioUrl(directId, verifyStream: verifyStream, fresh: fresh)
            .timeout(const Duration(seconds: 9), onTimeout: () => null);
        if (res != null) {
          _cache[track.id] = directId;
          _streamCache[track.id] = (url: res.url, userAgent: res.userAgent, expires: _expiryOf(res.url));
          return (url: res.url, userAgent: res.userAgent);
        }
      } catch (_) {
        _cache.remove(track.id);
      }
    }

    try {
      final res = await YoutubeRateLimitGuard.runLowRequest(
        () => YoutubeAudioExtractor.instance
            .extract(
              track.title,
              track.artist,
              targetDuration: track.durationSeconds > 0 ? Duration(seconds: track.durationSeconds) : null,
              verifyStream: verifyStream,
              fresh: fresh,
            )
            .timeout(const Duration(seconds: 12), onTimeout: () => null),
      );

      if (res != null) {
        _cache[track.id] = res.videoId;
        _streamCache[track.id] = (url: res.audioUrl, userAgent: res.userAgent, expires: _expiryOf(res.audioUrl));
        return (url: res.audioUrl, userAgent: res.userAgent);
      }
    } catch (e) {
      debugPrint('YoutubeAudioExtractor error for ${track.title}: $e');
    }

    final vidId = _cache[track.id] ?? (_ytIdRe.hasMatch(track.id) ? track.id : null);
    if (vidId != null) {
      try {
        final streamUrl = await Convertytmp3Client.getStreamUrl(vidId);
        if (streamUrl != null && streamUrl.isNotEmpty) {
          return (
            url: streamUrl,
            userAgent:
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36',
          );
        }
      } catch (e) {
        debugPrint('Convertytmp3 fallback error: $e');
      }
    }

    if (track.previewUrl != null && track.previewUrl!.isNotEmpty) {
      debugPrint('Falling back to Deezer preview for ${track.title}');
      return (
        url: track.previewUrl!,
        userAgent:
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
      );
    }

    return null;
  }
}
