import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import '../../../design/colors.dart';
import '../../../design/icons.dart';
import '../../../design/typography.dart';
import '../../../design/widgets/focusable_item.dart';
import '../../../models/media.dart';
import '../../../models/release.dart';
import '../../../player/player_controller.dart';
import '../../../player/player_intents.dart';
import '../../../player/player_prefs.dart';
import '../../../player/subtitle_style.dart';
import '../../../shell/input_mode.dart';
import '../../details/playback_session.dart';

String describeAudioTrack(AudioTrack track) {
  if (track.id == 'no') return 'Off';
  if (track.id == 'auto') return 'Automatic';
  final parts = [
    track.title,
    track.language,
  ].whereType<String>().where((e) => e.trim().isNotEmpty).toList();
  if (parts.isEmpty) return 'Track ${track.id}';
  return parts.join(' - ');
}

String describeSubtitleTrack(SubtitleTrack track) {
  if (track.id == 'no') return 'Off';
  if (track.id == 'auto') return 'Automatic';
  final parts = [
    track.title,
    track.language,
  ].whereType<String>().where((e) => e.trim().isNotEmpty).toList();
  if (parts.isEmpty) return 'Track ${track.id}';
  return parts.join(' - ');
}

String describeVideoTrack(VideoTrack track) {
  if (track.id == 'no') return 'Off';
  if (track.id == 'auto') return 'Automatic';
  final height = track.h;
  if (height != null && height > 0) return '${height}p';
  final parts = [
    track.title,
    track.language,
  ].whereType<String>().where((e) => e.trim().isNotEmpty).toList();
  return parts.isEmpty ? 'Track ${track.id}' : parts.join(' - ');
}

class TrackPanel extends ConsumerWidget {
  const TrackPanel({
    super.key,
    required this.panel,
    required this.onClose,
    required this.onPanelChanged,
  });

  final PlayerPanel panel;
  final VoidCallback onClose;
  final ValueChanged<PlayerPanel> onPanelChanged;

