import 'package:flutter/material.dart';

import 'dart:math' as math;

import '../../core/theme.dart';
import '../../dpad/dpad_traversal.dart';
import '../../widgets/common.dart' show EdgeFade;
import 'player_menus.dart' show MenuInk, MenuScroll;


class TvMenuScope extends InheritedWidget {
  const TvMenuScope({super.key, this.start = true, required super.child});

  final bool start;

  static TvMenuScope? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<TvMenuScope>();

  static bool isIn(BuildContext context) => maybeOf(context) != null;

  @override
  bool updateShouldNotify(TvMenuScope old) => old.start != start;
}

class TvMenuShade extends StatelessWidget {
  const TvMenuShade({super.key});

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: [Color(0xEB000000), Color(0xD1000000), Color(0xA8000000), Color(0x6B000000)],
        stops: [0, .3, .62, 1],
      ),
    ),
  );
}

class TvMenuScreen extends StatelessWidget {
  const TvMenuScreen({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const TvMenuShade(),
      Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () {}, child: child)),
    ],
  );
}

class TvMenuFrame extends StatelessWidget {
  const TvMenuFrame({super.key, required this.title, this.detail, required this.child});

  final String title;

  final String? detail;

  final Widget child;

  static const edge = EdgeInsets.fromLTRB(48, 28, 48, 72);

  @override
  Widget build(BuildContext context) {
    final detail = this.detail?.trim() ?? '';
    return Padding(
      padding: edge + MediaQuery.paddingOf(context),
      child: Align(
        alignment: Alignment.bottomLeft,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 13, bottom: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(title, style: const TextStyle(fontSize: 26, height: 1.1, fontWeight: FontWeight.w800, letterSpacing: -.6, color: MenuInk.title)),
                  if (detail.isNotEmpty) ...[
                    const SizedBox(width: 14),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: MenuInk.dim)),
                    ),
                  ],
                ],
              ),
            ),
            Flexible(child: child),
          ],
        ),
      ),
    );
  }
}

class TvRails extends StatelessWidget {
  const TvRails(this.rails, {super.key});
  final List<Widget> rails;

  static const gap = 14.0;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (var i = 0; i < rails.length; i++) ...[
        if (i > 0) const SizedBox(width: gap),
        rails[i],
      ],
    ],
  );
}

class TvRail extends StatelessWidget {
  const TvRail({super.key, required this.title, required this.width, required this.children, this.count})
    : itemCount = null,
      itemBuilder = null,
      itemExtent = null,
      startAt = 0;

  const TvRail.lazy({
    super.key,
    required this.title,
    required this.width,
    required int this.itemCount,
    required NullableIndexedWidgetBuilder this.itemBuilder,
    required double this.itemExtent,
    this.startAt = 0,
    this.count,
  }) : children = const [];

  final String title;
  final double width;
  final List<Widget> children;
  final int? itemCount;
  final NullableIndexedWidgetBuilder? itemBuilder;
  final double? itemExtent;
  final int startAt;

  final int? count;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(13, 0, 12, 6),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  title.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 1.3, color: MenuInk.faint),
                ),
              ),
              if (count != null) ...[const SizedBox(width: 8), TvCount(count!)],
            ],
          ),
        ),
        Flexible(
          child: DpadRail(
            axis: Axis.vertical,
            child: itemBuilder == null
                ? MenuScroll(padding: const EdgeInsets.fromLTRB(0, 0, 0, 10), children: children)
                : _LazyRows(count: itemCount!, extent: itemExtent!, startAt: startAt, builder: itemBuilder!),
          ),
        ),
      ],
    ),
  );
}

class _LazyRows extends StatefulWidget {
  const _LazyRows({required this.count, required this.extent, required this.startAt, required this.builder});
  final int count;
  final double extent;
  final int startAt;
  final NullableIndexedWidgetBuilder builder;

  @override
  State<_LazyRows> createState() => _LazyRowsState();
}

class _LazyRowsState extends State<_LazyRows> {
  late final _scroll = ScrollController(initialScrollOffset: math.max(0, widget.startAt) * widget.extent);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EdgeFade(
    shader: (r) => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: const [Color(0x00FFFFFF), Colors.white, Colors.white, Color(0x00FFFFFF)],
      stops: [0, math.min(.2, 8 / r.height), math.max(.8, 1 - 20 / r.height), 1],
    ).createShader(r),
    child: ListView.builder(
      controller: _scroll,
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: 10),
      itemExtent: widget.extent,
      itemCount: widget.count,
      itemBuilder: widget.builder,
    ),
  );
}

class TvCount extends StatelessWidget {
  const TvCount(this.count, {super.key, this.lit = false});
  final int count;

  final bool lit;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
    decoration: BoxDecoration(
      color: lit ? VesperColors.accent.withValues(alpha: .22) : const Color(0x1FFFFFFF),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      '$count',
      style: TextStyle(fontSize: 10.5, height: 1.35, fontWeight: FontWeight.w700, color: lit ? VesperColors.accent : MenuInk.dim, fontFeatures: const [FontFeature.tabularFigures()]),
    ),
  );
}

class TvNote extends StatelessWidget {
  const TvNote(this.text, {super.key, this.busy = false});
  final String text;

  final bool busy;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(13, 8, 12, 10),
    child: Row(
      children: [
        if (busy) ...[
          const SizedBox.square(dimension: 13, child: CircularProgressIndicator(strokeWidth: 1.6, color: MenuInk.body)),
          const SizedBox(width: 11),
        ],
        Expanded(child: Text(text, style: const TextStyle(fontSize: 12.5, height: 1.35, color: MenuInk.dim))),
      ],
    ),
  );
}
