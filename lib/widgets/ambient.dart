import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core/lean.dart';
import '../core/theme.dart';
import '../data/net.dart' show learnedHotlinkHeaders;

class Ambient extends StatefulWidget {
  const Ambient({super.key, required this.child, this.art});
  final Widget child;

  final String? art;

  static void show(BuildContext context, String? url) => _of(context)?._show(url);

  static void lend(BuildContext context, String? url) => _of(context)?._lend(url);

  static Color base(BuildContext context) => _of(context) == null ? VesperColors.bg : const Color(0x00000000);

  static _AmbientState? _of(BuildContext context) => context.getInheritedWidgetOfExactType<_Scope>()?.state;

  @override
  State<Ambient> createState() => _AmbientState();
}

class _Scope extends InheritedWidget {
  const _Scope({required this.state, required super.child});
  final _AmbientState state;

  @override
  bool updateShouldNotify(_Scope old) => false;
}

class _AmbientState extends State<Ambient> with SingleTickerProviderStateMixin {
  late final _fade = AnimationController(vsync: this, duration: const Duration(milliseconds: 900), value: 1);
  String? _own, _lent, _shown;
  ui.Image? _from, _to;
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    _own = widget.art;
    if (_own != null) unawaited(_change());
  }

  @override
  void didUpdateWidget(Ambient old) {
    super.didUpdateWidget(old);
    if (widget.art != old.art) _show(widget.art);
  }

  void _show(String? url) {
    if (url == _own) return;
    _own = url;
    if (_lent == null) unawaited(_change());
  }

  void _lend(String? url) {
    if (Lean.on) return;
    _wait?.cancel();
    if (url == _lent) return;
    _wait = Timer(Duration(milliseconds: url == null ? 700 : 260), () {
      _lent = url;
      unawaited(_change());
    });
  }

  Future<void> _change() async {
    final url = _lent ?? _own;
    if (url == _shown) return;
    _shown = url;
    final next = url == null ? null : AmbientBake.held(url, VesperColors.bg) ?? await AmbientBake.of(url, VesperColors.bg);
    if (!mounted || _shown != url) return;
    if (url != null && next == null) return;
    void put() {
      if (!mounted || _shown != url) return;
      setState(() {
        _from = _to;
        _to = next;
      });
      if (Lean.on) {
        _fade.value = 1;
      } else {
        unawaited(_fade.forward(from: 0));
      }
    }

    final busy = SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks;
    busy ? WidgetsBinding.instance.addPostFrameCallback((_) => put()) : put();
  }

  @override
  void dispose() {
    _wait?.cancel();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Scope(
    state: this,
    child: Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            isComplex: true,
            painter: _AmbientPainter(from: _from, to: _to, fade: _fade, base: VesperColors.bg),
          ),
        ),
        widget.child,
      ],
    ),
  );
}

class LitBy extends StatefulWidget {
  const LitBy({super.key, required this.art, required this.child});
  final String? art;
  final Widget child;

  @override
  State<LitBy> createState() => _LitByState();
}

class _LitByState extends State<LitBy> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    Ambient.show(context, widget.art);
  }

  @override
  void didUpdateWidget(LitBy old) {
    super.didUpdateWidget(old);
    if (old.art != widget.art) Ambient.show(context, widget.art);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _AmbientPainter extends CustomPainter {
  _AmbientPainter({required this.from, required this.to, required this.fade, required this.base}) : super(repaint: fade);
  final ui.Image? from, to;
  final Animation<double> fade;
  final Color base;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final t = fade.value;
    if (to == null || t < 1) {
      if (from == null || to == null) canvas.drawRect(box, Paint()..color = base);
      if (t < 1 && from != null) _draw(canvas, box, from!, to == null ? 1 - t : 1);
    }
    if (to != null) _draw(canvas, box, to!, t);
  }

  void _draw(Canvas canvas, Rect box, ui.Image image, double opacity) => canvas.drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    box,
    Paint()
      ..filterQuality = FilterQuality.low
      ..color = Color.fromRGBO(0, 0, 0, opacity),
  );

  @override
  bool shouldRepaint(_AmbientPainter old) => old.from != from || old.to != to || old.base != base;
}