  static String _title(PlayerPanel panel) => switch (panel) {
    PlayerPanel.settings => 'Settings',
    PlayerPanel.subtitles => 'Subtitles',
    PlayerPanel.audio => 'Audio',
    PlayerPanel.quality => 'Quality',
    PlayerPanel.speed => 'Speed',
    PlayerPanel.episodes => 'Episodes',
    PlayerPanel.none => '',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(inputModeProvider);
    final sheetWidth = mode.isTouch ? double.infinity : 420.0;

    return Align(
      alignment: mode.isTouch ? Alignment.bottomCenter : Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: sheetWidth,
          maxHeight: MediaQuery.sizeOf(context).height * (mode.isTouch ? 0.72 : 1.0),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: VesperColors.canvasDeep.withValues(alpha: 0.97),
              borderRadius: mode.isTouch
                  ? const BorderRadius.vertical(top: Radius.circular(18))
                  : null,
              border: const Border(left: BorderSide(color: VesperColors.divider)),
            ),
            child: SafeArea(
              child: FocusTraversalGroup(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _PanelHeader(title: _title(panel), onClose: onClose),
                    Flexible(
                      child: _PanelBody(panel: panel, onPanelChanged: onPanelChanged),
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

class _PanelHeader extends StatelessWidget {
  const _PanelHeader({required this.title, required this.onClose});

  final String title;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 10, 8),
      child: Row(
        children: [
          Expanded(child: Text(title, style: VesperType.sectionTitle)),
          FocusableItem(
            onActivate: onClose,
            borderRadius: 18,
            scaleOnFocus: false,
            semanticLabel: 'Close',
            child: const Padding(
              padding: EdgeInsets.all(8),
              child: Icon(VesperIcons.close, size: 22, color: VesperColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _PanelBody extends ConsumerWidget {
  const _PanelBody({required this.panel, required this.onPanelChanged});

  final PlayerPanel panel;
  final ValueChanged<PlayerPanel> onPanelChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(playerControllerProvider.notifier);
    final tracks = ref.watch(playerTracksProvider).value ?? controller.tracks;
    final player = controller.engine;
    final current = ref.watch(playerTrackProvider).value ?? player.state.track;

    return switch (panel) {
      PlayerPanel.settings => _SettingsList(onPanelChanged: onPanelChanged),
      PlayerPanel.episodes => const _EpisodesList(),
      PlayerPanel.audio => _TrackList(
        items: [
          for (final track in tracks.audio)
            _TrackEntry(
              label: describeAudioTrack(track),
              selected: track == current.audio,
              onSelect: () => controller.selectAudio(track),
            ),
        ],
        emptyMessage: 'This stream reports a single built in audio track.',
      ),
      PlayerPanel.subtitles => _SubtitleSection(tracks: tracks.subtitle),
      PlayerPanel.quality => _TrackList(
        items: [
          ..._qualityStreams(ref),
          if (tracks.video.where((t) => t.id != 'auto' && t.id != 'no').length > 1)
            for (final track in tracks.video)
              _TrackEntry(
                label: describeVideoTrack(track),
                selected: track == current.video,
                onSelect: () => controller.selectVideo(track),
              ),
        ],
        emptyMessage: 'Only one quality was found for this title.',
      ),
      PlayerPanel.speed => _SpeedList(
        controller: controller,
        current: ref.watch(playerRateProvider).value ?? player.state.rate,
      ),
      PlayerPanel.none => const SizedBox.shrink(),
    };
  }
}

List<_TrackEntry> _qualityStreams(WidgetRef ref) {
  final session = ref.watch(playbackSessionProvider);
  if (session == null || session.releases.isEmpty) return const [];
  final current = session.current;

  final best = <int, Release>{};
  for (final release in session.releases) {
    final height = release.resolution;
    final existing = best[height];
    if (existing == null) {
      best[height] = release;
      continue;
    }
    final sameSite = current != null && release.kind == current.kind;
    final existingSameSite = current != null && existing.kind == current.kind;
    if (release == current || (sameSite && !existingSameSite)) best[height] = release;
  }

  final heights = best.keys.toList()..sort((a, b) => b.compareTo(a));
  return [
    for (final height in heights)
      _TrackEntry(
        label: [
          best[height]!.quality ?? '${height}p',
          best[height]!.kind.label,
          if (best[height]!.sizeLabel.isNotEmpty) best[height]!.sizeLabel,
          ?best[height]!.language,
          ?best[height]!.rip,
        ].join('  '),
        selected: current != null && current.resolution == height,
        onSelect: () => ref.read(playbackSessionProvider.notifier).switchTo(best[height]!),
      ),
  ];
}

class _TrackEntry {
  const _TrackEntry({required this.label, required this.selected, required this.onSelect});

  final String label;
  final bool selected;
  final VoidCallback onSelect;
}

class _TrackList extends StatelessWidget {
  const _TrackList({required this.items, required this.emptyMessage});

  final List<_TrackEntry> items;
  final String emptyMessage;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(18, 24, 18, 32),
        child: Text(emptyMessage, style: VesperType.body),
      );
    }

    return ListView.builder(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 20),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return FocusableItem(
          onActivate: item.onSelect,
          borderRadius: 10,
          scaleOnFocus: false,
          semanticLabel: item.label,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    item.label,
                    style: VesperType.bodyStrong.copyWith(
                      color: item.selected ? VesperColors.accent : VesperColors.textPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (item.selected)
                  const Icon(VesperIcons.check, size: 19, color: VesperColors.accent),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SpeedList extends StatelessWidget {
  const _SpeedList({required this.controller, required this.current});

  final PlayerControllerNotifier controller;
  final double current;

  static const _rates = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

  @override
  Widget build(BuildContext context) {
    return _TrackList(
      items: [
        for (final rate in _rates)
          _TrackEntry(
            label: rate == 1.0 ? 'Normal' : '${rate}x',
            selected: (current - rate).abs() < 0.01,
            onSelect: () => controller.setSpeed(rate),
          ),
      ],
      emptyMessage: '',
    );
  }
}

class _SubtitleSection extends ConsumerWidget {
  const _SubtitleSection({required this.tracks});

  final List<SubtitleTrack> tracks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(playerControllerProvider.notifier);
    final style = ref.watch(playerControllerProvider.select((s) => s.subtitleStyle));
    final external = ref.watch(playerControllerProvider.select((s) => s.externalSubtitles));
    final selected =
        (ref.watch(playerTrackProvider).value ?? controller.engine.state.track).subtitle;

    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 24),
      children: [
        if (external.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(10, 4, 10, 6),
            child: Text('From this source', style: VesperType.label),
          ),
          for (final option in external)
            _SubtitleRow(
              label: option.name,
              selected: selected.uri && selected.id == option.url,
              onSelect: () => controller.selectExternalSubtitle(option, remember: true),
            ),
          _SubtitleRow(
            label: 'Off',
            selected: selected.id == 'no',
            onSelect: controller.clearSubtitles,
          ),
          const SizedBox(height: 10),
          const Divider(height: 1, color: VesperColors.divider),
          const Padding(
            padding: EdgeInsets.fromLTRB(10, 12, 10, 6),
            child: Text('Embedded in the file', style: VesperType.label),
          ),
        ],
        for (final track in tracks)
          FocusableItem(
            onActivate: () => controller.selectSubtitle(track),
            borderRadius: 10,
            scaleOnFocus: false,
            semanticLabel: describeSubtitleTrack(track),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      describeSubtitleTrack(track),
                      style: VesperType.bodyStrong.copyWith(
                        color: track == selected ? VesperColors.accent : VesperColors.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (track == selected)
                    const Icon(VesperIcons.check, size: 19, color: VesperColors.accent),
                ],
              ),
            ),
          ),
        const SizedBox(height: 10),
        const Divider(height: 1, color: VesperColors.divider),
        const SizedBox(height: 14),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 10),
          child: Text('Appearance', style: VesperType.label),
        ),
        const SizedBox(height: 8),
        _OptionRow(
          label: 'Size',
          value: style.size.label,
          onPrevious: () => _cycleSize(controller, style, -1),
          onNext: () => _cycleSize(controller, style, 1),
        ),
        _OptionRow(
          label: 'Colour',
          value: style.colour.label,
          onPrevious: () => _cycleColour(controller, style, -1),
          onNext: () => _cycleColour(controller, style, 1),
        ),
        _OptionRow(
          label: 'Background',
          value: style.background.label,
          onPrevious: () => _cycleBackground(controller, style, -1),
          onNext: () => _cycleBackground(controller, style, 1),
        ),
        _OptionRow(
          label: 'Position',
          value: '${style.position}',
          onPrevious: () =>
              controller.applySubtitleStyle(style.copyWith(position: style.position - 5)),
          onNext: () => controller.applySubtitleStyle(style.copyWith(position: style.position + 5)),
        ),
        _OptionRow(
          label: 'Delay',
          value: '${(style.delayMs / 1000).toStringAsFixed(1)}s',
          onPrevious: () => controller.nudgeSubtitleDelay(-100),
          onNext: () => controller.nudgeSubtitleDelay(100),
        ),
      ],
    );
  }

  void _cycleSize(PlayerControllerNotifier controller, SubtitleStyle style, int delta) {
    const values = SubtitleSize.values;
    final next = (values.indexOf(style.size) + delta + values.length) % values.length;
    controller.applySubtitleStyle(style.copyWith(size: values[next]));
  }

  void _cycleColour(PlayerControllerNotifier controller, SubtitleStyle style, int delta) {
    const values = SubtitleColour.values;
    final next = (values.indexOf(style.colour) + delta + values.length) % values.length;
    controller.applySubtitleStyle(style.copyWith(colour: values[next]));
  }

  void _cycleBackground(PlayerControllerNotifier controller, SubtitleStyle style, int delta) {
    const values = SubtitleBackground.values;
    final next = (values.indexOf(style.background) + delta + values.length) % values.length;
    controller.applySubtitleStyle(style.copyWith(background: values[next]));
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.label,
    required this.value,
    required this.onPrevious,
    required this.onNext,
  });

  final String label;
  final String value;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: Row(
        children: [
          Expanded(child: Text(label, style: VesperType.body)),
          _Stepper(icon: VesperIcons.chevronLeft, onTap: onPrevious, label: 'Decrease $label'),
          SizedBox(
            width: 92,
            child: Text(
              value,
              textAlign: TextAlign.center,
              style: VesperType.bodyStrong,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          _Stepper(icon: VesperIcons.chevronRight, onTap: onNext, label: 'Increase $label'),
        ],
      ),
    );
  }
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.icon, required this.onTap, required this.label});

  final IconData icon;
  final VoidCallback onTap;
  final String label;

  @override
  Widget build(BuildContext context) {
    return FocusableItem(
      onActivate: onTap,
      borderRadius: 14,
      scaleOnFocus: false,
      semanticLabel: label,
      child: Container(
        width: 30,
        height: 30,
        decoration: const BoxDecoration(color: VesperColors.surface, shape: BoxShape.circle),
        child: Icon(icon, size: 18, color: VesperColors.textSecondary),
      ),
    );
  }
}

