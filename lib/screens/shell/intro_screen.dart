import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import '../../data/catalog/tmdb.dart';
import 'shell.dart';
import '../../data/profiles/profiles.dart';
import '../profiles/profiles_page.dart' show WhoIsWatchingPage;

class IntroScreen extends StatefulWidget {
  const IntroScreen({super.key});

  @override
  State<IntroScreen> createState() => _IntroScreenState();
}

class _IntroScreenState extends State<IntroScreen> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 3200), animationBehavior: AnimationBehavior.preserve);
  bool _leaving = false;

  Animation<double> _seg(double a, double b, [Curve curve = Curves.easeOutCubic]) =>
      CurvedAnimation(parent: _c, curve: Interval(a, b, curve: curve));

  late final _mark = _seg(0, .3);
  late final _glow = TweenSequence([
    TweenSequenceItem(tween: ConstantTween(.1), weight: 30),
    TweenSequenceItem(tween: Tween(begin: .1, end: 1.0), weight: 4),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: .5), weight: 3),
    TweenSequenceItem(tween: Tween(begin: .5, end: 1.3).chain(CurveTween(curve: Curves.easeOut)), weight: 4),
    TweenSequenceItem(tween: Tween(begin: 1.3, end: 1.0).chain(CurveTween(curve: Curves.easeOut)), weight: 9),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 50),
  ]).animate(_c);
  late final _sweep = _seg(.5, .7, Curves.easeInOut);
  late final _tagline = _seg(.76, .9);
  late final _exit = _seg(.92, 1, Curves.easeInCubic);

  @override
  void initState() {
    super.initState();
    HomeFeed.instance.warmUp();
    _c.forward().whenComplete(_goHome);
  }

  void _goHome() {
    if (_leaving || !mounted) return;
    _leaving = true;
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 650),
      pageBuilder: (_, _, _) => Profiles.askNow ? WhoIsWatchingPage(atStart: true, then: () => const AppShell()) : const AppShell(),
      transitionsBuilder: (_, a, _, child) {
        final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: t,
          child: ScaleTransition(scale: Tween(begin: 1.03, end: 1.0).animate(t), child: child),
        );
      },
    ));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shortest = MediaQuery.sizeOf(context).shortestSide;
    final markSize = (shortest * .34).clamp(140.0, 240.0);
    final wordSize = (markSize * .24).clamp(30.0, 50.0);

    return Scaffold(
      backgroundColor: VesperColors.bg,
      body: CallbackShortcuts(
       bindings: {
         for (final key in [
           LogicalKeyboardKey.enter,
           LogicalKeyboardKey.numpadEnter,
           LogicalKeyboardKey.select,
           LogicalKeyboardKey.gameButtonA,
           LogicalKeyboardKey.space,
           LogicalKeyboardKey.escape,
           LogicalKeyboardKey.goBack,
           LogicalKeyboardKey.browserBack,
           LogicalKeyboardKey.gameButtonB,
         ])
           SingleActivator(key, includeRepeats: false): _goHome,
       },
       child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _goHome,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final exit = _exit.value;
            return Opacity(
              opacity: 1 - exit,
              child: Transform.scale(
                scale: 1 + exit * .06,
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Opacity(
                      opacity: _mark.value,
                      child: Transform.translate(
                        offset: Offset(0, 14 * (1 - _mark.value)),
                        child: _Mark(
                          size: markSize,
                          glow: _glow.value,
                          sweep: _sweep.value,
                        ),
                      ),
                    ),
                    SizedBox(height: markSize * .14),
                    _RisingWordmark(progress: _c.value, fontSize: wordSize),
                    const SizedBox(height: 14),
                    Opacity(
                      opacity: _tagline.value,
                      child: Transform.translate(
                        offset: Offset(0, 6 * (1 - _tagline.value)),
                        child: const _SpacedText('FIND YOUR NEXT OBSESSION', spacing: 3.2),
                      ),
                    ),
                  ]),
                ),
              ),
            );
          },
        ),
      ),
       ),
      ),
    );
  }
}

class _Mark extends StatelessWidget {
  const _Mark({required this.size, required this.glow, required this.sweep});
  final double size;
  final double glow;
  final double sweep;

  @override
  Widget build(BuildContext context) {
    Widget mark = Image.asset('assets/brand/vesper_movies_mark.png', width: size, height: size);
    if (sweep > 0 && sweep < 1) {
      mark = ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (r) => LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: const [Color(0x00FFFFFF), Color(0x66FFFFFF), Color(0x00FFFFFF)],
          stops: const [.42, .5, .58],
          transform: _Shift(-r.width + sweep * r.width * 3),
        ).createShader(Offset.zero & r.size),
        child: mark,
      );
    }
    return SizedBox.square(
      dimension: size * 1.7,
      child: CustomPaint(
        painter: _GlowPainter(glow: glow),
        child: Center(child: SizedBox.square(dimension: size, child: mark)),
      ),
    );
  }
}

class _Shift extends GradientTransform {
  const _Shift(this.dx);
  final double dx;
  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) => Matrix4.translationValues(dx, 0, 0);
}

class _GlowPainter extends CustomPainter {
  _GlowPainter({required this.glow});

  final double glow;

  @override
  void paint(Canvas canvas, Size size) {
    final lit = glow.clamp(0.0, 1.0);
    final flare = (glow - 1).clamp(0.0, 1.0);
    if (lit <= .05) return;
    final center = size.center(Offset.zero);
    canvas.drawCircle(
      center,
      size.shortestSide / 2,
      Paint()
        ..shader = ui.Gradient.radial(
          center,
          size.shortestSide / 2,
          [
            const Color(0xFFFFB347).withValues(alpha: .4 * lit + .3 * flare),
            const Color(0xFFFF8A1A).withValues(alpha: .18 * lit),
            const Color(0x00FF8A1A),
          ],
          const [0, .5, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(_GlowPainter old) => old.glow != glow;
}

class _RisingWordmark extends StatelessWidget {
  const _RisingWordmark({required this.progress, required this.fontSize});
  final double progress;
  final double fontSize;

  static const _letters = ['e', 's', 'p', 'e', 'r', ' ', 'M', 'o', 'v', 'i', 'e', 's'];

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < _letters.length; i++)
          Builder(builder: (_) {
            final start = .54 + i * .018;
            final t = Curves.easeOutCubic.transform(((progress - start) / .14).clamp(0.0, 1.0));
            return Opacity(
              opacity: t,
              child: Transform.translate(
                offset: Offset(0, fontSize * .45 * (1 - t)),
                child: Text(
                  _letters[i],
                  style: TextStyle(
                    fontSize: fontSize,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.5,
                    height: 1,
                    color: VesperColors.text,
                  ),
                ),
              ),
            );
          }),
      ]);
}

class _SpacedText extends StatelessWidget {
  const _SpacedText(this.text, {required this.spacing});
  final String text;
  final double spacing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(left: spacing),
        child: Text(
          text,
          style: TextStyle(
            color: VesperColors.textFaint,
            fontSize: 11.5,
            letterSpacing: spacing,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
}
