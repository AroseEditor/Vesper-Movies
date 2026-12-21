import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/nav.dart';
import '../core/theme.dart';
import '../data/app_settings.dart';
import '../data/playback/audio_focus.dart';
import '../data/audiobooks/audiobook_player.dart';
import '../data/music/music_player.dart';
import '../data/radio/radio_library.dart';
import '../data/radio/radio_player.dart';
import '../models/audiobook/audiobook_model.dart';
import '../dpad/dpad_seek.dart';
import '../core/platform/platform_detector.dart' show PlatformDetector;
import '../screens/audiobooks/audiobook_player_page.dart';
import '../screens/radio/radio_page.dart';
import 'common.dart';
import 'media_rows.dart';
import 'music_widgets.dart';
import 'section_chrome.dart';

class SeekBar extends StatefulWidget {
  const SeekBar({super.key, required this.position, required this.duration, required this.onSeek});
  final ValueListenable<Duration> position;
  final ValueListenable<Duration> duration;
  final ValueChanged<Duration> onSeek;

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar> {
  double? _drag;

  @override
  Widget build(BuildContext context) => DpadSeekStop(
        position: () => widget.position.value,
        duration: () => widget.duration.value,
        onSeek: (to) => widget.onSeek(to),
        stepSeconds: () => AppSettings.seekSeconds.value,
        builder: _bar,
      );

  Widget _bar(BuildContext context, Duration? sentTo) => ValueListenableBuilder<Duration>(
        valueListenable: widget.duration,
        builder: (context, total, _) => ValueListenableBuilder<Duration>(
          valueListenable: widget.position,
          builder: (context, pos, _) {
            final max = total.inMilliseconds.toDouble().clamp(1.0, double.infinity);
            final value = (_drag ?? sentTo?.inMilliseconds.toDouble() ?? pos.inMilliseconds.toDouble()).clamp(0.0, max);
            final left = Duration(milliseconds: (max - value).round());
            final style = TextStyle(fontSize: 11.5, color: VesperColors.textDim, fontFeatures: [FontFeature.tabularFigures()]);
            return Column(children: [
              SliderTheme(
                data: SliderThemeData(
                  trackHeight: 4,
                  activeTrackColor: VesperColors.accent,
                  inactiveTrackColor: VesperColors.ink.withValues(alpha: .14),
                  thumbColor: Colors.white,
                  overlayColor: VesperColors.accent.withValues(alpha: .15),
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                ),
                child: Slider(
                  value: value,
                  max: max,
                  onChanged: total == Duration.zero ? null : (v) => setState(() => _drag = v),
                  onChangeEnd: (v) {
                    widget.onSeek(Duration(milliseconds: v.round()));
                    setState(() => _drag = null);
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(children: [
                  Text(fmtClock(Duration(milliseconds: value.round())), style: style),
                  const Spacer(),
                  Text(total == Duration.zero ? '--:--' : '-${fmtClock(left)}', style: style),
                ]),
              ),
            ]);
          },
        ),
      );
}

class BookCard extends StatelessWidget {
  const BookCard({super.key, required this.book, required this.onTap, this.progress, this.onRemove});
  final Audiobook book;
  final VoidCallback onTap;
  final BookProgress? progress;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final p = progress;
    return OutlineCard(
      label: book.title,
      onTap: onTap,
      onLongPress: onRemove,
      builder: (hovered) => Stack(fit: StackFit.expand, children: [
        Hero(tag: 'book/${book.uuid}', child: NetImage(url: book.coverImage, fallback: Icons.headphones_rounded)),
        AnimatedOpacity(
          opacity: hovered ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.center, colors: [Color(0xF0000000), Color(0x00000000)]),
            ),
          ),
        ),
        Positioned(
          left: 10,
          right: 10,
          bottom: p == null ? 9 : 12,
          child: AnimatedOpacity(
            opacity: hovered ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: AnimatedSlide(
              offset: Offset(0, hovered ? 0 : .3),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(book.title,
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, height: 1.2)),
                const SizedBox(height: 3),
                Text(
                  p != null ? '${p.chapterTitle ?? 'Chapter ${p.chapter + 1}'} · ${fmtClock(p.position)}' : (book.author ?? ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.5, color: VesperColors.textDim),
                ),
              ]),
            ),
          ),
        ),
        if (book.source.isNotEmpty)
          Positioned(top: 7, left: 7, child: SourceBadge(book.source)),
        if (onRemove != null && hovered)
          Positioned(
            top: 6,
            right: 6,
            child: Pressable(
              tooltip: 'Remove from Continue listening',
              onTap: onRemove!,
              focusable: false,
              builder: (context, h, _) => AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 28,
                height: 28,
                decoration: BoxDecoration(shape: BoxShape.circle, color: h ? Colors.white : Colors.black.withValues(alpha: .6)),
                child: Icon(Icons.close_rounded, size: 16, color: h ? Colors.black : Colors.white),
              ),
            ),
          ),
        if (p != null)
          Positioned(left: 0, right: 0, bottom: 0, child: SizedBox(height: 3, child: ColoredBox(color: VesperColors.accent))),
      ]),
    );
  }
}

class SourceBadge extends StatelessWidget {
  const SourceBadge(this.source, {super.key});
  final String source;

  @override
  Widget build(BuildContext context) => source.isEmpty
      ? const SizedBox.shrink()
      : Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: .6), borderRadius: BorderRadius.circular(4)),
          child: Text(source.toUpperCase(), style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, letterSpacing: .4)),
        );
}

class ActiveMiniPlayer extends StatelessWidget {
  const ActiveMiniPlayer({super.key, this.radioOnScreen = false});

