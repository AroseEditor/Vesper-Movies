import 'package:flutter/material.dart';

import 'common.dart' show Pressable;

Color _layer(Color base, Color on, bool hovered, bool pressed) => Color.alphaBlend(on.withValues(alpha: pressed ? .10 : (hovered ? .08 : 0)), base);

const _quick = Duration(milliseconds: 150);

enum M3Kind { filled, tonal, outlined, text }

class M3Button extends StatelessWidget {
  const M3Button({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.kind = M3Kind.filled,
    this.autofocus = false,
    this.autofocusFallback = false,
    this.railEntry = false,
    this.focusNode,
    this.expand = false,
    this.tooltip,
    this.danger = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final M3Kind kind;
  final bool autofocus, autofocusFallback, railEntry;
  final FocusNode? focusNode;

  final bool expand;
  final String? tooltip;

  final bool danger;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final (bg, fg) = switch (kind) {
      M3Kind.filled => danger ? (s.error, s.onError) : (s.primary, s.onPrimary),
      M3Kind.tonal => danger ? (s.errorContainer, s.onErrorContainer) : (s.secondaryContainer, s.onSecondaryContainer),
      M3Kind.outlined => (s.surfaceContainerHigh, danger ? s.error : s.primary),
      M3Kind.text => (Colors.transparent, danger ? s.error : s.primary),
    };
    final pad = kind == M3Kind.text ? 12.0 : (icon == null ? 24.0 : 16.0);
    return Pressable(
      onTap: onTap,
      focusNode: focusNode,
      autofocus: autofocus,
      autofocusFallback: autofocusFallback,
      railEntry: railEntry,
      tooltip: tooltip,
      focusRadius: 20,
      builder: (context, hovered, pressed) => AnimatedContainer(
        duration: _quick,
        height: 40,
        padding: EdgeInsets.only(left: pad, right: kind == M3Kind.text ? 12 : 24),
        decoration: BoxDecoration(
          color: _layer(bg, fg, hovered, pressed),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[Icon(icon, size: 18, color: fg), const SizedBox(width: 8)],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.labelLarge?.copyWith(color: fg),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum M3IconKind { standard, tonal, outlined, filled }

class M3IconButton extends StatelessWidget {
  const M3IconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.kind = M3IconKind.standard,
    this.selected = false,
    this.size = 40,
    this.focusNode,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final M3IconKind kind;

  final bool selected;
  final double size;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final (bg, fg) = selected
        ? (s.primary, s.onPrimary)
        : switch (kind) {
            M3IconKind.standard => (Colors.transparent, s.onSurfaceVariant),
            M3IconKind.outlined => (s.surfaceContainerHigh, s.onSurfaceVariant),
            M3IconKind.tonal => (s.secondaryContainer, s.onSecondaryContainer),
            M3IconKind.filled => (s.primary, s.onPrimary),
          };
    return Pressable(
      onTap: onTap,
      tooltip: tooltip,
      focusNode: focusNode,
      focusRadius: size / 2,
      builder: (context, hovered, pressed) => AnimatedContainer(
        duration: _quick,
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: _layer(bg, fg, hovered, pressed),
        ),
        child: Icon(icon, size: size * .6, color: fg),
      ),
    );
  }
}

class M3Chip extends StatelessWidget {
  const M3Chip({super.key, required this.label, required this.onTap, this.selected, this.icon, this.autofocusFallback = false, this.trailing});
  final String label;
  final VoidCallback? onTap;
  final bool? selected;
  final IconData? icon;
  final bool autofocusFallback;

  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final on = selected ?? false;
    final bg = on ? s.secondaryContainer : s.surfaceContainer;
    final fg = on ? s.onSecondaryContainer : (selected == null ? s.onSurface : s.onSurfaceVariant);
    final lead = on ? Icons.check_rounded : icon;
    return Pressable(
      onTap: onTap,
      autofocusFallback: autofocusFallback,
      focusRadius: 12,
      builder: (context, hovered, pressed) => AnimatedContainer(
        duration: _quick,
        height: 32,
        padding: EdgeInsets.only(left: lead == null ? 16 : 8, right: trailing == null ? 16 : 8),
        decoration: BoxDecoration(
          color: _layer(bg, fg, hovered, pressed),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (lead != null) ...[Icon(lead, size: 18, color: on ? fg : s.primary), const SizedBox(width: 8)],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.labelLarge?.copyWith(color: fg),
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          ],
        ),
      ),
    );
  }
}

class M3Tab extends StatelessWidget {
  const M3Tab({super.key, required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Pressable(
      onTap: onTap,
      railEntry: selected,
      focusRadius: 8,
      focusInset: const EdgeInsets.fromLTRB(-8, 4, -8, 4),
      builder: (context, hovered, pressed) => Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        color: _layer(Colors.transparent, s.onSurface, hovered, pressed),
        child: IntrinsicWidth(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                label,
                textAlign: TextAlign.center,
                style: text.titleSmall?.copyWith(color: selected ? s.primary : s.onSurfaceVariant),
              ),
              const SizedBox(height: 11),
              Container(
                height: 3,
                decoration: BoxDecoration(
                  color: selected ? s.primary : Colors.transparent,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class M3Switch extends StatelessWidget {
  const M3Switch({super.key, required this.value, required this.onChanged, this.color});
  final bool value;
  final ValueChanged<bool> onChanged;

  final Color? color;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final track = color ?? s.primary;
    final handle = color == null ? s.onPrimary : (track.computeLuminance() > .4 ? Colors.black : Colors.white);
    return Pressable(
      onTap: () => onChanged(!value),
      focusRadius: 16,
      builder: (context, hovered, pressed) {
        final d = pressed ? 28.0 : (value ? 24.0 : 16.0);
        return AnimatedContainer(
          duration: _quick,
          width: 52,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          decoration: BoxDecoration(
            color: value ? track : _layer(s.surfaceContainerHighest, s.onSurface, hovered, false),
            borderRadius: BorderRadius.circular(16),
            border: value ? null : Border.all(color: s.outline, width: 2),
          ),
          child: AnimatedContainer(
            duration: _quick,
            width: d,
            height: d,
            margin: EdgeInsets.symmetric(horizontal: value ? 0 : (pressed ? 0 : 4)),
            decoration: BoxDecoration(shape: BoxShape.circle, color: value ? handle : s.outline),
          ),
        );
      },
    );
  }
}

class M3Segments<T> extends StatelessWidget {
  const M3Segments({super.key, required this.value, required this.options, required this.label, required this.onChanged});
  final T value;
  final List<T> options;
  final String Function(T) label;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: s.outline),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, o) in options.indexed) ...[
              if (i > 0) VerticalDivider(width: 1, thickness: 1, color: s.outline),
              Pressable(
                onTap: () => onChanged(o),
                focusRadius: 4,
                builder: (context, hovered, pressed) {
                  final on = o == value;
                  final fg = on ? s.onSecondaryContainer : s.onSurface;
                  return AnimatedContainer(
                    duration: _quick,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    alignment: Alignment.center,
                    color: _layer(on ? s.secondaryContainer : Colors.transparent, fg, hovered, pressed),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (on) ...[Icon(Icons.check_rounded, size: 18, color: fg), const SizedBox(width: 8)],
                        Text(label(o), style: text.labelLarge?.copyWith(color: fg)),
                      ],
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class M3NavPill extends StatelessWidget {
  const M3NavPill({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.autofocusFallback = false,
    this.color,
  });
  final String label;
  final Widget icon;
  final bool selected;
  final VoidCallback onTap;
  final bool autofocusFallback;

  final Color? color;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final fg = selected ? s.onSecondaryContainer : (color ?? s.onSurfaceVariant);
    return Pressable(
      onTap: onTap,
      autofocusFallback: autofocusFallback,
      focusRadius: 28,
      builder: (context, hovered, pressed) => AnimatedContainer(
        duration: _quick,
        height: 56,
        padding: const EdgeInsets.only(left: 16, right: 24),
        decoration: BoxDecoration(
          color: _layer(selected ? s.secondaryContainer : Colors.transparent, fg, hovered, pressed),
          borderRadius: BorderRadius.circular(28),
        ),
        child: Row(
          children: [
            IconTheme.merge(
              data: IconThemeData(color: fg, size: 24),
              child: icon,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.labelLarge?.copyWith(color: fg, fontWeight: selected ? FontWeight.w700 : FontWeight.w500),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
