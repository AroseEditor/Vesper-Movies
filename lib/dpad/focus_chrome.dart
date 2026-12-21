import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'focus_theme.dart';

class FocusChrome extends SingleChildRenderObjectWidget {
  const FocusChrome({
    super.key,
    required this.progress,
    required this.color,
    required this.radius,
    this.fallbackRadius = const BorderRadius.all(Radius.circular(FocusTheme.defaultBorderRadius)),
    this.shape,
    this.scale = 1,
    this.width = FocusTheme.focusBorderWidth,
    this.inset = EdgeInsets.zero,
    this.fill = false,
    this.link,
    super.child,
  });

  final Animation<double>? progress;
  final Color color;

  final BorderRadius? radius;
  final BorderRadius fallbackRadius;

  final FocusShape? shape;

  final double scale;
  final double width;

  final EdgeInsets inset;

  final bool fill;

  final LayerLink? link;

  @override
  RenderFocusChrome createRenderObject(BuildContext context) =>
      RenderFocusChrome(progress: progress, color: color, radius: radius, fallbackRadius: fallbackRadius, shape: shape, scale: scale, width: width, inset: inset, fill: fill, link: link);

  @override
  void updateRenderObject(BuildContext context, RenderFocusChrome renderObject) {
    renderObject
      ..progress = progress
      ..color = color
      ..radius = radius
      ..fallbackRadius = fallbackRadius
      ..shape = shape
      ..scale = scale
      ..width = width
      ..inset = inset
      ..fill = fill
      ..link = link;
  }
}

class RenderFocusChrome extends RenderProxyBox {
  RenderFocusChrome({
    required Animation<double>? progress,
    required Color color,
    required BorderRadius? radius,
    required BorderRadius fallbackRadius,
    required this.shape,
    required double scale,
    required double width,
    required EdgeInsets inset,
    required bool fill,
    required LayerLink? link,
  }) : _progress = progress,
       _color = color,
       _radius = radius,
       _fallbackRadius = fallbackRadius,
       _scale = scale,
       _width = width,
       _inset = inset,
       _fill = fill,
       _link = link;

  Animation<double>? _progress;
  set progress(Animation<double>? value) {
    if (identical(_progress, value)) return;
    if (attached) _progress?.removeListener(_ticked);
    _progress = value;
    if (attached) value?.addListener(_ticked);
    _ticked();
  }

  bool _ownLayer = false;

  @override
  bool get isRepaintBoundary => _ownLayer;

  void _ticked() {
    final want = shown > 0;
    if (want != _ownLayer) {
      _ownLayer = want;
      markNeedsCompositingBitsUpdate();
    }
    markNeedsPaint();
  }

  Color _color;
  set color(Color value) {
    if (_color == value) return;
    _color = value;
    markNeedsPaint();
  }

  BorderRadius? _radius;
  set radius(BorderRadius? value) {
    if (_radius == value) return;
    _radius = value;
    markNeedsPaint();
  }

  BorderRadius _fallbackRadius;
  set fallbackRadius(BorderRadius value) {
    if (_fallbackRadius == value) return;
    _fallbackRadius = value;
    markNeedsPaint();
  }

  FocusShape? shape;

  double _scale;
  set scale(double value) {
    if (_scale == value) return;
    _scale = value;
    markNeedsPaint();
  }

  double _width;
  set width(double value) {
    if (_width == value) return;
    _width = value;
    markNeedsPaint();
  }

  EdgeInsets _inset;
  set inset(EdgeInsets value) {
    if (_inset == value) return;
    _inset = value;
    markNeedsPaint();
  }

  bool _fill;
  set fill(bool value) {
    if (_fill == value) return;
    _fill = value;
    markNeedsPaint();
  }

  LayerLink? _link;
  set link(LayerLink? value) {
    if (identical(_link, value)) return;
    final compositing = alwaysNeedsCompositing;
    _link = value;
    if (value != null && hasSize) value.leaderSize = size;
    if (compositing != alwaysNeedsCompositing) markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  final _leader = LayerHandle<LeaderLayer>();

  final _grown = LayerHandle<TransformLayer>();

  double get shown => _progress?.value ?? 0;

  static const _spill = 40.0;

  @override
  Rect get paintBounds {
    final box = super.paintBounds;
    if (!_ownLayer) return box;
    return box.inflate(_spill + (_scale - 1).abs() * box.longestSide / 2);
  }

  bool _onlyText() {
    RenderObject? node = child;
    for (var depth = 0; node != null && depth < 16; depth++) {
      if (node is! RenderBox || !node.hasSize) return false;
      if ((node.size.width - size.width).abs() > 1 || (node.size.height - size.height).abs() > 1) return false;
      if (node is RenderParagraph) return true;
      if (_shapeOf(node) != null) return false;
      RenderObject? only;
      var children = 0;
      node.visitChildren((c) {
        children++;
        only = c;
      });
      if (children != 1) return false;
      node = only;
    }
    return false;
  }

  EdgeInsets get _room => _inset == EdgeInsets.zero && _onlyText() ? FocusTheme.textLinkInset : _inset;

  @visibleForTesting
  EdgeInsets get debugRoom => _room;

  @override
  bool get alwaysNeedsCompositing => _link != null;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _progress?.addListener(_ticked);
    final want = shown > 0;
    if (want != _ownLayer) {
      _ownLayer = want;
      markNeedsCompositingBitsUpdate();
    }
  }