  final bool radioOnScreen;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Object?>(
        valueListenable: AudioFocus.owner,
        builder: (context, owner, _) => ListenableBuilder(
          listenable: Listenable.merge([AudiobookPlayer.instance, RadioPlayer.instance]),
          builder: (context, _) {
            final book = AudiobookPlayer.instance.book != null;
            final radio = RadioPlayer.instance.current != null;
            final music = MusicPlayer.instance.current != null;
            final showRadio = radio && (identical(owner, RadioPlayer.instance) || (!book && !music));
            final showBook = !showRadio && book && (identical(owner, AudiobookPlayer.instance) || !music);
            return AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              child: showRadio
                  ? (radioOnScreen ? const SizedBox.shrink(key: ValueKey('none')) : const RadioMiniBar(key: ValueKey('radio')))
                  : (showBook ? const BookMiniBar(key: ValueKey('book')) : const MiniPlayer(key: ValueKey('music'))),
            );
          },
        ),
      );
}

class RadioMiniBar extends StatelessWidget {
  const RadioMiniBar({super.key});

  static final pagesOpen = ValueNotifier(0);

  @override
  Widget build(BuildContext context) {
    final p = RadioPlayer.instance;
    final st = p.current;
    if (st == null) return const SizedBox.shrink();
    final sub = p.error ?? (p.liveTrack?.trim().isNotEmpty == true ? p.liveTrack!.trim() : st.subtitle);

    return Pressable(
      onTap: () {
        pagesOpen.value++;
        Navigator.of(context).push(ShellRoute(child: const RadioPage())).whenComplete(() => pagesOpen.value--);
      },
      builder: (context, hovered, _) => Glass(
        radius: 16,
        opacity: .8,
        child: SizedBox(
          height: 64,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
            child: Row(
              children: [
                Artwork(url: st.displayArt, size: 44, radius: 7),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(st.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: p.error != null ? VesperColors.alert : VesperColors.textDim),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Previous Station',
                  onPressed: p.hasPrev ? p.previous : null,
                  icon: const Icon(Icons.skip_previous_rounded),
                  iconSize: 22,
                ),
                p.loading || p.buffering
                    ? SizedBox.square(
                        dimension: 40,
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.accent),
                        ),
                      )
                    : IconButton(
                        tooltip: p.playing ? 'Pause' : 'Play',
                        onPressed: p.toggle,
                        icon: Icon(p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                        iconSize: 28,
                      ),
                IconButton(
                  tooltip: 'Next Station',
                  onPressed: p.hasNext ? p.next : null,
                  icon: const Icon(Icons.skip_next_rounded),
                  iconSize: 22,
                ),
                IconButton(
                  tooltip: 'Favorite',
                  onPressed: () => RadioLibrary.toggleFavorite(st),
                  icon: ValueListenableBuilder(
                    valueListenable: RadioLibrary.favorites,
                    builder: (context, _, _) {
                      final fav = RadioLibrary.isFavorite(st.id);
                      return Icon(fav ? Icons.star_rounded : Icons.star_outline_rounded, size: 19, color: fav ? Colors.amberAccent : VesperColors.textDim);
                    },
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: p.stop,
                  icon: const Icon(Icons.close_rounded),
                  iconSize: 18,
                  color: VesperColors.textFaint,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TvNowPlaying extends StatelessWidget {
  const TvNowPlaying({super.key, required this.books});

  final bool books;

  @override
  Widget build(BuildContext context) {
    if (!PlatformDetector.isTV()) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: books ? AudiobookPlayer.instance : MusicPlayer.instance,
      builder: (context, _) {
        final on = books ? AudiobookPlayer.instance.book != null : MusicPlayer.instance.current != null;
        if (!on) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 24),
          child: Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 620), child: books ? const BookMiniBar() : const MiniPlayer()),
          ),
        );
      },
    );
  }
}

class BookMiniBar extends StatelessWidget {
  const BookMiniBar({super.key});

  @override
  Widget build(BuildContext context) {
    final p = AudiobookPlayer.instance;
    final b = p.book!;
    return Pressable(
      onTap: () => openAudiobookPlayer(context),
      builder: (context, hovered, _) => Glass(
        radius: 16,
        opacity: .8,
        child: SizedBox(
          height: 64,
          child: Stack(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
              child: Row(children: [
                Artwork(url: b.coverImage, size: 44, radius: 7),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                    Text(p.error ?? p.currentChapter?.title ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: p.error != null ? VesperColors.alert : VesperColors.textDim)),
                  ]),
                ),
                IconButton(tooltip: 'Back 30s', onPressed: () => p.skip(-30), icon: const Icon(Icons.replay_30_rounded), iconSize: 22),
                p.loading || p.buffering
                    ? SizedBox.square(
                        dimension: 40,
                        child: Padding(padding: EdgeInsets.all(10), child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.accent)),
                      )
                    : IconButton(
                        tooltip: p.playing ? 'Pause' : 'Play',
                        onPressed: p.toggle,
                        icon: Icon(p.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                        iconSize: 28,
                      ),
                IconButton(tooltip: 'Forward 30s', onPressed: () => p.skip(30), icon: const Icon(Icons.forward_30_rounded), iconSize: 22),
                IconButton(tooltip: 'Close', onPressed: p.stop, icon: const Icon(Icons.close_rounded), iconSize: 18, color: VesperColors.textFaint),
              ]),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ValueListenableBuilder<Duration>(
                valueListenable: p.position,
                builder: (context, pos, _) {
                  final total = p.duration.value.inMilliseconds;
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: total <= 0 ? 0 : (pos.inMilliseconds / total).clamp(0.0, 1.0),
                      child: Container(height: 2, color: VesperColors.accent),
                    ),
                  );
                },
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