class _SubtitleRow extends StatelessWidget {
  const _SubtitleRow({required this.label, required this.selected, required this.onSelect});

  final String label;
  final bool selected;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    return FocusableItem(
      onActivate: onSelect,
      borderRadius: 10,
      scaleOnFocus: false,
      semanticLabel: label,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: VesperType.bodyStrong.copyWith(
                  color: selected ? VesperColors.accent : VesperColors.textPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (selected) const Icon(VesperIcons.check, size: 19, color: VesperColors.accent),
          ],
        ),
      ),
    );
  }
}

T _cycle<T>(List<T> values, T current, int delta) {
  final next = (values.indexOf(current) + delta + values.length) % values.length;
  return values[next];
}

const _sleepOptions = [null, 15, 30, 45, 60, 90];

Duration? _cycleSleep(Duration? current, int delta) {
  final minutes = current?.inMinutes;
  final index = _sleepOptions.indexOf(minutes);
  final next = ((index < 0 ? 0 : index) + delta + _sleepOptions.length) % _sleepOptions.length;
  final value = _sleepOptions[next];
  return value == null ? null : Duration(minutes: value);
}

class _SettingsList extends ConsumerWidget {
  const _SettingsList({required this.onPanelChanged});

  final ValueChanged<PlayerPanel> onPanelChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(playerControllerProvider.notifier);
    final session = ref.watch(playbackSessionProvider);
    final rate = ref.watch(playerRateProvider).value ?? controller.engine.state.rate;
    final sleepFor = ref.watch(playerControllerProvider.select((s) => s.sleepFor));
    final skipLength = ref.watch(skipLengthProvider);
    final autoplay = ref.watch(autoplayNextEpisodeProvider);
    final videoFit = ref.watch(videoFitProvider);
    final volumeBoost = ref.watch(volumeBoostProvider);
    final desktop = !Platform.isAndroid;

    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 20),
      children: [
        _SettingsRow(
          icon: VesperIcons.quality,
          label: 'Quality',
          value: session?.current?.quality ?? 'Auto',
          onTap: () => onPanelChanged(PlayerPanel.quality),
        ),
        _SettingsRow(
          icon: VesperIcons.speed,
          label: 'Speed',
          value: (rate - 1.0).abs() < 0.01 ? 'Normal' : '${rate}x',
          onTap: () => onPanelChanged(PlayerPanel.speed),
        ),
        _SettingsRow(
          icon: VesperIcons.skipLength,
          label: 'Skip length',
          value: skipLength.label,
          trailing: _CycleStepper(
            value: skipLength.label,
            onPrevious: () => ref
                .read(skipLengthProvider.notifier)
                .set(_cycle(SkipLength.values, skipLength, -1)),
            onNext: () =>
                ref.read(skipLengthProvider.notifier).set(_cycle(SkipLength.values, skipLength, 1)),
          ),
        ),
        _SettingsRow(
          icon: VesperIcons.sleepTimer,
          label: 'Sleep timer',
          value: sleepFor == null ? 'Off' : '${sleepFor.inMinutes} min',
          trailing: _CycleStepper(
            value: sleepFor == null ? 'Off' : '${sleepFor.inMinutes} min',
            onPrevious: () => controller.setSleepTimer(_cycleSleep(sleepFor, -1)),
            onNext: () => controller.setSleepTimer(_cycleSleep(sleepFor, 1)),
          ),
        ),
        _SettingsRow(
          icon: VesperIcons.autoplay,
          label: 'Autoplay next episode',
          value: autoplay ? 'On' : 'Off',
          trailing: Switch(
            value: autoplay,
            activeThumbColor: VesperColors.accent,
            onChanged: (_) => ref.read(autoplayNextEpisodeProvider.notifier).toggle(),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Divider(height: 1, color: VesperColors.divider),
        ),
        _SettingsRow(
          icon: VesperIcons.subtitles,
          label: 'Subtitle appearance',
          value: '',
          onTap: () => onPanelChanged(PlayerPanel.subtitles),
        ),
        _SettingsRow(
          icon: VesperIcons.sound,
          label: 'Sound',
          value: '',
          onTap: () => onPanelChanged(PlayerPanel.audio),
        ),
        if (desktop) ...[
          _SettingsRow(
            icon: VesperIcons.videoFit,
            label: 'Video fit',
            value: videoFit.label,
            trailing: _CycleStepper(
              value: videoFit.label,
              onPrevious: () =>
                  ref.read(videoFitProvider.notifier).set(_cycle(VideoFit.values, videoFit, -1)),
              onNext: () =>
                  ref.read(videoFitProvider.notifier).set(_cycle(VideoFit.values, videoFit, 1)),
            ),
          ),
          _SettingsRow(
            icon: VesperIcons.volumeBoost,
            label: 'Volume boost',
            value: volumeBoost ? 'On' : 'Off',
            trailing: Switch(
              value: volumeBoost,
              activeThumbColor: VesperColors.accent,
              onChanged: (_) => ref.read(volumeBoostProvider.notifier).toggle(),
            ),
          ),
        ],
      ],
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.label,
    required this.value,
    this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Icon(icon, size: 20, color: VesperColors.textSecondary),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              label,
              style: VesperType.bodyStrong,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (trailing != null)
            trailing!
          else ...[
            if (value.isNotEmpty)
              Text(value, style: VesperType.body.copyWith(color: VesperColors.textTertiary)),
            if (onTap != null) ...[
              const SizedBox(width: 2),
              const Icon(VesperIcons.chevronRight, size: 18, color: VesperColors.textTertiary),
            ],
          ],
        ],
      ),
    );
    if (onTap == null) return content;
    return FocusableItem(
      onActivate: onTap,
      borderRadius: 10,
      scaleOnFocus: false,
      semanticLabel: label,
      child: content,
    );
  }
}

