import 'package:flutter/material.dart';

import '../accent_color.dart';
import '../colors.dart';
import '../motion.dart';

enum FocusVisualState { none, selectedUnfocused, focused }

class FocusableItem extends StatefulWidget {
  const FocusableItem({
    super.key,
    required this.child,
    this.onActivate,
    this.onFocusChange,
    this.focusNode,
    this.autofocus = false,
    this.borderRadius = 6,
    this.scaleOnFocus = true,
    this.focusScale = VesperMotion.cardFocusScale,
    this.glow = true,
    this.selected = false,
    this.ensureVisible = true,
    this.alignment = VesperMotion.scrollIntoViewAlignment,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onActivate;
  final ValueChanged<bool>? onFocusChange;
  final FocusNode? focusNode;
  final bool autofocus;
  final double borderRadius;
  final bool scaleOnFocus;
  final double focusScale;
  final bool glow;
  final bool selected;
  final bool ensureVisible;
  final double alignment;
  final String? semanticLabel;

  @override
  State<FocusableItem> createState() => _FocusableItemState();
}

class _FocusableItemState extends State<FocusableItem> {
  bool _focused = false;
  bool _hovered = false;
  bool _pressed = false;

  FocusVisualState get _state {
    if (_focused || _hovered) return FocusVisualState.focused;
    if (widget.selected) return FocusVisualState.selectedUnfocused;
    return FocusVisualState.none;
  }

  void _handleFocusHighlight(bool value) {
    if (_focused == value) return;
    setState(() => _focused = value);
    widget.onFocusChange?.call(value);
    if (value && widget.ensureVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final object = context.findRenderObject();
        if (object == null) return;
        Scrollable.ensureVisible(
          context,
          alignment: widget.alignment,
          duration: VesperMotion.normal,
          curve: VesperMotion.enter,
        );
      });
    }
  }

  void _handleHoverHighlight(bool value) {
    if (_hovered == value) return;
    setState(() => _hovered = value);
  }

  void _activate() {
    widget.onActivate?.call();
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.borderRadius);
    final tv = MediaQuery.navigationModeOf(context) == NavigationMode.directional;
    final state = _state;
    final glow = widget.glow && !tv && state == FocusVisualState.focused;
    final scale = _pressed
        ? VesperMotion.pressScale
        : (state == FocusVisualState.focused && widget.scaleOnFocus ? widget.focusScale : 1.0);

    final ringColor = switch (state) {
      FocusVisualState.focused => VesperColors.focusRing,
      FocusVisualState.selectedUnfocused => AccentColor.of(context),
      FocusVisualState.none => Colors.transparent,
    };

    return FocusableActionDetector(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onShowFocusHighlight: _handleFocusHighlight,
      onShowHoverHighlight: _handleHoverHighlight,
      mouseCursor: widget.onActivate == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _activate();
            return null;
          },
        ),
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onActivate,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: Semantics(
          label: widget.semanticLabel,
          button: widget.onActivate != null,
          focused: _focused,
          child: AnimatedScale(
            scale: scale,
            duration: VesperMotion.focusScaleDuration,
            curve: VesperMotion.easeOutArvio,
            child: AnimatedContainer(
              duration: VesperMotion.focusFast,
              curve: VesperMotion.enter,
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(color: ringColor, width: VesperMotion.focusRingWidth),
                boxShadow: glow
                    ? const [
                        BoxShadow(
                          color: VesperColors.focusGlow,
                          blurRadius: VesperMotion.focusGlowRadius,
                          spreadRadius: 1,
                        ),
                      ]
                    : const [],
              ),
              child: ClipRRect(
                borderRadius: radius,
                clipBehavior: tv ? Clip.hardEdge : Clip.antiAlias,
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
