import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/nav.dart' show rootNavigatorKey;
import '../../dpad/dpad_traversal.dart';
import '../player/player_page.dart' show MiniPlayer;

class FloatingLayer {
  static OverlayEntry? _entry;

  static final Listenable changes = MiniPlayer.session;

  static bool get showing => MiniPlayer.session.value != null;

  static final region = DpadRegionNode(debugLabel: 'floating', onExit: (d) => d == TraversalDirection.left && (onLeave?.call() ?? false));

  static bool Function()? onLeave;

  static bool enter() => showing && Dpad.enter(region);

  static void attach() {
    if (_entry != null) return;
    final overlay = rootNavigatorKey.currentState?.overlay;
    if (overlay == null) return;
    overlay.insert(_entry = OverlayEntry(builder: (_) => const _Floating()));
  }

  static void detach() {
    _entry?.remove();
    _entry = null;
  }
}

class _Floating extends StatefulWidget {
  const _Floating();

  @override
  State<_Floating> createState() => _FloatingState();
}

class _FloatingState extends State<_Floating> {
  static Alignment _playerAt = const Alignment(1, -.86);

  late final _all = MiniPlayer.session;

  @override
  void initState() {
    super.initState();
    _all.addListener(_changed);
  }

  @override
  void dispose() {
    _all.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  static Alignment _dragged(Alignment at, Offset by, Size area, Size size) {
    final w = area.width - size.width, h = area.height - size.height;
    return Alignment(
      w <= 0 ? at.x : (at.x + 2 * by.dx / w).clamp(-1.0, 1.0),
      h <= 0 ? at.y : (at.y + 2 * by.dy / h).clamp(-1.0, 1.0),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = MiniPlayer.session.value;
    if (session == null) return const SizedBox.shrink();

    final mq = MediaQuery.of(context);
    final phone = mq.size.width < 640;
    final edge = phone ? 8.0 : 20.0;
    final margin = EdgeInsets.fromLTRB(
      mq.padding.left + edge,
      Layout.windowChrome(context) + edge,
      mq.padding.right + edge,
      mq.viewInsets.bottom > 0 ? mq.viewInsets.bottom + 8 : mq.padding.bottom + edge,
    );
    final area = Size(math.max(0, mq.size.width - margin.horizontal), math.max(0, mq.size.height - margin.vertical));

    Widget place(Alignment at, Widget child) => Positioned.fill(
      child: Padding(
        padding: margin,
        child: Align(alignment: at, child: child),
      ),
    );

    final w = math.min(area.width, phone ? math.min(250.0, area.width * .62) : (mq.size.width < 1100 ? 320.0 : 400.0));
    final size = Size(w, w * 9 / 16);
    final player = GestureDetector(
      onPanUpdate: (d) => setState(() => _playerAt = _dragged(_playerAt, d.delta, area, size)),
      child: Container(
        width: size.width,
        height: size.height,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: session.view(mini: true),
        ),
      ),
    );

    return DpadRegion(
      node: FloatingLayer.region,
      child: Stack(
        children: [place(_playerAt, player)],
      ),
    );
  }
}
