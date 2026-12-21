import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show CacheExtentStyle, RenderAbstractViewport, RenderViewportBase;

import '../core/interface_scale.dart' show InterfaceScale;
import 'focus_theme.dart';

class DpadInsets extends InheritedWidget {
  const DpadInsets({super.key, required this.insets, required super.child});

  final EdgeInsets insets;

  static EdgeInsets of(BuildContext context) => context.getInheritedWidgetOfExactType<DpadInsets>()?.insets ?? EdgeInsets.zero;

  @override
  bool updateShouldNotify(DpadInsets oldWidget) => oldWidget.insets != insets;
}

class DpadRevealBlock extends StatelessWidget {
  const DpadRevealBlock({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

abstract final class DpadReveal {
  static const double margin = 12;

  static const double snapToEnd = 72;

  static final ownerReveals = Expando<bool>('ownerReveals');

  static final startsPage = Expando<bool>('startsPage');

  static final startsPageElse = Expando<bool>('startsPageElse');

  static final entersRail = Expando<bool>('entersRail');

  static Rect? _globalRect(RenderObject? object) {
    if (object is! RenderBox || !object.attached || !object.hasSize) return null;
    return MatrixUtils.transformRect(object.getTransformTo(null), Offset.zero & object.size);
  }

  static bool _carries(RenderObject? list, RenderObject? object) {
    for (RenderObject? r = object; r != null; r = r.parent) {
      if (identical(r, list)) return true;
    }
    return false;
  }

  static Rect _window(BuildContext context) {
    final view = View.maybeOf(context);
    if (view == null) return Rect.largest;
    final size = view.physicalSize / view.devicePixelRatio;
    return (DpadInsets.of(context) * InterfaceScale.factor).deflateRect(Offset.zero & size);
  }

  static Rect visibleArea(BuildContext context) {
    final object = context.findRenderObject();
    var area = _window(context);
    var scrollable = Scrollable.maybeOf(context);
    while (scrollable != null) {
      final list = scrollable.context.findRenderObject();
      final box = _globalRect(list);
      if (box != null && _carries(list, object)) area = area.intersect(box);
      scrollable = Scrollable.maybeOf(scrollable.context);
    }
    return area;
  }

  static void reveal(BuildContext context, {double alignment = 0.5, bool comfortable = false}) {
    if (!context.mounted) return;
    final object = context.findRenderObject();
    var item = _globalRect(object);
    if (item == null) return;
    final window = _window(context);

    Element? blockElement;
    context.visitAncestorElements((element) {
      if (element.widget is DpadRevealBlock) {
        blockElement = element;
        return false;
      }
      return true;
    });
    var block = _globalRect(blockElement?.findRenderObject());

    var scrollable = Scrollable.maybeOf(context);
    while (scrollable != null) {
      final position = scrollable.position;
      final list = scrollable.context.findRenderObject();
      final box = _globalRect(list);
      if (box != null && _carries(list, object) && position.hasContentDimensions && position.maxScrollExtent.isFinite && position.maxScrollExtent > position.minScrollExtent) {
        final seen = box.intersect(window);
        final vertical = position.axis == Axis.vertical;
        double delta;
        if (vertical) {
          final inThisList = blockElement != null && Scrollable.maybeOf(blockElement!) == scrollable;
          if (inThisList && block != null && block.height + margin * 2 <= seen.height) {
            delta = _towards(block.top, block.bottom, seen.top, seen.bottom, alignment, comfortable);
          } else if (inThisList && block != null && block.top < seen.top && (item!.bottom - block.top + margin * 2) <= seen.height) {
            delta = (block.top - margin) - seen.top;
          } else {
            delta = _towards(item!.top, item.bottom, seen.top, seen.bottom, alignment, comfortable);
          }
        } else {
          delta = _justEnough(item!.left, item.right, seen.left, seen.right);
        }
        if (axisDirectionIsReversed(position.axisDirection)) delta = -delta;

        final scale = InterfaceScale.factor.clamp(.5, 2.0);
        var to = (position.pixels + delta / scale).clamp(position.minScrollExtent, position.maxScrollExtent);
        if (to < position.pixels && to - position.minScrollExtent <= snapToEnd) to = position.minScrollExtent;
        if (to > position.pixels && position.maxScrollExtent - to <= snapToEnd) to = position.maxScrollExtent;
        final moved = to - position.pixels;
        if (moved.abs() > 0.5) {
          position.animateTo(
            to,
            duration: vertical ? const Duration(milliseconds: 200) : FocusTheme.navigationScrollDuration(),
            curve: Curves.easeOutCubic,
          );
          final shift = (axisDirectionIsReversed(position.axisDirection) ? moved : -moved) * scale;
          final by = vertical ? Offset(0, shift) : Offset(shift, 0);
          item = item!.shift(by);
          block = block?.shift(by);
        }
      }
      scrollable = Scrollable.maybeOf(scrollable.context);
    }
  }

  static (ScrollPosition, double)? scrollOn(BuildContext context, TraversalDirection direction) {
    if (!context.mounted) return null;
    final object = context.findRenderObject();
    final item = _globalRect(object);
    if (item == null) return null;
    final vertical = direction == TraversalDirection.up || direction == TraversalDirection.down;
    final onward = direction == TraversalDirection.down || direction == TraversalDirection.right;
    var scrollable = Scrollable.maybeOf(context);
    while (scrollable != null) {
      final position = scrollable.position;
      final list = scrollable.context.findRenderObject();
      if ((position.axis == Axis.vertical) == vertical && _carries(list, object) && position.hasContentDimensions && position.hasViewportDimension) {
        RenderViewportBase? viewport;
        for (RenderObject? r = object; r != null && !identical(r, list); r = r.parent) {
          if (r is RenderViewportBase && r.axis == position.axis) viewport = r;
        }
        final box = _globalRect(viewport);
        if (viewport != null && box != null) {
          // ignore: deprecated_member_use
          final style = viewport.cacheExtentStyle;
          // ignore: deprecated_member_use
          final extent = viewport.cacheExtent;
          final cache = style == CacheExtentStyle.viewport ? (extent ?? 0) * position.viewportDimension : (extent ?? RenderAbstractViewport.defaultCacheExtent);
          final forward = onward != axisDirectionIsReversed(position.axisDirection);
          final beyond = forward ? position.maxScrollExtent - position.pixels : position.pixels - position.minScrollExtent;
          final lead = switch (direction) {
                TraversalDirection.down => item.bottom - box.top,
                TraversalDirection.up => box.bottom - item.top,
                TraversalDirection.right => item.right - box.left,
                TraversalDirection.left => box.right - item.left,
              } /
              InterfaceScale.factor.clamp(.5, 2.0);
          final by = math.min(math.min(position.viewportDimension, beyond), lead + cache - margin);
          if (beyond > cache + 1 && by > margin) {
            final to = forward ? position.pixels + by : position.pixels - by;
            position.animateTo(
              to,
              duration: vertical ? const Duration(milliseconds: 200) : FocusTheme.navigationScrollDuration(),
              curve: Curves.easeOutCubic,
            );
            return (position, to);
          }
        }
      }
      scrollable = Scrollable.maybeOf(scrollable.context);
    }
    return null;
  }

  static double _towards(double lo, double hi, double from, double to, double alignment, bool comfortable) {
    final size = hi - lo, room = to - from;
    final inView = lo >= from + margin && hi <= to - margin;
    if (size + margin * 2 > room) return _justEnough(lo, hi, from, to);
    if (comfortable && lo >= from + room * 0.2 && hi <= to - room * 0.2) return 0;
    final delta = lo - (from + (room - size) * alignment);
    if (inView && delta.abs() < math.max(size / 2, margin)) return 0;
    return delta;
  }

  static double _justEnough(double lo, double hi, double from, double to) {
    final a = lo - margin, b = hi + margin;
    if (b - a > to - from) return a - from;
    if (a < from) return a - from;
    if (b > to) return b - to;
    return 0;
  }
}
