import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/baked_gradient.dart';
import '../core/look.dart';
import '../core/platform/tizen_tv.dart';
import '../core/theme.dart';
import '../core/lean.dart';
import '../core/tv_theme.dart' show tvLook;
import '../data/net.dart' show learnedHotlinkHeaders;
import '../dpad/dpad_traversal.dart' show DpadLoading;
import '../dpad/focus_theme.dart';
import '../dpad/focusable_wrapper.dart';
import '../dpad/input_mode_tracker.dart';
import 'm3.dart';
import 'tv.dart' show TvButton;

Map<String, String>? Function(String url)? netImageHeadersFor;

Map<String, String>? netImageHeaders(String u) =>
    netImageHeadersFor?.call(u) ?? learnedHotlinkHeaders(u);

class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.builder,
    this.onTap,
    this.tooltip,
    this.onLongPress,
    this.focusNode,
    this.autofocus = false,
    this.autofocusFallback = false,
    this.railEntry = false,
    this.focusable = true,
    this.focusRadius,
    this.focusScale = 1,
    this.focusInset = EdgeInsets.zero,
    this.focusGlow = false,
    this.focusColor,
    this.focusBorderWidth,
    this.onFocusChange,
  });

  final Widget Function(BuildContext context, bool hovered, bool pressed) builder;
  final VoidCallback? onTap;
  final String? tooltip;

  final VoidCallback? onLongPress;

  final FocusNode? focusNode;

  final bool autofocus;

  final bool autofocusFallback;

  final bool railEntry;

  final bool focusable;

  final double? focusRadius;

  final double focusScale;

  final EdgeInsets focusInset;

  final bool focusGlow;

  final Color? focusColor;
  final double? focusBorderWidth;

  final ValueChanged<bool>? onFocusChange;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;
  Timer? _keyPress;

  @override
  void dispose() {
    _keyPress?.cancel();
    super.dispose();
  }

  void _select() {
    _keyPress?.cancel();
    setState(() => _pressed = true);
    _keyPress = Timer(const Duration(milliseconds: 110), () {
      if (mounted) setState(() => _pressed = false);
    });
    widget.onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    final keys = InputModeTracker.isKeyboardMode(context);
    final focusShown = _focused && keys;
    Widget child = FocusableWrapper(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      autofocusFallback: widget.autofocusFallback,
      railEntry: widget.railEntry,
      canRequestFocus: widget.focusable && (widget.onTap != null || widget.onLongPress != null),
      onSelect: widget.onTap == null ? null : _select,
      onLongPress: widget.onLongPress,
      enableLongPress: widget.onLongPress != null,
      onFocusChange: (focused) {
        setState(() => _focused = focused);
        widget.onFocusChange?.call(focused);
      },
      borderRadius: widget.focusRadius ?? FocusTheme.defaultBorderRadius,
      matchChildShape: widget.focusRadius == null,
      disableScale: widget.focusScale == 1,
      focusScale: widget.focusScale,
      focusInset: widget.focusInset,
      useFocusGlow: widget.focusGlow,
      focusColor: widget.focusColor,
      focusBorderWidth: widget.focusBorderWidth,
      child: MouseRegion(
        cursor: widget.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _pressed = false;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: widget.onTap,
          child: widget.builder(context, keys ? focusShown : _hovered, _pressed),
        ),
      ),
    );
    if (widget.tooltip != null) child = Tooltip(message: widget.tooltip!, child: child);
    return child;
  }
}

const discordInvite = 'https://discord.gg/vhemXahBXM';

Future<void> openDiscord(BuildContext context) async {
  final ok = await launchUrl(Uri.parse(discordInvite), mode: LaunchMode.externalApplication).catchError((Object _) => false);
  if (!ok && context.mounted) {
    showToast(context, const Text("Couldn't open Discord. The invite is discord.gg/vhemXahBXM", style: TextStyle(fontSize: 13)), icon: Icons.error_outline);
  }
}

void comingSoon(BuildContext context, String what) => showToast(
      context,
      Text.rich(
        TextSpan(children: [
          TextSpan(text: what, style: const TextStyle(fontWeight: FontWeight.w700)),
          TextSpan(text: '  is coming soon', style: TextStyle(color: VesperColors.textDim)),
        ]),
        style: TextStyle(fontSize: 13, color: VesperColors.text),
      ),
    );