const _w = 128, _h = 96;

abstract final class AmbientBake {
  static final _kept = <(String, int), Future<ui.Image?>>{};
  static final _made = <(String, int), ui.Image>{};

  static ui.Image? held(String url, Color base) => _made[(url, base.toARGB32())];

  static Future<ui.Image?> of(String url, Color base) {
    final key = (url, base.toARGB32());
    final held = _kept.remove(key);
    final baked = held ?? _make(url, base);
    _kept[key] = baked;
    if (held == null) {
      baked.then((image) {
        image == null ? _kept.remove(key) : _made[key] = image;
      }).ignore();
    }
    while (_kept.length > 40) {
      final oldest = _kept.keys.first;
      _kept.remove(oldest);
      _made.remove(oldest);
    }
    return baked;
  }

  static Future<ui.Image?> _make(String url, Color base) async {
    final art = await _fetch(url);
    if (art == null) return null;
    try {
      final light = base.computeLuminance() > .5;
      final dim = light ? const [.74, .82, .94] : dimFor(await _brightness(art));
      final box = Rect.fromLTWH(0, 0, _w * 1.0, _h * 1.0);
      final scale = (_w / art.width) > (_h / art.height) ? _w / art.width : _h / art.height;
      final src = Rect.fromCenter(
        center: Offset(art.width / 2, art.height / 2),
        width: _w / scale,
        height: _h / scale,
      );
      final recorder = ui.PictureRecorder();
      Canvas(recorder, box)
        ..drawRect(box, Paint()..color = base)
        ..drawImageRect(
          art,
          src,
          box,
          Paint()
            ..filterQuality = FilterQuality.medium
            ..imageFilter = ui.ImageFilter.blur(sigmaX: 13, sigmaY: 13, tileMode: TileMode.clamp)
            ..colorFilter = ColorFilter.matrix(_rich(1.7)),
        )
        ..drawRect(
          box,
          Paint()
            ..shader = ui.Gradient.linear(
              Offset.zero,
              Offset(0, _h * 1.0),
              [for (final a in dim) base.withValues(alpha: a)],
              const [0, .45, 1],
            ),
        );
      final picture = recorder.endRecording();
      try {
        return await picture.toImage(_w, _h);
      } finally {
        picture.dispose();
      }
    } catch (_) {
      return null;
    } finally {
      art.dispose();
    }
  }

  @visibleForTesting
  static List<double> dimFor(double brightness) {
    final top = brightness <= 0 ? .54 : (1 - _most / brightness).clamp(.54, .88);
    return [top, top + (1 - top) * .32, top + (1 - top) * .8];
  }

  static const _most = .15;

  static Future<double> _brightness(ui.Image image) async {
    final data = await image.toByteData();
    if (data == null) return .4;
    var sum = 0.0, n = 0;
    for (var i = 0; i + 3 < data.lengthInBytes; i += 16) {
      sum += .2126 * data.getUint8(i) + .7152 * data.getUint8(i + 1) + .0722 * data.getUint8(i + 2);
      n++;
    }
    return n == 0 ? .4 : sum / n / 255;
  }

  static List<double> _rich(double s) {
    const r = .2126, g = .7152, b = .0722;
    final i = 1 - s;
    return [
      r * i + s, g * i, b * i, 0, 0,
      r * i, g * i + s, b * i, 0, 0,
      r * i, g * i, b * i + s, 0, 0,
      0, 0, 0, 1, 0,
    ];
  }

  static Future<ui.Image?> _fetch(String url) {
    final done = Completer<ui.Image?>();
    final stream = ResizeImage(
      CachedNetworkImageProvider(url, headers: learnedHotlinkHeaders(url)),
      width: 64,
    ).resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    void finish(ui.Image? image) {
      stream.removeListener(listener);
      if (!done.isCompleted) done.complete(image);
    }

    listener = ImageStreamListener(
      (info, _) {
        final copy = info.image.clone();
        info.dispose();
        finish(copy);
      },
      onError: (_, _) => finish(null),
    );
    stream.addListener(listener);
    return done.future;
  }
}
