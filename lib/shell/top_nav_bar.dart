import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design/colors.dart';
import '../design/icons.dart';
import '../design/motion.dart';
import '../design/typography.dart';
import '../design/widgets/focusable_item.dart';
import '../features/profiles/profile_picker_page.dart';
import '../features/settings/settings_page.dart';
import '../storage/profiles.dart';
import 'destinations.dart';

// Horizontal top bar shared by desktop (Windows + Linux) and TV. Matches
// ARVIO exactly on both: profile avatar | nav items (icon+label, active gets
// a solid dark pill) | settings gear, with a live clock added on TV only.
// Touch uses BottomDock instead (see bottom_dock.dart), except in landscape
// where it uses this same bar.
class TopNavBar extends StatelessWidget {
  const TopNavBar({
    super.key,
    required this.currentIndex,
    required this.onSelect,
    this.scope,
    this.itemNodes,
    this.showClock = false,
  });

  final int currentIndex;
  final ValueChanged<int> onSelect;
  final FocusScopeNode? scope;
  final List<FocusNode>? itemNodes;
  final bool showClock;

  static const double height = 84.0;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: height,
        child: FocusScope(
          node: scope,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                const _ProfileAvatar(),
                const SizedBox(width: 24),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < AppDestination.values.length; i++)
                          _NavItem(
                            destination: AppDestination.values[i],
                            selected: i == currentIndex,
                            focusNode: itemNodes?[i],
                            onSelect: () => onSelect(i),
                          ),
                      ],
                    ),
                  ),
                ),
                if (showClock) ...[const _NavClock(), const SizedBox(width: 16)],
                _SettingsGear(
                  onActivate: () => Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (context) => const SettingsPage())),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NavClock extends StatefulWidget {
  const _NavClock();

  @override
  State<_NavClock> createState() => _NavClockState();
}

class _NavClockState extends State<_NavClock> {
  late Timer _timer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hh = _now.hour.toString().padLeft(2, '0');
    final mm = _now.minute.toString().padLeft(2, '0');
    return Text('$hh:$mm', style: VesperType.body.copyWith(color: VesperColors.textSecondary));
  }
}

class _ProfileAvatar extends ConsumerWidget {
  const _ProfileAvatar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(activeProfileDataProvider);

    return FocusableItem(
      onActivate: () =>
          Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (context) => const ProfilePickerPage())),
      borderRadius: 18,
      scaleOnFocus: false,
      semanticLabel: profile?.name ?? 'Profile',
      child: Container(
        width: 36,
        height: 36,
        decoration: const BoxDecoration(color: VesperColors.surfaceRaised, shape: BoxShape.circle),
        alignment: Alignment.center,
        child: profile == null
            ? const Icon(VesperIcons.profile, size: 18, color: VesperColors.textSecondary)
            : Text(profile.avatar, style: const TextStyle(fontSize: 18)),
      ),
    );
  }
}

class _NavItem extends StatefulWidget {
  const _NavItem({
    required this.destination,
    required this.selected,
    required this.onSelect,
    this.focusNode,
  });

  final FocusNode? focusNode;
  final AppDestination destination;
  final bool selected;
  final VoidCallback onSelect;

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _active = false;

  @override
  Widget build(BuildContext context) {
    final highlighted = widget.selected || _active;
    final textColor = highlighted ? VesperColors.textPrimary : VesperColors.textTertiary;

    return FocusableActionDetector(
      focusNode: widget.focusNode,
      onShowFocusHighlight: (value) => setState(() => _active = value),
      onShowHoverHighlight: (value) => setState(() => _active = value),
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
          child: AnimatedContainer(
            duration: VesperMotion.focusFast,
            curve: VesperMotion.easeOutArvio,
            margin: const EdgeInsets.symmetric(horizontal: 4),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: highlighted ? VesperColors.surfaceRaised : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.destination.icon, color: textColor, size: 18),
                const SizedBox(width: 8),
                Text(
                  widget.destination.label,
                  style: VesperType.bodyStrong.copyWith(
                    color: textColor,
                    fontSize: 15,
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
    );
  }
}

class _SettingsGear extends StatefulWidget {
  const _SettingsGear({required this.onActivate});

  final VoidCallback onActivate;

  @override
  State<_SettingsGear> createState() => _SettingsGearState();
}

class _SettingsGearState extends State<_SettingsGear> {
  bool _active = false;

  @override
  Widget build(BuildContext context) {
    final color = _active ? VesperColors.textPrimary : VesperColors.textTertiary;

    return FocusableActionDetector(
      onShowFocusHighlight: (value) => setState(() => _active = value),
      onShowHoverHighlight: (value) => setState(() => _active = value),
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
          label: 'Settings',
          button: true,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: _active ? VesperColors.surfaceRaised : Colors.transparent,
              shape: BoxShape.circle,
            ),
            child: Icon(VesperIcons.settings, size: 20, color: color),
          ),
        ),
      ),
    );
  }
}