void showToast(BuildContext context, Widget message, {IconData icon = Icons.auto_awesome_rounded, VoidCallback? onTap, Duration? stay}) {
  final above = Scaffold.maybeOf(context) == null ? Overlay.maybeOf(context, rootOverlay: true) : null;
  if (above != null) {
    _toastAbove(above, message, icon: icon, onTap: onTap, stay: stay);
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  final Widget panel = Glass(
    radius: 22,
    solid: true,
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    child: Row(children: [
      Icon(icon, size: 18, color: VesperColors.accent),
      const SizedBox(width: 10),
      Expanded(
        child: DefaultTextStyle.merge(
          style: TextStyle(color: VesperColors.text, fontSize: 13, height: 1.3),
          child: message,
        ),
      ),
      if (onTap != null) Icon(Icons.chevron_right_rounded, size: 18, color: VesperColors.textDim),
    ]),
  );
  messenger.showSnackBar(
    SnackBar(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Colors.transparent,
      elevation: 0,
      duration: stay ?? Duration(milliseconds: onTap == null ? 1600 : 4500),
      width: 340,
      content: onTap == null
          ? panel
          : MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  messenger.hideCurrentSnackBar();
                  onTap();
                },
                child: panel,
              ),
            ),
    ),
  );
}

OverlayEntry? _toastEntry;
Timer? _toastTimer;

void _toastAbove(OverlayState overlay, Widget message, {required IconData icon, VoidCallback? onTap, Duration? stay}) {
  void clear() {
    _toastTimer?.cancel();
    _toastTimer = null;
    _toastEntry?.remove();
    _toastEntry = null;
  }

  clear();
  final Widget panel = Glass(
    radius: 22,
    solid: true,
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 18, color: VesperColors.accent),
      const SizedBox(width: 10),
      Flexible(
        child: DefaultTextStyle.merge(
          style: TextStyle(color: VesperColors.text, fontSize: 13, height: 1.3),
          child: message,
        ),
      ),
      if (onTap != null) ...[const SizedBox(width: 6), Icon(Icons.chevron_right_rounded, size: 18, color: VesperColors.textDim)],
    ]),
  );
  final entry = OverlayEntry(
    builder: (context) => Positioned(
      top: MediaQuery.viewPaddingOf(context).top + 18,
      left: 16,
      right: 16,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: -1.4, end: 0),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            builder: (_, t, child) => FractionalTranslation(translation: Offset(0, t), child: child),
            child: Material(
              type: MaterialType.transparency,
              child: onTap == null
                  ? IgnorePointer(child: panel)
                  : MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          clear();
                          onTap();
                        },
                        child: panel,
                      ),
                    ),
            ),
          ),
        ),
      ),
    ),
  );
  _toastEntry = entry;
  overlay.insert(entry);
  _toastTimer = Timer(stay ?? Duration(milliseconds: onTap == null ? 2600 : 4500), () {
    if (_toastEntry == entry) clear();
  });
}

class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius = 20,
    this.padding,
    this.opacity = .55,
    this.blur = 22,
    this.solid = false,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final double opacity;
  final double blur;

  final bool solid;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    final light = lightEffects || solid;
    final panel = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: r,
        color: (solid ? VesperColors.surfaceHi : VesperColors.surface).withValues(alpha: light ? (opacity + .35).clamp(0, 1) : opacity),
      ),
      child: child,
    );
    if (light) return panel;
    return ClipRRect(
      borderRadius: r,
      child: BackdropFilter(filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur), child: panel),
    );
  }
}

final bool lightEffects = !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || LinuxTv.isTv);

class Scrim extends StatelessWidget {
  const Scrim.left({super.key, required this.alphas, required this.stops, this.color})
    : _from = Alignment.centerLeft,
      _to = Alignment.centerRight;
  const Scrim.bottom({super.key, required this.alphas, required this.stops, this.color})
    : _from = Alignment.bottomCenter,
      _to = Alignment.topCenter;
  const Scrim.top({super.key, required this.alphas, required this.stops, this.color})
    : _from = Alignment.topCenter,
      _to = Alignment.bottomCenter;

  final List<double> alphas;

  final List<double> stops;

  final Color? color;
  final Alignment _from, _to;

