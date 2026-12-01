import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../design/colors.dart';
import '../../design/icons.dart';
import '../../design/typography.dart';
import '../../design/widgets/focusable_item.dart';
import '../../storage/profiles.dart';

class ProfilePickerPage extends ConsumerStatefulWidget {
  const ProfilePickerPage({super.key, this.onPicked});

  final VoidCallback? onPicked;

  @override
  ConsumerState<ProfilePickerPage> createState() => _ProfilePickerPageState();
}

class _ProfilePickerPageState extends ConsumerState<ProfilePickerPage> {
  bool _managing = false;

  Future<void> _addProfile() async {
    final controller = TextEditingController();
    var avatar = profileAvatars.first;

    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          backgroundColor: VesperColors.surface,
          title: const Text('Add profile', style: VesperType.sectionTitle),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  style: VesperType.body.copyWith(color: VesperColors.textPrimary),
                  cursorColor: VesperColors.accent,
                  decoration: const InputDecoration(
                    hintText: 'Name',
                    hintStyle: VesperType.meta,
                    enabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: VesperColors.divider),
                    ),
                    focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: VesperColors.accent),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final option in profileAvatars)
                      GestureDetector(
                        onTap: () => setDialogState(() => avatar = option),
                        child: Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: VesperColors.surfaceRaised,
                            shape: BoxShape.circle,
                            border: option == avatar
                                ? Border.all(color: VesperColors.accent, width: 2)
                                : null,
                          ),
                          child: Text(option, style: const TextStyle(fontSize: 22)),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel', style: VesperType.label),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text('Add', style: VesperType.label.copyWith(color: VesperColors.accent)),
            ),
          ],
        ),
      ),
    );

    if (created == true && controller.text.trim().isNotEmpty) {
      await ref.read(profilesProvider.notifier).add(controller.text.trim(), avatar);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profiles = ref.watch(profilesProvider);
    final activeId = ref.watch(activeProfileProvider);

    return Scaffold(
      backgroundColor: VesperColors.canvas,
      body: SafeArea(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'VESPER',
                style: VesperType.bodyStrong.copyWith(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 3,
                ),
              ),
              const SizedBox(height: 24),
              const Text("Who's watching?", style: VesperType.sectionTitle),
              const SizedBox(height: 32),
              Wrap(
                spacing: 24,
                runSpacing: 24,
                alignment: WrapAlignment.center,
                children: [
                  for (final profile in profiles)
                    _ProfileTile(
                      profile: profile,
                      selected: profile.id == activeId,
                      managing: _managing,
                      onTap: () async {
                        if (_managing) return;
                        await ref.read(activeProfileProvider.notifier).set(profile.id);
                        widget.onPicked?.call();
                        if (context.mounted) Navigator.of(context).maybePop();
                      },
                      onRemove: profiles.length > 1
                          ? () => ref.read(profilesProvider.notifier).remove(profile.id)
                          : null,
                    ),
                  _AddProfileTile(onTap: _addProfile),
                ],
              ),
              const SizedBox(height: 36),
              FocusableItem(
                onActivate: () => setState(() => _managing = !_managing),
                borderRadius: 6,
                scaleOnFocus: false,
                semanticLabel: _managing ? 'Done' : 'Manage profiles',
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                  decoration: BoxDecoration(
                    border: Border.all(color: VesperColors.divider),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    _managing ? 'Done' : 'Manage Profiles',
                    style: VesperType.button.copyWith(color: VesperColors.textPrimary),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({
    required this.profile,
    required this.selected,
    required this.managing,
    required this.onTap,
    required this.onRemove,
  });

  final Profile profile;
  final bool selected;
  final bool managing;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 96,
      child: Column(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              FocusableItem(
                onActivate: onTap,
                borderRadius: 14,
                semanticLabel: profile.name,
                child: Container(
                  width: 88,
                  height: 88,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: VesperColors.surfaceRaised,
                    borderRadius: BorderRadius.circular(14),
                    border: selected ? Border.all(color: VesperColors.accent, width: 2) : null,
                  ),
                  child: Text(profile.avatar, style: const TextStyle(fontSize: 42)),
                ),
              ),
              if (managing && onRemove != null)
                Positioned(
                  right: -6,
                  top: -6,
                  child: GestureDetector(
                    onTap: onRemove,
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: const BoxDecoration(
                        color: VesperColors.danger,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(VesperIcons.close, size: 15, color: Colors.white),
                    ),
                  ),
                ),
              if (!managing && selected)
                Positioned(
                  right: -4,
                  bottom: -4,
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: const BoxDecoration(
                      color: VesperColors.accent,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(VesperIcons.check, size: 13, color: VesperColors.canvas),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(profile.name, style: VesperType.body, maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}

class _AddProfileTile extends StatelessWidget {
  const _AddProfileTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 96,
      child: Column(
        children: [
          FocusableItem(
            onActivate: onTap,
            borderRadius: 14,
            semanticLabel: 'Add profile',
            child: Container(
              width: 88,
              height: 88,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border.all(color: VesperColors.divider),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(VesperIcons.add, size: 28, color: VesperColors.textSecondary),
            ),
          ),
          const SizedBox(height: 10),
          const Text('Add Profile', style: VesperType.body),
        ],
      ),
    );
  }
}
