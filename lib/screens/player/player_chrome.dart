import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../dpad/dpad_seek.dart';
import '../../dpad/dpad_traversal.dart' show DpadRail;
import '../../dpad/focus_theme.dart' show FocusTheme;
import '../../dpad/focusable_wrapper.dart';
import '../../dpad/input_mode_tracker.dart';
import '../../data/sources/addons.dart' show Addon;
import '../../data/sources/badges.dart' show SourceBadge;
import '../../data/playback/intro_db.dart' show Segment;
import '../../data/playback/seek_thumbs.dart';
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart' show NetImage;
import 'sources_page.dart' show AddonLogo, BadgeRow;
import 'volume_slider.dart';
import '../../core/layout.dart';


@immutable
class PlayerChapter {
  const PlayerChapter(this.start, this.title);
  final Duration start;
  final String title;
}

String formatTime(Duration d) {
  final total = d.inSeconds < 0 ? 0 : d.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  return '$m:${s.toString().padLeft(2, '0')}';
}

PlayerChapter? _chapterAt(List<PlayerChapter> chapters, Duration at) {
  PlayerChapter? now;
  for (final c in chapters) {
    if (c.start > at) break;
    now = c;
  }
  return now;
}

class NowPlaying extends StatelessWidget {
  const NowPlaying({
    super.key,
    required this.title,
    required this.logo,
    required this.source,
    required this.onSource,
    this.episode,
    this.addon,
    this.badges = const [],
    this.phone = false,
  });
  final String title;
  final Future<String?> logo;
  final String? episode;
  final String source;
  final Addon? addon;
  final List<SourceBadge> badges;
  final VoidCallback onSource;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final name = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: phone ? 21 : 30, height: 1.1, fontWeight: FontWeight.w800, letterSpacing: -.6),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FutureBuilder<String?>(
          future: logo,
          builder: (context, snap) => snap.data == null
              ? name
              : ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: phone ? 40 : 62, maxWidth: phone ? 190 : 300),
                  child: Image(
                    image: ResizeImage.resizeIfNeeded(NetImage.decodeWidthFor(context, phone ? 190 : 300), null, CachedNetworkImageProvider(snap.data!)),
                    fit: BoxFit.contain,
                    alignment: Alignment.bottomLeft,
                    errorBuilder: (_, _, _) => name,
                  ),
                ),
        ),
        if (episode != null) ...[
          const SizedBox(height: 7),
          Text(
            episode!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: phone ? 13 : 14.5, fontWeight: FontWeight.w600, color: const Color(0xE6FFFFFF)),
          ),
        ],
        SizedBox(height: phone ? 6 : 8),
        Pressable(
          tooltip: 'Change source',
          onTap: onSource,
          builder: (context, hovered, _) => Wrap(
            spacing: 9,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (addon != null) ...[AddonLogo(addon: addon!, size: 18), const SizedBox(width: 7)],
                  Text(
                    source,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: hovered ? Colors.white : const Color(0xB3FFFFFF)),
                  ),
                  Icon(Icons.chevron_right_rounded, size: 16, color: hovered ? Colors.white : const Color(0x80FFFFFF)),
                ],
              ),
              if (badges.isNotEmpty) BadgeRow(badges: badges, height: 14),
            ],
          ),
        ),
      ],
    );
  }
}

class RailCaption extends StatelessWidget {
  const RailCaption({super.key, required this.position, required this.duration, this.chapters = const [], this.rate = 1});
  final ValueListenable<Duration> position;
  final ValueListenable<Duration> duration;
  final List<PlayerChapter> chapters;
  final double rate;

