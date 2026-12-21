
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

sealed class PictureFix {
  const PictureFix();

  List<(ui.Rect from, ui.Rect to)> tiles(int w, int h);
}

class GigaTiles extends PictureFix {
  const GigaTiles();

  @override
  List<(ui.Rect, ui.Rect)> tiles(int w, int h) {
    final cw = (w ~/ 32 * 8).toDouble(), ch = (h ~/ 32 * 8).toDouble();
    return [
      for (var row = 0; row < 4; row++)
        for (var col = 0; col < 4; col++) (ui.Rect.fromLTWH(col * cw, row * ch, cw, ch), ui.Rect.fromLTWH(row * cw, col * ch, cw, ch)),
    ];
  }
}

class ComiciTiles extends PictureFix {
  const ComiciTiles(this.order);
  final List<int> order;

  @override
  List<(ui.Rect, ui.Rect)> tiles(int w, int h) {
    final tw = (w ~/ 4).toDouble(), th = (h ~/ 4).toDouble();
    return [
      for (final (i, from) in order.indexed) (ui.Rect.fromLTWH(from ~/ 4 * tw, from % 4 * th, tw, th), ui.Rect.fromLTWH(i ~/ 4 * tw, i % 4 * th, tw, th)),
    ];
  }
}

abstract final class SitePictures {
  static final _fixes = <String, PictureFix>{};
  static final _headers = <String, Map<String, String>>{};

  static void note(String url, {PictureFix? fix, Map<String, String>? headers}) {
    if (fix != null) {
      _fixes[url] = fix;
      if (_fixes.length > 3000) _fixes.remove(_fixes.keys.first);
    }
    if (headers != null) {
      _headers[url] = headers;
      if (_headers.length > 3000) _headers.remove(_headers.keys.first);
    }
  }

  static PictureFix? fixFor(String url) => _fixes[url];
  static Map<String, String>? headersFor(String url) => _headers[url];
}

@immutable
class FixedPicture extends ImageProvider<FixedPicture> {
  const FixedPicture(this.url, this.fix, {this.headers});
  final String url;
  final PictureFix fix;
  final Map<String, String>? headers;

  @override
  Future<FixedPicture> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(FixedPicture key, ImageDecoderCallback decode) => OneFrameImageStreamCompleter(_load(decode));

  Future<ImageInfo> _load(ImageDecoderCallback decode) async {
    final file = await DefaultCacheManager().getSingleFile(url, headers: headers ?? const {});
    return ImageInfo(image: await untangle(await file.readAsBytes(), fix));
  }

  @override
  bool operator ==(Object other) => other is FixedPicture && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

Future<ui.Image> untangle(Uint8List bytes, PictureFix fix) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final src = (await codec.getNextFrame()).image;
  final w = src.width, h = src.height;
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  final paint = ui.Paint()..filterQuality = ui.FilterQuality.none;
  canvas.drawImage(src, ui.Offset.zero, paint);
  for (final (from, to) in fix.tiles(w, h)) {
    canvas.drawImageRect(src, from, to, paint);
  }
  final out = await rec.endRecording().toImage(w, h);
  src.dispose();
  return out;
}

Future<Uint8List> untangledPng(Uint8List bytes, PictureFix fix) async {
  final image = await untangle(bytes, fix);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}