  @override
  Widget build(BuildContext context) {
    assert(alphas.last == 0 && alphas.length == stops.length);
    final reach = stops.last;
    final across = _from.y == 0;
    return FractionallySizedBox(
      alignment: _from,
      widthFactor: across ? reach : null,
      heightFactor: across ? null : reach,
      child: GradientBox(
        gradient: LinearGradient(
          begin: _from,
          end: _to,
          colors: [for (final a in alphas) (color ?? VesperColors.bg).withValues(alpha: a)],
          stops: [for (final s in stops) s / reach],
        ),
      ),
    );
  }
}

class ArtWash extends StatelessWidget {
  const ArtWash({super.key, required this.url, this.sigma = 40, this.filter, this.alignment = Alignment.center});
  final String? url;

  final double sigma;

  final ColorFilter? filter;
  final Alignment alignment;

  static ColorFilter veil(Color color) => ColorFilter.mode(color, BlendMode.srcOver);

  static ColorFilter matrixThenVeil(List<double> m, Color color) {
    final a = color.a, k = 1 - a;
    final add = [color.r, color.g, color.b];
    return ColorFilter.matrix([
      for (var row = 0; row < 3; row++) ...[
        for (var col = 0; col < 4; col++) m[row * 5 + col] * k,
        m[row * 5 + 4] * k + add[row] * 255 * a,
      ],
      ...m.sublist(15),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final u = url;
    if (u == null || u.isEmpty) return const SizedBox.expand();
    return DecoratedBox(
      decoration: BoxDecoration(
        image: DecorationImage(
          image: ResizeImage(CachedNetworkImageProvider(u, headers: netImageHeaders(u)), width: (1600 / sigma).round().clamp(16, 48)),
          fit: BoxFit.cover,
          alignment: alignment,
          colorFilter: filter,
          onError: (_, _) {},
        ),
      ),
      child: const SizedBox.expand(),
    );
  }
}

class ScrollVeil extends StatefulWidget {
  const ScrollVeil({super.key, required this.scroll, required this.base, required this.builder});
  final ScrollController scroll;
  final double base;
  final Widget Function(BuildContext context, Color veil) builder;

  static const _deepen = .55, _over = 500.0, _steps = 32;

  @override
  State<ScrollVeil> createState() => _ScrollVeilState();
}

class _ScrollVeilState extends State<ScrollVeil> {
  int _step = 0;

  int _read() {
    final s = widget.scroll;
    if (!Lean.on || !s.hasClients) return 0;
    return ((s.offset / ScrollVeil._over).clamp(0.0, 1.0) * ScrollVeil._steps).round();
  }

  void _moved() {
    final step = _read();
    if (step != _step && mounted) setState(() => _step = step);
  }

  @override
  void initState() {
    super.initState();
    widget.scroll.addListener(_moved);
    _step = _read();
  }

  @override
  void didUpdateWidget(ScrollVeil old) {
    super.didUpdateWidget(old);
    if (old.scroll == widget.scroll) return;
    old.scroll.removeListener(_moved);
    widget.scroll.addListener(_moved);
  }

  @override
  void dispose() {
    widget.scroll.removeListener(_moved);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final more = Lean.on ? ScrollVeil._deepen * _step / ScrollVeil._steps : 0.0;
    return widget.builder(context, VesperColors.bg.withValues(alpha: 1 - (1 - widget.base) * (1 - more)));
  }
}

class EdgeFade extends StatelessWidget {
  const EdgeFade({super.key, required this.shader, required this.child});
  final ShaderCallback shader;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Lean.on ? child : ShaderMask(blendMode: BlendMode.dstIn, shaderCallback: shader, child: child);
}

class VesperMark extends StatelessWidget {
  const VesperMark({super.key, this.size = 32});
  final double size;

  @override
  Widget build(BuildContext context) =>
      Image.asset('assets/brand/vesper_movies_mark.png', width: size, height: size);
}

class VesperWordmark extends StatelessWidget {
  const VesperWordmark({super.key, this.fontSize = 20});
  final double fontSize;

  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(children: [
          TextSpan(text: 'Vesper '),
          TextSpan(text: 'Movies', style: TextStyle(color: VesperColors.accent)),
        ]),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.clip,
        style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w900, letterSpacing: -.6),
      );
}