class _CycleStepper extends StatelessWidget {
  const _CycleStepper({required this.value, required this.onPrevious, required this.onNext});

  final String value;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Stepper(icon: VesperIcons.chevronLeft, onTap: onPrevious, label: 'Previous'),
        SizedBox(
          width: 60,
          child: Text(
            value,
            textAlign: TextAlign.center,
            style: VesperType.body.copyWith(color: VesperColors.textTertiary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        _Stepper(icon: VesperIcons.chevronRight, onTap: onNext, label: 'Next'),
      ],
    );
  }
}

class _EpisodesList extends ConsumerStatefulWidget {
  const _EpisodesList();

  @override
  ConsumerState<_EpisodesList> createState() => _EpisodesListState();
}

class _EpisodesListState extends ConsumerState<_EpisodesList> {
  int? _season;

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(playbackSessionProvider);
    if (session == null || session.seasons.isEmpty) return const SizedBox.shrink();

    final seasonNo = _season ?? session.season;
    final season = session.seasons.firstWhere(
      (s) => s.number == seasonNo,
      orElse: () => session.seasons.first,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (session.seasons.length > 1)
          SizedBox(
            height: 38,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              itemCount: session.seasons.length,
              separatorBuilder: (context, index) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final entry = session.seasons[index];
                final selected = entry.number == season.number;
                return FocusableItem(
                  onActivate: () => setState(() => _season = entry.number),
                  borderRadius: 14,
                  scaleOnFocus: false,
                  semanticLabel: 'Season ${entry.number}',
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: selected ? VesperColors.accent : VesperColors.surface,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      'Season ${entry.number}',
                      style: VesperType.label.copyWith(
                        color: selected ? VesperColors.canvas : VesperColors.textSecondary,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        const SizedBox(height: 4),
        Flexible(
          child: ListView.builder(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 20),
            itemCount: season.episodes.length,
            itemBuilder: (context, index) {
              final episode = season.episodes[index];
              final playing = season.number == session.season && episode.number == session.episode;
              return _EpisodeRow(
                episode: episode,
                playing: playing,
                onSelect: () => ref
                    .read(playbackSessionProvider.notifier)
                    .playEpisode(season.number, episode.number),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({required this.episode, required this.playing, required this.onSelect});

  final Episode episode;
  final bool playing;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    return FocusableItem(
      onActivate: onSelect,
      borderRadius: 12,
      scaleOnFocus: false,
      semanticLabel: episode.title ?? 'Episode ${episode.number}',
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: playing ? VesperColors.surfaceHover : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 108,
                height: 64,
                child: episode.stillUrl == null
                    ? const ColoredBox(color: VesperColors.surface)
                    : CachedNetworkImage(
                        imageUrl: episode.stillUrl!,
                        fit: BoxFit.cover,
                        errorWidget: (context, _, error) =>
                            const ColoredBox(color: VesperColors.surface),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${episode.number}  ${episode.title ?? 'Episode ${episode.number}'}',
                    style: VesperType.bodyStrong.copyWith(
                      color: playing ? VesperColors.accent : VesperColors.textPrimary,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (episode.runtimeMinutes != null) ...[
                    const SizedBox(height: 2),
                    Text('${episode.runtimeMinutes} min', style: VesperType.meta),
                  ],
                  if (episode.overview != null && episode.overview!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      episode.overview!,
                      style: VesperType.meta,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