  static const _time = TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white, fontFeatures: [FontFeature.tabularFigures()]);
  static const _dim = TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Color(0x99FFFFFF), fontFeatures: [FontFeature.tabularFigures()]);

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([position, duration]),
    builder: (context, _) {
      final p = position.value, d = duration.value;
      final chapter = _chapterAt(chapters, p);
      final left = d - p;
      final ends = d > Duration.zero ? DateTime.now().add(left * (1 / (rate <= 0 ? 1 : rate))) : null;
      return Row(
        children: [
          Expanded(
            child: Text(
              chapter?.title ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xCCFFFFFF)),
            ),
          ),
          const SizedBox(width: 12),
          Text(formatTime(p), style: _time),
          Text('  /  ${formatTime(d)}', style: _dim),
          if (ends != null) Text('   ·   ends ${TimeOfDay.fromDateTime(ends).format(context)}', style: _dim),
        ],
      );
    },
  );
}

class PlayerRail extends StatefulWidget {
  const PlayerRail({
    super.key,
    required this.position,
    required this.duration,
    required this.buffered,
    required this.onSeek,
    this.chapters = const [],
    this.marks = const [],
    this.thumbs,
    this.seekSeconds = 10,
  });

  final int seekSeconds;
  final SeekThumbTrack? thumbs;
  final ValueListenable<Duration> position;
  final ValueListenable<Duration> duration;
  final ValueListenable<Duration> buffered;
  final ValueChanged<Duration> onSeek;
  final List<PlayerChapter> chapters;
  final List<Segment> marks;

  @override
  State<PlayerRail> createState() => _PlayerRailState();
}

class _PlayerRailState extends State<PlayerRail> with SingleTickerProviderStateMixin {
  late final _grow = AnimationController(vsync: this, duration: const Duration(milliseconds: 140));
  double? _hover;
  double? _drag;

  @override
  void dispose() {
    _keys.dispose();
    _grow.dispose();
    super.dispose();
  }

  void _set({double? hover, double? drag, bool clearHover = false, bool clearDrag = false}) {
    setState(() {
      if (hover != null || clearHover) _hover = hover;
      if (drag != null || clearDrag) _drag = drag;
    });
    (_hover != null || _drag != null || _focusShown) ? _grow.forward() : _grow.reverse();
  }

  bool _focused = false;
  bool get _focusShown => _focused && InputModeTracker.currentMode == InputMode.keyboard;
  late final _keys = DpadSeekKeys(
    position: () => widget.position.value,
    duration: () => widget.duration.value,
    onSeek: (to) => widget.onSeek(to),
    stepSeconds: () => widget.seekSeconds,
    onChanged: () {
      if (mounted) setState(() {});
    },
  );

  void _onFocus(bool focused) {
    _focused = focused;
    if (!focused) _keys.reset();
    _set();
  }

  void _seekTo(double f) {
    final total = widget.duration.value;
    if (total > Duration.zero) widget.onSeek(total * f);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final w = c.maxWidth;
      double at(double dx) => (dx / w).clamp(0.0, 1.0);
      final total = widget.duration.value;
      final here = total > Duration.zero && _focusShown ? ((_keys.target ?? widget.position.value).inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0) : null;
      final shown = _drag ?? _hover ?? here;
      final time = shown == null ? null : total * shown;
      final chapter = time == null ? null : _chapterAt(widget.chapters, time);
      return FocusableWrapper(
        onKeyEvent: _keys.handle,
        onFocusChange: _onFocus,
        disableScale: true,
        focusColor: const Color(0x00000000),
        borderRadius: 8,
        focusInset: const EdgeInsets.symmetric(horizontal: -8, vertical: 1),
        child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onHover: (e) => _set(hover: at(e.localPosition.dx)),
        onExit: (_) => _set(clearHover: true),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (e) => _seekTo(at(e.localPosition.dx)),
          onHorizontalDragStart: (e) => _set(drag: at(e.localPosition.dx)),
          onHorizontalDragUpdate: (e) => _set(drag: at(e.localPosition.dx)),
          onHorizontalDragEnd: (_) {
            final f = _drag;
            _set(clearDrag: true);
            if (f != null) _seekTo(f);
          },
          onHorizontalDragCancel: () => _set(clearDrag: true),
          child: SizedBox(
            height: 22,
            width: w,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _RailPainter(
                        position: widget.position,
                        duration: widget.duration,
                        buffered: widget.buffered,
                        grow: _grow,
                        chapters: widget.chapters,
                        marks: widget.marks,
                        drag: _drag,
                        focused: _focusShown,
                        ring: FocusTheme.getFocusBorderColor(context),
                        target: _focusShown && _keys.target != null && total > Duration.zero ? _keys.target!.inMilliseconds / total.inMilliseconds : null,
                      ),
                    ),
                  ),
                ),
                if (time != null && total > Duration.zero)
                  Positioned(
                    bottom: 26,
                    left: (shown! * w - 90).clamp(0.0, math.max(0.0, w - 180)),
                    width: 180,
                    child: IgnorePointer(
                      child: Center(
                        child: _RailBubble(time: time, chapter: chapter?.title, thumbs: widget.thumbs),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        ),
      );
    },
  );
}