  @override
  void detach() {
    _progress?.removeListener(_ticked);
    super.detach();
  }

  @override
  void dispose() {
    _leader.layer = null;
    _grown.layer = null;
    super.dispose();
  }

  @override
  void performLayout() {
    super.performLayout();
    _link?.leaderSize = size;
  }

  RenderFocusRingTarget? _target() {
    RenderFocusRingTarget? found;
    var budget = 96;
    void visit(RenderObject node) {
      if (found != null || --budget < 0) return;
      if (node is RenderFocusRingTarget) {
        found = node;
        return;
      }
      if (node is RenderFocusChrome) return;
      node.visitChildren(visit);
    }

    final first = child;
    if (first != null) visit(first);
    return found;
  }

  void _ring(Canvas canvas, Rect bounds, double t) {
    final target = _target();
    if (target != null && target.attached && target.hasSize) {
      final part = _inset.deflateRect(MatrixUtils.transformRect(target.getTransformTo(this), Offset.zero & target.size));
      final radius = _radius ?? ownShape(target, target.size)?.radius ?? _fallbackRadius;
      shape
        ?..radius = radius
        ..transform = null
        ..inset = EdgeInsets.fromLTRB(part.left, part.top, size.width - part.right, size.height - part.bottom);
      final outline = radius.toRRect(part.shift(bounds.topLeft));
      if (_fill) {
        canvas.drawRRect(outline, Paint()..color = _color.withValues(alpha: _color.a * t));
      } else {
        paintFocusRing(canvas, outline, _color, t, width: _width);
      }
      return;
    }
    final own = _radius == null ? ownShape(child, size) : null;
    final radius = _radius ?? own?.radius ?? _fallbackRadius;
    final moved = own?.transform;
    final room = own == null ? _room : _inset;
    shape
      ?..radius = radius
      ..transform = moved
      ..inset = room;
    var outline = radius.toRRect(room.deflateRect(bounds));
    if (moved != null) {
      canvas.save();
      canvas.translate(bounds.left, bounds.top);
      canvas.transform(moved.storage);
      outline = radius.toRRect(room.deflateRect(Offset.zero & bounds.size));
    }
    if (_fill) {
      canvas.drawRRect(outline, Paint()..color = _color.withValues(alpha: _color.a * t));
    } else {
      paintFocusRing(canvas, outline, _color, t, width: _width);
    }
    if (moved != null) canvas.restore();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final t = shown;
    final link = _link;
    if (t == 0 && link == null) {
      _grown.layer = null;
      _leader.layer = null;
      super.paint(context, offset);
      return;
    }

    void content(PaintingContext context, Offset offset) {
      super.paint(context, offset);
      if (t > 0) _ring(context.canvas, offset & size, t);
    }

    void linked(PaintingContext context, Offset offset) {
      if (link == null) {
        _leader.layer = null;
        content(context, offset);
        return;
      }
      final leader = _leader.layer ??= LeaderLayer(link: link, offset: offset);
      leader
        ..link = link
        ..offset = offset;
      context.pushLayer(leader, content, Offset.zero);
    }

    final s = 1 + (_scale - 1) * t;
    if (s == 1) {
      _grown.layer = null;
      linked(context, offset);
      return;
    }
    final transform = Matrix4.identity()
      ..setEntry(0, 0, s)
      ..setEntry(1, 1, s)
      ..setTranslationRaw((1 - s) * size.width / 2, (1 - s) * size.height / 2, 0);
    _grown.layer = context.pushTransform(needsCompositing, offset, transform, linked, oldLayer: _grown.layer);
  }
}

class FocusGlow extends StatelessWidget {
  const FocusGlow({super.key, required this.link, required this.progress, required this.color, required this.shape});

  final LayerLink link;
  final Animation<double> progress;
  final Color color;

  final FocusShape shape;

  @override
  Widget build(BuildContext context) => Positioned(
    left: 0,
    top: 0,
    child: CompositedTransformFollower(
      link: link,
      showWhenUnlinked: false,
      child: IgnorePointer(
        child: CustomPaint(painter: _GlowPainter(link: link, progress: progress, color: color, shape: shape)),
      ),
    ),
  );
}

class _GlowPainter extends CustomPainter {
  _GlowPainter({required this.link, required this.progress, required this.color, required this.shape}) : super(repaint: progress);