class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({super.key, required this.child, this.delay = Duration.zero, this.offset = 18, this.dx = 0});
  final Widget child;
  final Duration delay;
  final double offset;

  final double dx;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 650));
  late final _t = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);
  Timer? _timer;

  final _plain = Lean.on;

  @override
  void initState() {
    super.initState();
    if (_plain) return;
    _timer = Timer(widget.delay, () => mounted ? _c.forward() : null);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _plain
      ? widget.child
      : AnimatedBuilder(
        animation: _t,
        child: widget.child,
        builder: (_, child) => Opacity(
          opacity: _t.value,
          child: Transform.translate(
            offset: Offset(widget.dx * (1 - _t.value), widget.offset * (1 - _t.value)),
            child: child,
          ),
        ),
      );
}

class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child});
  final Widget child;

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController? _c = Lean.on ? null : (AnimationController(vsync: this, duration: const Duration(milliseconds: 1500))..repeat());

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null) return DpadLoading(child: widget.child);
    return _sheen(c);
  }

  Widget _sheen(AnimationController c) => DpadLoading(
        child: AnimatedBuilder(
          animation: c,
          child: widget.child,
          builder: (_, child) => ShaderMask(
            blendMode: BlendMode.srcATop,
            shaderCallback: (bounds) {
              final dx = bounds.width * 3 * c.value - bounds.width;
              return LinearGradient(
                colors: [VesperColors.surface, VesperColors.surfaceHi, VesperColors.surface],
                stops: const [.35, .5, .65],
                transform: _Slide(dx),
              ).createShader(Rect.fromLTWH(0, 0, bounds.width, bounds.height));
            },
            child: child,
          ),
        ),
      );
}

class _Slide extends GradientTransform {
  const _Slide(this.dx);
  final double dx;
  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) => Matrix4.translationValues(dx, 0, 0);
}

class SkeletonBox extends StatelessWidget {
  const SkeletonBox({super.key, required this.width, required this.height, this.radius = Look.card});
  final double width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(color: VesperColors.surface, borderRadius: BorderRadius.circular(radius)),
      );
}

class GlassIconButton extends StatelessWidget {
  const GlassIconButton({super.key, required this.icon, required this.label, this.onTap, this.size = 44});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) => Pressable(
        tooltip: label,
        onTap: onTap ?? () => comingSoon(context, label),
        builder: (context, hovered, pressed) => AnimatedScale(
          scale: pressed ? .92 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: VesperColors.ink.withValues(alpha: hovered ? .24 : .12),
            ),
            child: Icon(icon, size: size * .45, color: VesperColors.text),
          ),
        ),
      );
}

class PillButton extends StatelessWidget {
  const PillButton({
    super.key,
    required this.label,
    required this.icon,
    this.primary = false,
    this.onTap,
    this.expand = false,
    this.accent,
  });

  final String label;
  final IconData icon;
  final bool primary;

  final Color? accent;

  final bool expand;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => classicLook ? _vyse(context) : _m3(context);

  Widget _m3(BuildContext context) {
    final tap = onTap ?? () => comingSoon(context, label);
    if (tvLook) {
      return primary ? TvButton(icon: icon, label: label, onTap: tap) : TvButton.outlined(icon: icon, label: label, onTap: tap);
    }
    return M3Button(icon: icon, label: label, onTap: tap, expand: expand, kind: primary ? M3Kind.filled : M3Kind.tonal);
  }

  Widget _vyse(BuildContext context) => Pressable(
        onTap: onTap ?? () => comingSoon(context, label),
        builder: (context, hovered, pressed) {
          final a = primary ? accent : null;
          final fg = a != null ? (a.computeLuminance() > .3 ? Colors.black : Colors.white) : (primary ? VesperColors.onPill : VesperColors.text);
          return AnimatedScale(
            scale: pressed ? .95 : (hovered ? 1.03 : 1),
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 24),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Look.control),
                color: a != null
                    ? (hovered ? Color.lerp(a, Colors.white, .15) : a)
                    : primary
                    ? VesperColors.pill(hovered, rest: const Color(0xFFF1F1F5), lit: Colors.white)
                    : VesperColors.ink.withValues(alpha: hovered ? .2 : .1),
              ),
              child: Row(
                mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 20, color: fg),
                  const SizedBox(width: 8),
                  Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 14)),
                ],
              ),
            ),
          );
        },
      );
}