class _RailBubble extends StatelessWidget {
  const _RailBubble({required this.time, this.chapter, this.thumbs});
  final Duration time;
  final String? chapter;
  final SeekThumbTrack? thumbs;

  @override
  Widget build(BuildContext context) {
    final cue = thumbs?.at(time);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xF20E1020),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (cue != null) ...[
            _SeekThumbFrame(track: thumbs!, cue: cue),
            const SizedBox(height: 6),
          ],
          Text(
            formatTime(time),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]),
          ),
          if (chapter != null && chapter!.isNotEmpty)
            Text(
              chapter!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: VesperDark.textDim),
            ),
        ],
      ),
    );
  }
}

class _SeekThumbFrame extends StatefulWidget {
  const _SeekThumbFrame({required this.track, required this.cue});
  final SeekThumbTrack track;
  final SeekThumbCue cue;

  @override
  State<_SeekThumbFrame> createState() => _SeekThumbFrameState();
}

class _SeekThumbFrameState extends State<_SeekThumbFrame> {
  @override
  void initState() {
    super.initState();
    _prime();
  }

  @override
  void didUpdateWidget(covariant _SeekThumbFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cue.imageUrl != widget.cue.imageUrl || oldWidget.track != widget.track) _prime();
  }

  void _prime() {
    if (widget.track.cachedImage(widget.cue.imageUrl) != null) return;
    widget.track.loadImage(widget.cue.imageUrl).then((img) {
      if (mounted && img != null) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final img = widget.track.cachedImage(widget.cue.imageUrl);
    if (img == null) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: 152,
        height: 85.5,
        child: CustomPaint(painter: SeekThumbPainter(image: img, crop: widget.cue.crop)),
      ),
    );
  }
}

class _RailPainter extends CustomPainter {
  _RailPainter({
    required this.position,
    required this.duration,
    required this.buffered,
    required this.grow,
    required this.chapters,
    required this.marks,
    required this.drag,
    this.focused = false,
    this.ring = Colors.white,
    this.target,
  }) : super(repaint: Listenable.merge([position, duration, buffered, grow]));
  final ValueListenable<Duration> position;
  final ValueListenable<Duration> duration;
  final ValueListenable<Duration> buffered;
  final Animation<double> grow;
  final List<PlayerChapter> chapters;
  final List<Segment> marks;
  final double? drag;

  final bool focused;

  final Color ring;

  final double? target;

  static const _gap = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    final total = duration.value.inMilliseconds;
    final w = size.width;
    final t = grow.value;
    final h = 5 + 4 * t;
    final y = size.height / 2;
    double x(Duration d) => total <= 0 ? 0 : (d.inMilliseconds / total).clamp(0.0, 1.0) * w;