  final LayerLink link;
  final Animation<double> progress;
  final Color color;
  final FocusShape shape;

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;
    final leader = link.leaderSize;
    if (t == 0 || leader == null) return;
    final moved = shape.transform;
    if (moved != null) {
      canvas.save();
      canvas.transform(moved.storage);
    }
    paintFocusGlow(canvas, shape.radius.toRRect(shape.inset.deflateRect(Offset.zero & leader)), color, t);
    if (moved != null) canvas.restore();
  }

  @override
  bool shouldRepaint(_GlowPainter old) => old.link != link || old.progress != progress || old.color != color || old.shape != shape;
}

void paintFocusGlow(Canvas canvas, RRect shape, Color color, double t) {
  final reach = FocusTheme.focusGlowExtent;
  canvas.save();
  canvas.clipPath(Path.combine(PathOperation.difference, Path()..addRect(shape.outerRect.inflate(reach)), Path()..addRRect(shape)));
  for (final shadow in FocusTheme.focusGlowShadows(color)) {
    canvas.drawRRect(
      shape.inflate(shadow.spreadRadius),
      Paint()
        ..color = shadow.color.withValues(alpha: shadow.color.a * t)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, shadow.blurSigma),
    );
  }
  canvas.restore();
}

void paintFocusRing(Canvas canvas, RRect shape, Color color, double t, {double width = FocusTheme.focusBorderWidth}) {
  if (color.a == 0) return;
  width *= FocusTheme.ringBoost;
  canvas.drawRRect(
    shape.deflate(width + .5),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Color.fromRGBO(0, 0, 0, .35 * t),
  );
  canvas.drawRRect(
    shape.deflate(width / 2),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color.withValues(alpha: color.a * t),
  );
}

class FocusRingTarget extends SingleChildRenderObjectWidget {
  const FocusRingTarget({super.key, super.child});

  @override
  RenderFocusRingTarget createRenderObject(BuildContext context) => RenderFocusRingTarget();
}

class RenderFocusRingTarget extends RenderProxyBox {}

class FocusShape {
  BorderRadius radius = const BorderRadius.all(Radius.circular(FocusTheme.defaultBorderRadius));
  Matrix4? transform;
  EdgeInsets inset = EdgeInsets.zero;
}

class OwnShape {
  const OwnShape(this.radius, this.transform);
  final BorderRadius radius;

  final Matrix4? transform;
}

OwnShape? ownShape(RenderObject? root, Size size) {
  var node = root;
  Matrix4? transform;
  for (var depth = 0; node != null && depth < 16; depth++) {
    if (node is! RenderBox || !node.hasSize) return null;
    if ((node.size.width - size.width).abs() > 1 || (node.size.height - size.height).abs() > 1) return null;
    final found = _shapeOf(node);
    if (found != null) return OwnShape(found, transform);
    RenderObject? only;
    var children = 0;
    node.visitChildren((child) {
      children++;
      only = child;
    });
    if (children != 1) return null;
    if (node is RenderTransform) node.applyPaintTransform(only! as RenderBox, transform ??= Matrix4.identity());
    node = only;
  }
  return null;
}

BorderRadius? shapeAround(RenderBox box) {
  RenderObject? node = box.parent;
  for (var depth = 0; node is RenderBox && node.hasSize && depth < 10; depth++) {
    if ((node.size.width - box.size.width).abs() > 1 || (node.size.height - box.size.height).abs() > 1) break;
    final found = _shapeOf(node);
    if (found != null) return found;
    node = node.parent;
  }
  return ownShape(box, box.size)?.radius;
}

BorderRadius? _shapeOf(RenderBox box) {
  BorderRadius round() => BorderRadius.circular(box.size.shortestSide / 2);
  BorderRadius? ofBorder(ShapeBorder shape) => switch (shape) {
    RoundedRectangleBorder(:final borderRadius) => borderRadius.resolve(TextDirection.ltr),
    ContinuousRectangleBorder(:final borderRadius) => borderRadius.resolve(TextDirection.ltr),
    BeveledRectangleBorder(:final borderRadius) => borderRadius.resolve(TextDirection.ltr),
    StadiumBorder() || CircleBorder() => round(),
    _ => null,
  };
  if (box is RenderDecoratedBox) {
    final d = box.decoration;
    if (d is BoxDecoration) {
      if (d.shape == BoxShape.circle) return round();
      final r = d.borderRadius;
      if (r != null) return r.resolve(TextDirection.ltr);
      if (d.color != null || d.border != null || d.gradient != null || d.image != null) return BorderRadius.zero;
    } else if (d is ShapeDecoration) {
      return ofBorder(d.shape);
    }
  }
  if (box is RenderClipRRect) return box.borderRadius.resolve(TextDirection.ltr);
  if (box is RenderClipOval) return round();
  if (box is RenderClipPath) {
    final clipper = box.clipper;
    if (clipper is ShapeBorderClipper) return ofBorder(clipper.shape);
  }
  if (box is RenderPhysicalModel) return box.shape == BoxShape.circle ? round() : (box.borderRadius ?? BorderRadius.zero);
  if (box is RenderPhysicalShape) {
    final clipper = box.clipper;
    if (clipper is ShapeBorderClipper) return ofBorder(clipper.shape);
  }
  return null;
}
