import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file/memory.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import 'fake_net.dart';

class SceneImages extends FakeImages {
  final _files = MemoryFileSystem();
  final _made = <String, FileInfo>{};

  FileInfo _scene(String url) {
    seen.add(url);
    return _made[url] ??= () {
      final wide = url.contains('/w1280') || url.contains('/w780') || url.contains('/original') || url.contains('ytimg');
      final square = url.contains('music') || url.contains('/l') && url.endsWith('.jpg');
      final (w, h) = wide ? (640, 360) : (square ? (220, 220) : (260, 390));
      final file = _files.file('/${_made.length}.png')..writeAsBytesSync(scenePng(_seed(url), w, h));
      return FileInfo(file, FileSource.Cache, DateTime(2100), url);
    }();
  }

  static int _seed(String url) {
    final name = url.split('/').last;
    var h = 2166136261;
    for (final c in name.codeUnits) {
      h = ((h ^ c) * 16777619) & 0xFFFFFFFF;
    }
    return h;
  }

  @override
  Stream<FileResponse> getFileStream(String url, {String? key, Map<String, String>? headers, bool withProgress = false}) => Stream.value(_scene(url));

  @override
  Future<FileInfo> downloadFile(String url, {String? key, Map<String, String>? authHeaders, bool force = false}) async => _scene(url);

  @override
  Future<FileInfo?> getFileFromCache(String key, {bool ignoreMemCache = false}) async => _made[key];

  @override
  Future<FileInfo?> getFileFromMemory(String key) async => _made[key];
}

const _moods = [
  [0x0B1E3A, 0xE8763A, 0xFFD9A0, 0x120D16],
  [0x10243F, 0x5FA8C9, 0xF1FAFF, 0x0A1620],
  [0x2A0F2E, 0xD0476B, 0xFFC7A6, 0x15070F],
  [0x0C2A22, 0x8FBF6A, 0xFFF3B8, 0x07140F],
  [0x1A1A22, 0x8C8F99, 0xFFFFFF, 0x0A0A0D],
  [0x3B1408, 0xF0A030, 0xFFF0C0, 0x1A0904],
  [0x071A2E, 0x1F8A8A, 0xBFFFEA, 0x04100F],
  [0x24123F, 0x7C6AD6, 0xFFD6F2, 0x0D0718],
];

Uint8List scenePng(int seed, int w, int h) {
  final rnd = math.Random(seed);
  final mood = _moods[rnd.nextInt(_moods.length)];
  List<double> rgb(int c) => [(c >> 16 & 255) * 1.0, (c >> 8 & 255) * 1.0, (c & 255) * 1.0];
  final top = rgb(mood[0]), low = rgb(mood[1]), glow = rgb(mood[2]), land = rgb(mood[3]);
  final sunX = .25 + rnd.nextDouble() * .55, sunY = .28 + rnd.nextDouble() * .25, sunR = .04 + rnd.nextDouble() * .05;
  final ridges = [
    for (var i = 0; i < 3; i++)
      (base: .52 + i * .13, a: .05 + rnd.nextDouble() * .07, f: 2 + rnd.nextDouble() * 4, p: rnd.nextDouble() * 6.3, f2: 9 + rnd.nextDouble() * 9),
  ];
  final figure = .2 + rnd.nextDouble() * .6;
  final aspect = w / h;
  final raw = BytesBuilder(copy: false);
  final row = Uint8List(1 + w * 3);
  for (var y = 0; y < h; y++) {
    final v = y / h;
    for (var x = 0; x < w; x++) {
      final u = x / w;
      final sky = math.min(1.0, v / .62);
      var r = top[0] + (low[0] - top[0]) * sky * sky, g = top[1] + (low[1] - top[1]) * sky * sky, b = top[2] + (low[2] - top[2]) * sky * sky;
      final dx = (u - sunX) * aspect, dy = v - sunY, d = math.sqrt(dx * dx + dy * dy);
      final k = d < sunR ? 1.0 : math.exp(-(d - sunR) * 5) * .6;
      r += (glow[0] - r) * k;
      g += (glow[1] - g) * k;
      b += (glow[2] - b) * k;
      for (var i = 0; i < 3; i++) {
        final m = ridges[i];
        var line = m.base + math.sin(u * m.f + m.p) * m.a + math.sin(u * m.f2 + m.p) * m.a * .25;
        if (i == 2) {
          final fx = (u - figure).abs() * aspect;
          if (fx < .022) line = math.min(line, line - .2);
          final hx = (u - figure) * aspect, hy = v - (line - .03);
          if (fx >= .022 && hx * hx + hy * hy < .0005) line = v;
        }
        if (v >= line) {
          final depth = (i + 1) / 3;
          r = low[0] * .5 * (1 - depth) + land[0] * depth + k * 30 * (1 - depth);
          g = low[1] * .5 * (1 - depth) + land[1] * depth + k * 26 * (1 - depth);
          b = low[2] * .5 * (1 - depth) + land[2] * depth + k * 22 * (1 - depth);
        }
      }
      row[1 + x * 3] = r.clamp(0, 255).toInt();
      row[2 + x * 3] = g.clamp(0, 255).toInt();
      row[3 + x * 3] = b.clamp(0, 255).toInt();
    }
    raw.add(Uint8List.fromList(row));
  }
  final out = BytesBuilder()..add(const [137, 80, 78, 71, 13, 10, 26, 10]);
  void chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    final len = ByteData(4)..setUint32(0, data.length);
    final crc = ByteData(4)..setUint32(0, _crc(body));
    out
      ..add(len.buffer.asUint8List())
      ..add(body)
      ..add(crc.buffer.asUint8List());
  }

  final head = ByteData(13)
    ..setUint32(0, w)
    ..setUint32(4, h)
    ..setUint8(8, 8)
    ..setUint8(9, 2);
  chunk('IHDR', head.buffer.asUint8List());
  chunk('IDAT', ZLibEncoder(level: 1).convert(raw.takeBytes()));
  chunk('IEND', const []);
  return out.takeBytes();
}

final _table = [
  for (var n = 0; n < 256; n++)
    () {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
      return c;
    }(),
];

int _crc(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c = _table[(c ^ b) & 255] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}