    final points = <double>{
      if (chapters.length <= 60)
        for (final c in chapters) x(c.start),
      for (final m in marks) ...[x(m.start), if (m.end != null) x(m.end!)],
    }.where((v) => v > 0 && v < w).toList()..sort();
    final cuts = <double>[];
    for (final v in points) {
      if (cuts.isEmpty || v - cuts.last >= 4) cuts.add(v);
    }
    final path = Path();
    var from = 0.0;
    for (final cut in [...cuts, w]) {
      final to = cut == w ? w : cut - _gap / 2;
      if (to > from) path.addRRect(RRect.fromLTRBR(from, y - h / 2, to, y + h / 2, Radius.circular(h / 2)));
      from = cut + _gap / 2;
    }
    final played = drag != null ? drag! * w : (target != null ? target!.clamp(0.0, 1.0) * w : x(position.value));
    canvas.save();
    canvas.clipPath(path);
    final top = y - h / 2, bottom = y + h / 2;
    canvas.drawRect(Rect.fromLTRB(0, top, w, bottom), Paint()..color = const Color(0x38FFFFFF));
    canvas.drawRect(Rect.fromLTRB(0, top, x(buffered.value), bottom), Paint()..color = const Color(0x59FFFFFF));
    for (final m in marks) {
      canvas.drawRect(Rect.fromLTRB(x(m.start), top, m.end == null ? w : x(m.end!), bottom), Paint()..color = const Color(0x8CFFE3B8));
    }
    canvas.drawRect(
      Rect.fromLTRB(0, top, played, bottom),
      Paint()
        ..color = VesperColors.accent,
    );
    canvas.restore();
    if (focused) {
      final c = Offset(played, y);
      canvas.drawCircle(c, 14 * t, Paint()..color = VesperColors.accent.withValues(alpha: .30));
      canvas.drawCircle(c, 8 * t, Paint()..color = Colors.white);
      canvas.drawCircle(
        c,
        13 * t,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = ring,
      );
    } else if (t > 0) {
      canvas.drawCircle(Offset(played, y), 8.5 * t, Paint()..color = VesperColors.accent.withValues(alpha: .28));
      canvas.drawCircle(Offset(played, y), 5.5 * t, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_RailPainter old) => true;
}

class PlayerDock extends StatelessWidget {
  const PlayerDock({
    super.key,
    required this.paused,
    required this.seekSeconds,
    required this.volume,
    required this.subtitlesOn,
    required this.onPause,
    required this.onBack,
    required this.onForward,
    required this.onVolume,
    required this.onSubtitles,
    required this.onAudio,
    required this.onSpeed,
    required this.onSources,
    required this.onSettings,
    this.onEpisodes,
    this.onNext,
    this.onPrevious,
    this.onAspectRatio,
    this.shapeActive = false,
    this.onPip,
    this.onFullscreen,
    this.fullscreen = false,
    this.landscape = false,
    this.onRotate,
    this.showVolume = true,
    this.maxVolume = 100,
  });
  final bool paused;

  final bool showVolume;
  final int seekSeconds;
  final double volume;

  final double maxVolume;
  final bool subtitlesOn;
  final bool fullscreen;
  final bool landscape;
  final VoidCallback? onRotate;
  final VoidCallback onPause;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final ValueChanged<double> onVolume;
  final VoidCallback onSubtitles;
  final VoidCallback onAudio;
  final VoidCallback onSpeed;
  final VoidCallback onSources;
  final VoidCallback onSettings;
  final VoidCallback? onEpisodes;
  final VoidCallback? onNext;

  final VoidCallback? onPrevious;

  final VoidCallback? onPip;
  final VoidCallback? onFullscreen;
  final VoidCallback? onAspectRatio;
  final bool shapeActive;

