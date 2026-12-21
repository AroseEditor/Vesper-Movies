import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../data/catalog/tmdb.dart';
import '../data/playback/watch_progress.dart';
import '../data/trackers/tracker_hub.dart';
import 'common.dart';
import '../core/look.dart';
import '../core/tv_theme.dart' show tvLook;

const watchedGreen = Color(0xFF3DDC97);

void setFilmWatched(BuildContext context, Media media, {required bool watched, int? runtime}) {
  TrackerHub.markFilm(media, watched: watched, runtime: runtime);
  _said(context, watched ? 'Marked as watched' : 'Marked as unwatched', watched);
}

void setEpisodesWatched(BuildContext context, Media media, List<EpisodeMark> episodes, {required bool watched, String? what}) {
  TrackerHub.markEpisodes(media, episodes, watched: watched);
  _said(context, '${what == null ? 'Marked' : '$what marked'} as ${watched ? 'watched' : 'unwatched'}', watched);
}

void _said(BuildContext context, String text, bool watched) {
  if (!context.mounted) return;
  showToast(context, Text(text, style: const TextStyle(fontSize: 13)), icon: watched ? Icons.check_circle_rounded : Icons.remove_done_rounded);
}

class WatchedButton extends StatelessWidget {
  const WatchedButton({super.key, required this.media, this.runtime});
  final Media media;

  final int? runtime;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<WatchEntry>>(
    valueListenable: WatchProgress.entries,
    builder: (context, _, _) {
      final on = WatchProgress.isSeen(media);
      return Pressable(
        onTap: () => setFilmWatched(context, media, watched: !on, runtime: runtime),
        builder: (context, hovered, pressed) => AnimatedScale(
          scale: pressed ? .95 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: tvLook ? 40 : 46,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(tvLook ? 14 : Look.control),
              color: hovered ? Look.fillStrong : Look.fillHover,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(on ? Icons.check_circle_rounded : Icons.check_circle_outline_rounded, size: 19, color: on ? watchedGreen : VesperColors.text),
                const SizedBox(width: 7),
                Text(on ? 'Watched' : 'Mark watched', style: TextStyle(color: VesperColors.text, fontWeight: FontWeight.w700, fontSize: 14.5)),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class SeriesWatchedButton extends StatefulWidget {
  const SeriesWatchedButton({super.key, required this.media, required this.seasons, required this.episodes});
  final Media media;

  final List<Season> seasons;

  final Future<List<EpisodeMark>> Function(int season) episodes;

  @override
  State<SeriesWatchedButton> createState() => _SeriesWatchedButtonState();
}

class _SeriesWatchedButtonState extends State<SeriesWatchedButton> {
  List<EpisodeMark>? _out;
  Future<List<EpisodeMark>>? _fetching;
  bool _fetchedQuietly = false;
  bool _busy = false;

  Future<List<EpisodeMark>> _fetch() => _fetching ??= () async {
    try {
      final lists = await Future.wait([for (final s in widget.seasons) widget.episodes(s.number)]);
      final all = [for (final l in lists) ...l];
      if (mounted) setState(() => _out = all);
      return all;
    } catch (_) {
      _fetching = null;
      rethrow;
    }
  }();

  bool _seen(EpisodeMark e) => WatchProgress.isSeen(widget.media, season: e.season, episode: e.number);

  bool get _on {
    final out = _out;
    if (out != null) return out.isNotEmpty && out.every(_seen);
    final entry = WatchProgress.find(widget.media);
    if (entry == null || entry.episodesFinished == 0) return false;
    for (final s in widget.seasons.take(widget.seasons.length - 1)) {
      final watched = entry.episodes.entries.where((e) => e.key.startsWith('S${s.number}E') && e.value >= WatchProgress.finishedAt).length;
      if (watched < s.episodes) return false;
    }
    if (!_fetchedQuietly) {
      _fetchedQuietly = true;
      _fetch().ignore();
    }
    return false;
  }

  Future<void> _press() async {
    if (_busy) return;
    final on = _on;
    if (on && !await _askToUnmark()) return;
    if (!mounted) return;
    setState(() => _busy = true);
    List<EpisodeMark>? out;
    try {
      out = _out ?? await _fetch();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _busy = false);
    if (out == null || out.isEmpty) {
      showToast(context, const Text("Couldn't get the episode list", style: TextStyle(fontSize: 13)), icon: Icons.error_outline);
      return;
    }
    setEpisodesWatched(context, widget.media, out, watched: !on, what: 'Every episode');
  }

  Future<bool> _askToUnmark() async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: VesperColors.surfaceHi,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
          title: const Text('Mark all unwatched?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: 380,
            child: Text(
              'Every episode of ${widget.media.title} goes back to unwatched, here and on Trakt or Simkl if you use them.',
              style: TextStyle(color: VesperColors.textDim, height: 1.5),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: VesperColors.accent, foregroundColor: Colors.black),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Mark unwatched', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<WatchEntry>>(
    valueListenable: WatchProgress.entries,
    builder: (context, _, _) {
      final on = _on;
      return Pressable(
        onTap: _press,
        builder: (context, hovered, pressed) => AnimatedScale(
          scale: pressed ? .95 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            height: tvLook ? 40 : 46,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(tvLook ? 14 : Look.control),
              color: hovered ? Look.fillStrong : Look.fillHover,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_busy)
                  SizedBox.square(dimension: 15, child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.text))
                else
                  Icon(on ? Icons.check_circle_rounded : Icons.done_all_rounded, size: 19, color: on ? watchedGreen : VesperColors.text),
                const SizedBox(width: 7),
                Text(on ? 'All watched' : 'Mark all watched', style: TextStyle(color: VesperColors.text, fontWeight: FontWeight.w700, fontSize: 14.5)),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class WatchedTick extends StatelessWidget {
  const WatchedTick({super.key, required this.seen, this.size = 18, this.hovered = false});
  final bool seen;
  final double size;
  final bool hovered;

  @override
  Widget build(BuildContext context) => Icon(
    seen ? Icons.check_circle_rounded : Icons.check_circle_outline_rounded,
    size: size,
    color: seen ? watchedGreen : Colors.white.withValues(alpha: hovered ? .85 : .4),
  );
}

class WatchedCardBadge extends StatelessWidget {
  const WatchedCardBadge({super.key, required this.media});
  final Media media;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<WatchEntry>>(
    valueListenable: WatchProgress.entries,
    builder: (context, _, _) {
      final entry = WatchProgress.find(media);
      final watched = entry != null && (entry.finished || entry.episodesFinished > 0);
      if (!watched) return const SizedBox.shrink();
      return DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xCC0D1117),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Icon(Icons.check_rounded, size: 13, color: watchedGreen),
        ),
      );
    },
  );
}
