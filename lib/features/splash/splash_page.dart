import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design/colors.dart';

class SplashPage extends StatefulWidget {
  const SplashPage({super.key, required this.onComplete, this.abbreviated = false});

  final VoidCallback onComplete;
  final bool abbreviated;

  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _identScale;
  late final Animation<double> _identOpacity;
  late final Animation<double> _bigVScale;
  late final Animation<double> _bigVOpacity;
  late final Animation<double> _wordmarkOpacity;
  late final Animation<double> _wordmarkScale;
  late final Animation<double> _zoomO;
  late final Animation<double> _wordFadeOut;
  late final Animation<double> _exit;

  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.abbreviated
          ? const Duration(milliseconds: 900)
          : const Duration(milliseconds: 2600),
    );

    _identScale = Tween<double>(begin: 0.8, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.22, curve: Curves.easeOutBack),
      ),
    );
    _identOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.14, curve: Curves.easeOut),
      ),
    );
    _bigVScale = Tween<double>(begin: 1.0, end: 0.32).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.30, 0.56, curve: Curves.easeInOutCubic),
      ),
    );
    _bigVOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.42, 0.56, curve: Curves.easeIn),
      ),
    );
    _wordmarkOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.32, 0.56, curve: Curves.easeOut),
      ),
    );
    _wordmarkScale = Tween<double>(begin: 0.92, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.32, 0.60, curve: Curves.easeOutCubic),
      ),
    );
    _wordFadeOut = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.60, 0.72, curve: Curves.easeIn),
      ),
    );
    _zoomO = Tween<double>(begin: 1.0, end: 46.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.58, 0.88, curve: Curves.easeInCubic),
      ),
    );
    _exit = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.88, 1.0, curve: Curves.easeIn),
      ),
    );

    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) _finish();
    });
    _controller.forward();
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    widget.onComplete();
  }

  void _skip() {
    if (_finished) return;
    _controller.stop();
    _finish();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  static const _wordmarkStyle = TextStyle(
    color: Colors.white,
    fontWeight: FontWeight.w900,
    fontSize: 56,
    letterSpacing: 4,
  );

  static const _subtitleStyle = TextStyle(
    color: Colors.white70,
    fontWeight: FontWeight.w700,
    fontSize: 20,
    letterSpacing: 10,
  );

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent) {
          _skip();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _skip,
        child: ColoredBox(
          color: VesperColors.canvas,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, child) {
              return Opacity(
                opacity: _exit.value,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Opacity(
                      opacity: _bigVOpacity.value,
                      child: Transform.scale(
                        scale: _identScale.value * _bigVScale.value,
                        child: Opacity(
                          opacity: _identOpacity.value,
                          child: Center(
                            child: Text(
                              'V',
                              style: _wordmarkStyle.copyWith(fontSize: 220, letterSpacing: 0),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Center(
                      child: Opacity(
                        opacity: (_wordmarkOpacity.value * _wordFadeOut.value).clamp(0.0, 1.0),
                        child: Transform.scale(
                          scale: _wordmarkScale.value,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('VESPER', style: _wordmarkStyle),
                              const SizedBox(height: 10),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('M', style: _subtitleStyle),
                                  Transform.scale(
                                    scale: _zoomO.value,
                                    child: const Text('O', style: _subtitleStyle),
                                  ),
                                  const Text('VIES', style: _subtitleStyle),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