  @override
  Widget build(BuildContext context) {
    final (back, fwd) = switch (seekSeconds) {
      5 => (Icons.replay_5_rounded, Icons.forward_5_rounded),
      10 => (Icons.replay_10_rounded, Icons.forward_10_rounded),
      30 => (Icons.replay_30_rounded, Icons.forward_30_rounded),
      _ => (Icons.fast_rewind_rounded, Icons.fast_forward_rounded),
    };
    return LayoutBuilder(
      builder: (context, c) {
        final extraWide = c.maxWidth >= 980;
        final wide = c.maxWidth >= 860;
        final mid = c.maxWidth >= 620;
        final capsule = _Capsule(
          children: [
            if (onPrevious != null && mid) _Tool(icon: Icons.skip_previous_rounded, tooltip: 'Previous episode (P)', onTap: onPrevious!),
            if (onNext != null) _Tool(icon: Icons.skip_next_rounded, tooltip: 'Next episode (N)', onTap: onNext!),
            if (onEpisodes != null) _Tool(icon: Icons.video_library_outlined, tooltip: 'Episodes (E)', onTap: onEpisodes!),
            _Tool(
              icon: subtitlesOn ? Icons.closed_caption_rounded : Icons.closed_caption_off_outlined,
              tooltip: 'Subtitles (C)',
              on: subtitlesOn,
              onTap: onSubtitles,
            ),
            if (wide) ...[
              _Tool(icon: Icons.graphic_eq_rounded, tooltip: 'Audio', onTap: onAudio),
              _Tool(icon: Icons.speed_rounded, tooltip: 'Speed', onTap: onSpeed),
              _Tool(icon: Icons.stream_rounded, tooltip: 'Sources', onTap: onSources),
            ],
            if (extraWide && onAspectRatio != null)
              _Tool(icon: Icons.aspect_ratio_rounded, tooltip: 'Aspect ratio (A)', on: shapeActive, onTap: onAspectRatio!),
            _Tool(icon: Icons.tune_rounded, tooltip: 'Settings (S)', onTap: onSettings),
            if (onRotate != null)
              _Tool(icon: landscape ? Icons.stay_current_portrait_rounded : Icons.screen_rotation_rounded, tooltip: landscape ? 'Turn upright' : 'Turn sideways', onTap: onRotate!),
            if (onPip != null && mid) _Tool(icon: Icons.picture_in_picture_alt_rounded, tooltip: 'Picture-in-picture (I)', onTap: onPip!),
            if (onFullscreen != null)
              _Tool(icon: fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded, tooltip: 'Full screen (F)', onTap: onFullscreen!),
          ],
        );
        if (!mid) {
          return SizedBox(
            height: 60,
            child: Row(
              children: [
                if (showVolume) ...[
                  _Volume(volume: volume, max: maxVolume, onVolume: onVolume, slider: false),
                  const SizedBox(width: 8),
                ],
                PlayKey(paused: paused, onTap: onPause),
                const SizedBox(width: 10),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: capsule),
                  ),
                ),
              ],
            ),
          );
        }
        return SizedBox(
          height: 60,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Row(
                children: [
                  if (showVolume) _Volume(volume: volume, max: maxVolume, onVolume: onVolume, slider: mid),
                  const Spacer(),
                  capsule,
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _Skip(icon: back, tooltip: 'Back ${seekSeconds}s', onTap: onBack),
                  const SizedBox(width: 10),
                  PlayKey(paused: paused, onTap: onPause),
                  const SizedBox(width: 10),
                  _Skip(icon: fwd, tooltip: 'Forward ${seekSeconds}s', onTap: onForward),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class TvDock extends StatelessWidget {
  const TvDock({
    super.key,
    required this.paused,
    required this.subtitlesOn,
    required this.onPause,
    required this.onSubtitles,
    required this.onAudio,
    required this.onSources,
    required this.onSettings,
    this.onInfo,
    this.onEpisodes,
    this.onNext,
    this.onPrevious,
  });
  final bool paused;
  final bool subtitlesOn;
  final VoidCallback onPause;
  final VoidCallback onSubtitles;
  final VoidCallback onAudio;
  final VoidCallback onSources;
  final VoidCallback onSettings;

  final VoidCallback? onInfo;
  final VoidCallback? onEpisodes;
  final VoidCallback? onNext;
  final VoidCallback? onPrevious;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 60,
    child: DpadRail(
      child: Row(
        children: [
        _TvKey(icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded, tooltip: 'Play / pause (Space)', onTap: onPause, first: true),
        if (onPrevious != null) _TvKey(icon: Icons.skip_previous_rounded, tooltip: 'Previous episode (P)', onTap: onPrevious!),
        if (onNext != null) _TvKey(icon: Icons.skip_next_rounded, tooltip: 'Next episode (N)', onTap: onNext!),
        if (onEpisodes != null) _TvKey(icon: Icons.video_library_outlined, tooltip: 'Episodes (E)', onTap: onEpisodes!),
        _TvKey(
          icon: subtitlesOn ? Icons.closed_caption_rounded : Icons.closed_caption_off_outlined,
          tooltip: 'Subtitles (C)',
          on: subtitlesOn,
          onTap: onSubtitles,
        ),
        _TvKey(icon: Icons.graphic_eq_rounded, tooltip: 'Audio', onTap: onAudio),
        _TvKey(icon: Icons.stream_rounded, tooltip: 'Sources', onTap: onSources),
        _TvKey(icon: Icons.tune_rounded, tooltip: 'Settings (S)', onTap: onSettings),
        if (onInfo != null) _TvKey(icon: Icons.info_outline_rounded, tooltip: 'Stream info', onTap: onInfo!),
        ],
      ),
    ),
  );
}

class _TvKey extends StatelessWidget {
  const _TvKey({required this.icon, required this.tooltip, required this.onTap, this.on = false, this.first = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool on;

  final bool first;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: Pressable(
      tooltip: tooltip,
      onTap: onTap,
      autofocus: first,
      builder: (context, lit, pressed) => AnimatedScale(
        scale: pressed ? .92 : 1,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          width: first ? 54 : 48,
          height: first ? 54 : 48,
          decoration: BoxDecoration(shape: BoxShape.circle, color: lit ? Colors.white : Colors.white.withValues(alpha: first ? .16 : 0)),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(icon, size: first ? 32 : 25, color: lit ? Colors.black : const Color(0xE6FFFFFF)),
              if (on && !lit)
                Positioned(
                  bottom: 6,
                  child: Container(width: 4, height: 4, decoration: BoxDecoration(color: VesperColors.accent, shape: BoxShape.circle)),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class PhoneTools extends StatelessWidget {
  const PhoneTools({
    super.key,
    required this.subtitlesOn,
    required this.onSubtitles,
    required this.onAudio,
    required this.onSettings,
    this.onEpisodes,
    this.onNext,
    this.onPrevious,
    this.shapeLabel,
    this.onShape,
    this.onSpeed,
    this.speedActive = false,
    this.landscape = false,
    this.onRotate,
  });
  final bool subtitlesOn;
  final VoidCallback onSubtitles;
  final VoidCallback onAudio;
  final VoidCallback onSettings;
  final VoidCallback? onEpisodes;
  final VoidCallback? onNext;

  final VoidCallback? onPrevious;

  final String? shapeLabel;

  final VoidCallback? onShape;
  final VoidCallback? onSpeed;
  final bool speedActive;

  final bool landscape;

  final VoidCallback? onRotate;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: _Capsule(
        children: [
          _Tool(icon: subtitlesOn ? Icons.closed_caption_rounded : Icons.closed_caption_off_outlined, tooltip: 'Subtitles', on: subtitlesOn, onTap: onSubtitles),
          _Tool(icon: Icons.graphic_eq_rounded, tooltip: 'Audio', onTap: onAudio),
          if (onSpeed != null) _Tool(icon: Icons.speed_rounded, tooltip: 'Speed', on: speedActive, onTap: onSpeed!),
          _Tool(icon: Icons.tune_rounded, tooltip: 'Settings', onTap: onSettings),
          if (onEpisodes != null) _Tool(icon: Icons.video_library_outlined, tooltip: 'Episodes', onTap: onEpisodes!),
          if (onPrevious != null && landscape) _Tool(icon: Icons.skip_previous_rounded, tooltip: 'Previous episode', onTap: onPrevious!),
          if (onNext != null) _Tool(icon: Icons.skip_next_rounded, tooltip: 'Next episode', onTap: onNext!),
          if (onShape != null) _Tool(icon: Icons.aspect_ratio_rounded, tooltip: 'Aspect ratio', on: shapeLabel != null, onTap: onShape!),
          if (onRotate != null)
            _Tool(icon: landscape ? Icons.stay_current_portrait_rounded : Icons.screen_rotation_rounded, tooltip: landscape ? 'Turn upright' : 'Turn sideways', onTap: onRotate!),
        ],
      ),
    ),
  );
}

class PlayKey extends StatelessWidget {
  const PlayKey({super.key, required this.paused, required this.onTap});
  final bool paused;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: 'Play / pause (Space)',
    onTap: onTap,
    autofocus: true,
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .92 : (hovered ? 1.05 : 1),
      duration: const Duration(milliseconds: 120),
      child: Container(
        width: 60,
        height: 60,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(22),
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 130),
          child: Icon(paused ? Icons.play_arrow_rounded : Icons.pause_rounded, key: ValueKey(paused), size: 36, color: Colors.black),
        ),
      ),
    ),
  );
}

class _Skip extends StatelessWidget {
  const _Skip({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tooltip,
    onTap: onTap,
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .88 : 1,
      duration: const Duration(milliseconds: 120),
      child: SizedBox.square(dimension: 46, child: Icon(icon, size: 29, color: hovered ? Colors.white : const Color(0xE6FFFFFF))),
    ),
  );
}

class _Capsule extends StatelessWidget {
  const _Capsule({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: const Color(0x29FFFFFF),
      borderRadius: BorderRadius.circular(19),
    ),
    child: Row(mainAxisSize: MainAxisSize.min, children: children),
  );
}

class _Tool extends StatelessWidget {
  const _Tool({required this.icon, required this.tooltip, required this.onTap, this.on = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool on;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tooltip,
    onTap: onTap,
    builder: (context, hovered, pressed) => AnimatedContainer(
      duration: const Duration(milliseconds: 130),
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(15),
        color: Colors.white.withValues(alpha: pressed ? .2 : (hovered ? .13 : 0)),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(icon, size: 22, color: hovered || on ? Colors.white : const Color(0xD9FFFFFF)),
          if (on)
            Positioned(
              bottom: 4,
              child: Container(
                width: 12,
                height: 3,
                decoration: BoxDecoration(color: VesperColors.accent, borderRadius: BorderRadius.circular(2)),
              ),
            ),
        ],
      ),
    ),
  );
}

class _Volume extends StatelessWidget {
  const _Volume({required this.volume, required this.max, required this.onVolume, required this.slider});
  final double volume;
  final double max;
  final ValueChanged<double> onVolume;
  final bool slider;

  @override
  Widget build(BuildContext context) {
    final v = volume;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Pressable(
          tooltip: 'Mute',
          onTap: () => onVolume(v == 0 ? 80 : 0),
          builder: (context, hovered, _) => SizedBox.square(
            dimension: 40,
            child: Icon(
              v == 0 ? Icons.volume_off_rounded : (v < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded),
              size: 24,
              color: volumeBoosted(v) ? VesperColors.accent : (hovered ? Colors.white : const Color(0xE6FFFFFF)),
            ),
          ),
        ),
        if (slider)
          SizedBox(
            width: 96,
            height: 40,
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                activeTrackColor: Colors.white,
                inactiveTrackColor: Colors.white.withValues(alpha: .25),
                thumbColor: Colors.white,
                overlayShape: SliderComponentShape.noOverlay,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
              ),
              child: ExcludeFocus(
                excluding: InputModeTracker.isKeyboardMode(context),
                child: VolumeSlider(volume: v, max: max, onChanged: onVolume),
              ),
            ),
          ),
      ],
    );
  }
}
