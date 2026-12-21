import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'platform/platform_detector.dart' show PlatformDetector;

class GradientBox extends StatelessWidget {
  const GradientBox({super.key, required this.gradient, this.shape = BoxShape.rectangle, this.child});
  final Gradient gradient;

  final BoxShape shape;
  final Widget? child;

  @override
  Widget build(BuildContext context) => BakedGradient.on
      ? BakedGradient(gradient: gradient, child: child)
      : DecoratedBox(decoration: BoxDecoration(gradient: gradient, shape: shape), child: child);
}

class BakedGradient extends SingleChildRenderObjectWidget {
  const BakedGradient({super.key, required this.gradient, super.child});
  final Gradient gradient;

  static bool get on => debugOn ?? PlatformDetector.isTV();

  @visibleForTesting
  static bool? debugOn;

  @visibleForTesting
  static bool debugIsBaked(ui.Image image) => _Bakes.cache.values.any(image.isCloneOf);

  @override
  RenderBakedGradient createRenderObject(BuildContext context) =>
      RenderBakedGradient(gradient: gradient, textDirection: Directionality.maybeOf(context));

  @override
  void updateRenderObject(BuildContext context, RenderBakedGradient renderObject) => renderObject
    ..gradient = gradient
    ..textDirection = Directionality.maybeOf(context);
}

class RenderBakedGradient extends RenderProxyBox {
  RenderBakedGradient({required Gradient gradient, TextDirection? textDirection})
    : _gradient = gradient,
      _textDirection = textDirection;

  Gradient get gradient => _gradient;
  Gradient _gradient;
  set gradient(Gradient v) {
    if (v == _gradient) return;
    _gradient = v;
    markNeedsPaint();
  }

  TextDirection? get textDirection => _textDirection;
  TextDirection? _textDirection;
  set textDirection(TextDirection? v) {
    if (v == _textDirection) return;
    _textDirection = v;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final rect = offset & size;
    if (!rect.isEmpty) {
      final canvas = context.canvas;
      final picture = _Bakes.of(_gradient, size, _textDirection);
      if (picture == null) {
        canvas.drawRect(rect, Paint()..shader = _gradient.createShader(rect, textDirection: _textDirection));
      } else {
        final src = Rect.fromLTWH(0, 0, picture.width.toDouble(), picture.height.toDouble());
        canvas.drawImageRect(picture, src, rect, Paint()..filterQuality = FilterQuality.low);
      }
    }
    super.paint(context, offset);
  }
}

abstract final class _Bakes {
  static final cache = <_Key, ui.Image>{};
  static int _bytes = 0;
  static const _most = 48, _mostBytes = 4 << 20;
  static const _strip = 1024;
  static const _side = 512;

  static ui.Image? of(Gradient g, Size size, TextDirection? td) {
    final shape = _shape(g, size, td);
    if (shape == null) return null;
    final key = _Key(g, shape.width.round(), shape.height.round(), td);
    var image = cache.remove(key);
    if (image == null) {
      try {
        image = _make(g, key.width, key.height, td);
      } catch (_) {
        return null;
      }
      _bytes += key.bytes;
    }
    cache[key] = image;
    while (cache.length > 1 && (cache.length > _most || _bytes > _mostBytes)) {
      final oldest = cache.keys.first;
      cache.remove(oldest)!.dispose();
      _bytes -= oldest.bytes;
    }
    return image;
  }

  static Size? _shape(Gradient g, Size box, TextDirection? td) {
    if (box.width < 1 || box.height < 1 || !box.isFinite) return null;
    if (g is LinearGradient) {
      if (g.tileMode != TileMode.clamp || g.transform != null) return null;
      final a = g.begin.resolve(td), b = g.end.resolve(td);
      if (a.y == b.y) return const Size(_strip * 1.0, 1);
      if (a.x == b.x) return const Size(1, _strip * 1.0);
    } else if (g is RadialGradient) {
      if (g.tileMode != TileMode.clamp || g.transform != null || g.focal != null) return null;
    } else {
      return null;
    }
    final long = box.longestSide;
    final scale = long > _side ? _side / long : 1.0;
    return Size(
      (box.width * scale).roundToDouble().clamp(1, _side * 1.0),
      (box.height * scale).roundToDouble().clamp(1, _side * 1.0),
    );
  }

  static ui.Image _make(Gradient g, int w, int h, TextDirection? td) {
    final recorder = ui.PictureRecorder();
    final r = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    Canvas(recorder).drawRect(r, Paint()..shader = g.createShader(r, textDirection: td));
    final picture = recorder.endRecording();
    try {
      return picture.toImageSync(w, h);
    } finally {
      picture.dispose();
    }
  }
}

@immutable
class _Key {
  const _Key(this.gradient, this.width, this.height, this.textDirection);
  final Gradient gradient;
  final int width, height;
  final TextDirection? textDirection;

  int get bytes => width * height * 4;

  @override
  bool operator ==(Object other) =>
      other is _Key && other.gradient == gradient && other.width == width && other.height == height && other.textDirection == textDirection;

  @override
  int get hashCode => Object.hash(gradient, width, height, textDirection);
}
