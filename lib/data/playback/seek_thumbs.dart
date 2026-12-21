import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

@immutable
class SeekThumbCue {
  const SeekThumbCue({required this.start, required this.end, required this.imageUrl, this.crop});
  final Duration start;
  final Duration end;
  final String imageUrl;
  final Rect? crop;
}

class SeekThumbTrack {
  SeekThumbTrack._(this.cues, this.headers);

  final List<SeekThumbCue> cues;
  final Map<String, String> headers;
  final _images = <String, ui.Image>{};
  final _inflight = <String, Future<ui.Image?>>{};
  bool _disposed = false;

  static Future<SeekThumbTrack?> load(String vttUrl, {Map<String, String> headers = const {}}) async {
    final base = Uri.tryParse(vttUrl);
    if (base == null || !(base.isScheme('http') || base.isScheme('https'))) return null;
    try {
      final res = await http.get(base, headers: headers).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final cues = parseVtt(res.body, base);
      return cues.isEmpty ? null : SeekThumbTrack._(cues, headers);
    } catch (_) {
      return null;
    }
  }

  static List<SeekThumbCue> parseVtt(String text, Uri base) {
    final cues = <SeekThumbCue>[];
    final lines = text.replaceAll('\r\n', '\n').split('\n');
    Duration? start;
    Duration? end;
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) {
        start = end = null;
        continue;
      }
      if (line.contains('-->')) {
        final parts = line.split('-->');
        if (parts.length >= 2) {
          start = _parseTime(parts[0].trim());
          end = _parseTime(parts[1].trim().split(RegExp(r'\s+')).first);
        }
        continue;
      }
      if (start == null || end == null) continue;
      if (line.startsWith('WEBVTT') || line.startsWith('NOTE')) continue;
      final hash = line.indexOf('#');
      final rawPath = (hash < 0 ? line : line.substring(0, hash)).trim();
      if (rawPath.isEmpty) continue;
      Rect? crop;
      if (hash >= 0) {
        final frag = line.substring(hash + 1);
        final m = RegExp(r'xywh=(\d+),(\d+),(\d+),(\d+)').firstMatch(frag);
        if (m != null) {
          crop = Rect.fromLTWH(
            double.parse(m.group(1)!),
            double.parse(m.group(2)!),
            double.parse(m.group(3)!),
            double.parse(m.group(4)!),
          );
        }
      }
      final imgUrl = base.resolve(rawPath).toString();
      cues.add(SeekThumbCue(start: start, end: end, imageUrl: imgUrl, crop: crop));
      start = end = null;
    }
    cues.sort((a, b) => a.start.compareTo(b.start));
    return cues;
  }

  static Duration? _parseTime(String s) {
    final m = RegExp(r'^(?:(\d+):)?(\d{1,2}):(\d{1,2})(?:[.,](\d{1,3}))?$').firstMatch(s);
    if (m == null) return null;
    final h = int.tryParse(m.group(1) ?? '') ?? 0;
    final min = int.tryParse(m.group(2) ?? '') ?? 0;
    final sec = int.tryParse(m.group(3) ?? '') ?? 0;
    final msRaw = (m.group(4) ?? '0').padRight(3, '0');
    final ms = int.tryParse(msRaw) ?? 0;
    return Duration(hours: h, minutes: min, seconds: sec, milliseconds: ms);
  }

  SeekThumbCue? at(Duration t) {
    if (cues.isEmpty) return null;
    var lo = 0, hi = cues.length - 1;
    SeekThumbCue? match;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final c = cues[mid];
      if (t < c.start) {
        hi = mid - 1;
      } else if (t >= c.end) {
        lo = mid + 1;
      } else {
        return c;
      }
      if (c.start <= t) match = c;
    }
    return match;
  }

  ui.Image? cachedImage(String url) => _images[url];

  Future<ui.Image?> loadImage(String url) {
    if (_disposed) return Future.value(null);
    final hit = _images[url];
    if (hit != null) return Future.value(hit);
    return _inflight[url] ??= () async {
      try {
        final res = await http.get(Uri.parse(url), headers: headers).timeout(const Duration(seconds: 10));
        if (_disposed || res.statusCode != 200 || res.bodyBytes.isEmpty) return null;
        final codec = await ui.instantiateImageCodec(Uint8List.fromList(res.bodyBytes));
        final frame = await codec.getNextFrame();
        codec.dispose();
        if (_disposed) {
          frame.image.dispose();
          return null;
        }
        _images[url] = frame.image;
        return frame.image;
      } catch (_) {
        return null;
      } finally {
        unawaited(_inflight.remove(url));
      }
    }();
  }

  void dispose() {
    _disposed = true;
    for (final img in _images.values) {
      img.dispose();
    }
    _images.clear();
    _inflight.clear();
  }
}

class SeekThumbPainter extends CustomPainter {
  const SeekThumbPainter({required this.image, this.crop});
  final ui.Image image;
  final Rect? crop;

  @override
  void paint(Canvas canvas, Size size) {
    final src = crop ?? Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    final dst = Rect.fromLTWH(0, 0, size.width, size.height);
    canvas.drawImageRect(image, src, dst, Paint()..filterQuality = FilterQuality.medium);
  }

  @override
  bool shouldRepaint(covariant SeekThumbPainter old) => old.image != image || old.crop != crop;
}
