import 'package:flutter/material.dart';

import '../design/colors.dart';
import '../design/icons.dart';
import '../design/motion.dart';
import '../design/typography.dart';
import '../features/settings/settings_page.dart';
import 'destinations.dart';
import 'input_mode.dart';

class TopNavBar extends StatefulWidget {
  const TopNavBar({
    super.key,
    required this.currentIndex,
    required this.onSelect,
    required this.mode,
    this.scope,
    this.itemNodes,
  });

  final int currentIndex;
  final ValueChanged<int> onSelect;
  final InputMode mode;
  final FocusScopeNode? scope;
  final List<FocusNode>? itemNodes;

  static double heightFor(InputMode mode) => mode.isTv ? 92.0 : 76.0;

  @override
  State<TopNavBar> createState() => _TopNavBarState();
}

class _TopNavBarState extends State<TopNavBar> {
  late final FocusScopeNode _scope = widget.scope ?? FocusScopeNode(debugLabel: 'nav');

  double get _barHeight => widget.mode.isTv ? 60.0 : 50.0;

  double get _brandWidth => widget.mode.isTv ? 108.0 : 90.0;

  double get _hPadding => widget.mode.isTv ? 14.0 : 10.0;

  double get _iconSize => widget.mode.isTv ? 20.0 : 17.0;

  double _itemWidth(AppDestination destination) {
    final painter = TextPainter(
      text: TextSpan(
        text: destination.label,
        style: VesperType.bodyStrong.copyWith(
          fontSize: widget.mode.isTv ? 16 : 14,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    return _hPadding * 2 + _iconSize + 7 + painter.width;
  }

  double _pillLeft() {
    var left = 0.0;
    for (var i = 0; i < widget.currentIndex; i++) {
      left += _itemWidth(AppDestination.values[i]);
    }
    return left;
  }

  @override
  void dispose() {
    if (widget.scope == null) _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: VesperColors.surface.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: VesperColors.divider),
          ),
          child: SizedBox(
            height: _barHeight,
            child: FocusScope(
              node: _scope,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    SizedBox(
                      width: _brandWidth,
                      child: ShaderMask(
                        shaderCallback: VesperColors.brandSweep.createShader,
                        child: Text(
                          'VESPER',
                          style: TextStyle(
                            fontFamily: 'Mona Sans',
                            fontSize: widget.mode.isTv ? 20 : 17,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.2,
                            color: Colors.white,
                          ),
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.clip,
                        ),
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            AnimatedPositioned(
                              duration: const Duration(milliseconds: 500),
                              curve: VesperMotion.overshoot,
                              left: _pillLeft(),
                              width: _itemWidth(AppDestination.values[widget.currentIndex]),
                              top: 6,
                              bottom: 6,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: VesperColors.surfaceHover,
                                  borderRadius: BorderRadius.circular((_barHeight - 12) / 2),
                                ),
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (var i = 0; i < AppDestination.values.length; i++)
                                  _NavItem(
                                    destination: AppDestination.values[i],
                                    selected: i == widget.currentIndex,
                                    focusNode: widget.itemNodes?[i],
                                    tv: widget.mode.isTv,
                                    onSelect: () => widget.onSelect(i),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    _NavAction(
                      icon: VesperIcons.settings,
                      label: 'Settings',
                      tv: widget.mode.isTv,
                      onActivate: () => Navigator.of(
                        context,
                      ).push(MaterialPageRoute<void>(builder: (context) => const SettingsPage())),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatefulWidget {
  const _NavItem({
    required this.destination,
    required this.selected,
    required this.tv,
    required this.onSelect,
    this.focusNode,
  });

  final FocusNode? focusNode;
  final AppDestination destination;
  final bool selected;
  final bool tv;
  final VoidCallback onSelect;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.selected || _focused;
    final color = active ? VesperColors.textPrimary : VesperColors.textTertiary;

    return FocusableActionDetector(
      focusNode: widget.focusNode,
      onShowFocusHighlight: (value) {
        if (_focused != value) setState(() => _focused = value);
      },
      mouseCursor: SystemMouseCursors.click,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onSelect();
            return null;
          },
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onSelect,
        child: Semantics(
          label: widget.destination.label,
          selected: widget.selected,
          button: true,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: widget.tv ? 14 : 10),
            child: Center(
              widthFactor: 1,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    widget.selected ? widget.destination.activeIcon : widget.destination.icon,
                    color: widget.selected ? VesperColors.accent : color,
                    size: widget.tv ? 20 : 17,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    widget.destination.label,
                    style: VesperType.bodyStrong.copyWith(
                      color: color,
                      fontSize: widget.tv ? 16 : 14,
                      fontWeight: widget.selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.clip,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavAction extends StatefulWidget {
  const _NavAction({
    required this.icon,
    required this.label,
    required this.tv,
    required this.onActivate,
  });

  final IconData icon;
  final String label;
  final bool tv;
  final VoidCallback onActivate;

  @override
  State<_NavAction> createState() => _NavActionState();
}

class _NavActionState extends State<_NavAction> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final color = _focused ? VesperColors.textPrimary : VesperColors.textTertiary;

    return FocusableActionDetector(
      onShowFocusHighlight: (value) {
        if (_focused != value) setState(() => _focused = value);
      },
      mouseCursor: SystemMouseCursors.click,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onActivate();
            return null;
          },
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onActivate,
        child: Semantics(
          label: widget.label,
          button: true,
          child: Container(
            width: widget.tv ? 48 : 40,
            height: widget.tv ? 48 : 40,
            margin: const EdgeInsets.only(left: 4),
            decoration: BoxDecoration(
              color: _focused ? VesperColors.surfaceHover : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Icon(widget.icon, size: widget.tv ? 24 : 20, color: color),
          ),
        ),
      ),
    );
  }
}
