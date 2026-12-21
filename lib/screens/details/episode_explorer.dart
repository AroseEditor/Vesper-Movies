import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/layout.dart';
import '../../core/nav_sections.dart' show NavLayout;
import '../../core/theme.dart';
import '../../data/app_settings.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/downloads/episode_batch.dart';
import '../../data/playback/watch_progress.dart';
import '../../dpad/dpad_traversal.dart' show Dpad, DpadRail;
import '../player/player_page.dart';
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart' show NetImage;
import '../../widgets/watched_marks.dart';
import '../../core/look.dart';

const _still = 'https://image.tmdb.org/t/p/w780';
const _thumb = 'https://image.tmdb.org/t/p/w300';
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

class ExplorerEpisode {
  const ExplorerEpisode(this.number, this.name, this.overview, this.still, this.thumb, this.aired, this.runtime, this.rating, {this.notOut});
  final int number;
  final String name;
  final String overview;
  final String? still;
  final String? thumb;
  final DateTime? aired;
  final int? runtime;
  final double rating;
  final bool? notOut;

  factory ExplorerEpisode.fromTmdb(Map<String, dynamic> j) {
    final still = j['still_path'] as String?;
    return ExplorerEpisode(
      j['episode_number'] as int,
      (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] as String : 'Episode ${j['episode_number']}',
      (j['overview'] as String?) ?? '',
      still == null ? null : '$_still$still',
      still == null ? null : '$_thumb$still',
      DateTime.tryParse((j['air_date'] as String?) ?? ''),
      (j['runtime'] as num?)?.toInt(),
      (j['vote_average'] as num?)?.toDouble() ?? 0,
    );
  }

  bool get upcoming => notOut ?? (aired != null && aired!.isAfter(DateTime.now()));
}

class EpisodeExplorer extends StatefulWidget {
  const EpisodeExplorer({super.key, required Media this.show, required this.seasons}) : episodes = null, backdrop = null, onPlay = null, marks = null;

  const EpisodeExplorer.list({super.key, required Future<List<ExplorerEpisode>> this.episodes, this.backdrop, this.onPlay, this.marks})
    : show = null,
      seasons = const [];

  final Media? show;
  final List<Season> seasons;
  final Future<List<ExplorerEpisode>>? episodes;
  final void Function(ExplorerEpisode episode)? onPlay;

  final String? backdrop;

  final Media? marks;

  @override
  State<EpisodeExplorer> createState() => _EpisodeExplorerState();
}

class _EpisodeExplorerState extends State<EpisodeExplorer> with SingleTickerProviderStateMixin {
  static final _cache = <String, Future<List<ExplorerEpisode>>>{};

  late Season? _season = widget.seasons.isEmpty ? null : widget.seasons.firstWhere((s) => s.number == 1, orElse: () => widget.seasons.first);
  late Future<List<ExplorerEpisode>> _episodes = widget.episodes ?? _load(_season!);
  int _picked = 0;
  int _start = 0;
  int _size = 1 << 30;
  final _focus = FocusNode();
  final _goto = TextEditingController();

  final _buttons = <String, FocusNode>{};
  int _shownNo = 0;
  String? _shownKey;
  FocusNode _button(String which) => _buttons.putIfAbsent('$_shownNo/$which', () => FocusNode(debugLabel: 'episode $which'));

  void _counted(String key) {
    if (key == _shownKey) return;
    _shownKey = key;
    _shownNo++;
    _buttons.removeWhere((k, n) {
      final old = int.parse(k.split('/').first) < _shownNo - 30;
      if (old) n.dispose();
      return old;
    });
  }

  late final _slide = AnimationController(vsync: this, duration: const Duration(milliseconds: 520))..addListener(() => setState(() {}));
  double _from = 0, _to = 0;

  double get _shown => _slide.isAnimating ? _from + (_to - _from) * Curves.easeOutCubic.transform(_slide.value) : _start.toDouble();

  void _moveTo(int start, {bool glide = true}) {
    if (!glide) {
      _slide.stop();
      setState(() => _start = start);
      return;
    }
    _from = _shown;
    _to = start.toDouble();
    _start = start;
    _slide.forward(from: 0);
  }

  void _select(int i, int count) {
    final picked = i.clamp(0, count - 1);
    var start = _start;
    if (picked < start) start = picked;
    if (picked >= start + _size) start = picked - _size + 1;
    setState(() => _picked = picked);
    if (start != _start) _moveTo(start);
  }

  Future<List<ExplorerEpisode>> _load(Season s) {
    final show = widget.show!;
    if (show.isAddon) {
      return MetaAddons.meta(show)
          .then((m) => [
                for (final v in m.season(s.number))
                  ExplorerEpisode(v.episode, v.name, v.overview, v.thumbnail, v.thumbnail, v.released, v.runtime, 0),
              ])
          .catchError((Object _) => const <ExplorerEpisode>[]);
    }
    final key = '${show.id}/${s.number}';
    return _cache[key] ??= Tmdb.get('/tv/${show.id}/season/${s.number}')
        .then((json) => (json['episodes'] as List).cast<Map<String, dynamic>>().map(ExplorerEpisode.fromTmdb).toList())
        .catchError((Object _) {
          _cache.remove(key);
          return const <ExplorerEpisode>[];
        });
  }

  void _pickSeason(Season s) {
    if (s == _season) return;
    _slide.stop();
    setState(() {
      _season = s;
      _episodes = _load(s);
      _picked = 0;
      _start = 0;
    });
  }

  @override
  void dispose() {
    _slide.dispose();
    _focus.dispose();
    _goto.dispose();
    for (final n in _buttons.values) {
      n.dispose();
    }
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e, List<ExplorerEpisode> eps) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final count = eps.length;
    final from = _picked.clamp(0, count - 1);
    if (e.logicalKey == LogicalKeyboardKey.arrowRight && _picked < count - 1) {
      _select(_picked + 1, count);
    } else if (e.logicalKey == LogicalKeyboardKey.arrowLeft && _picked > 0) {
      _select(_picked - 1, count);
    } else {
      return KeyEventResult.ignored;
    }
    if (_picked != from) _carry();
    return KeyEventResult.handled;
  }

  void _carry() {
    final was = _shownNo;
    final which = [for (final w in const ['play', 'mark']) if (_buttons['$was/$w']?.hasPrimaryFocus ?? false) w].firstOrNull;
    if (which == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _shownNo == was) return;
      for (final w in [which, 'play']) {
        final n = _buttons['$_shownNo/$w'];
        if (n != null && n.context != null && n.canRequestFocus && n.context!.mounted) {
          Dpad.giveFocus(n);
          return;
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final seasons = widget.seasons;

    final index = phone
        ? DpadRail(
            child: SizedBox(
              height: 74,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final s in seasons)
                    _SeasonNumber(season: s, selected: s == _season, horizontal: true, onTap: () => _pickSeason(s)),
                ],
              ),
            ),
          )
        : DpadRail(
            axis: Axis.vertical,
            child: SizedBox(
              width: 180,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 460),
                child: EdgeFade(
                  shader: (r) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.white, Colors.white, Colors.transparent],
                    stops: [0, .88, 1],
                  ).createShader(r),
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 30),
                    children: [
                      for (final s in seasons) _SeasonNumber(season: s, selected: s == _season, onTap: () => _pickSeason(s)),
                    ],
                  ),
                ),
              ),
            ),
          );

    final stage = FutureBuilder<List<ExplorerEpisode>>(
      future: _episodes,
      builder: (context, snap) {
        final eps = snap.data;
        if (eps == null) {
          return SizedBox(
            height: 320,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.textDim)),
          );
        }
        if (eps.isEmpty) {
          return SizedBox(
            height: 200,
            child: Center(
              child: Text(
                _season == null ? 'No episodes listed yet.' : 'No episodes listed for this season yet.',
                style: TextStyle(color: VesperColors.textDim),
              ),
            ),
          );
        }
        final i = _picked.clamp(0, eps.length - 1);
        _counted('${_season?.number}/${eps[i].number}');
        final title = widget.show ?? widget.marks;
        final sn = _season?.number ?? 0;
        return ValueListenableBuilder<List<WatchEntry>>(
          valueListenable: WatchProgress.entries,
          builder: (context, _, _) {
            final entry = title == null ? null : WatchProgress.find(title);
            bool seen(ExplorerEpisode e) => entry?.seen(WatchProgress.itemKey(season: sn, episode: e.number)) ?? false;
            EpisodeMark mark(ExplorerEpisode e) => (season: sn, number: e.number, name: e.name, runtime: e.runtime);
            final out = [for (final e in eps) if (!e.upcoming) e];
            final seenOut = out.where(seen).length;
            final whole = seenOut == out.length;
            final focusBlock = Focus(
          focusNode: _focus,
          onKeyEvent: (n, e) => _onKey(n, e, eps),
          child: DpadRail(
           axis: Axis.vertical,
           child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOutCubic,
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                    position: Tween(begin: const Offset(.015, 0), end: Offset.zero).animate(a),
                    child: child,
                  ),
                ),
                layoutBuilder: (current, previous) =>
                    Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
                child: _Preview(
                  key: ValueKey('${_season?.number}/${eps[i].number}'),
                  show: widget.show,
                  season: _season,
                  episode: eps[i],
                  backdrop: widget.backdrop,
                  onPlay: widget.onPlay,
                  compact: phone,
                  seen: seen(eps[i]),
                  onMark: title == null || eps[i].upcoming ? null : () => setEpisodesWatched(context, title, [mark(eps[i])], watched: !seen(eps[i])),
                  playNode: _button('play'),
                  markNode: _button('mark'),
                ),
              ),
              const SizedBox(height: 26),
              LayoutBuilder(
                builder: (context, box) {
                  _size = phone ? 12 : (box.maxWidth / 34).floor().clamp(12, 30);
                  final long = eps.length > _size;
                  final last = math.max(0, eps.length - _size);
                  final target = long ? _start.clamp(0, last) : 0;
                  final pos = long ? _shown.clamp(0.0, last.toDouble()) : 0.0;
                  final start = pos.floor();
                  final shift = pos - start;
                  final end = long ? math.min(eps.length, start + _size + (shift > 0 ? 1 : 0)) : eps.length;
                  void pick(int k) {
                    if (k != _picked) setState(() => _picked = k);
                    _focus.requestFocus();
                  }

                  final timeline = _Timeline(
                    episodes: eps.sublist(start, end),
                    offset: start,
                    slots: long ? _size : eps.length,
                    shift: shift,
                    picked: i,
                    onPick: pick,
                    seen: {for (final e in eps) if (seen(e)) e.number},
                  );
                  if (!long) return timeline;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _RangeBar(
                        total: eps.length,
                        start: target,
                        size: _size,
                        picked: i,
                        goto: _goto,
                        onMove: (v) => _moveTo(v, glide: false),
                        onStep: _moveTo,
                        onJump: (k) => _select(k, eps.length),
                      ),
                      const SizedBox(height: 10),
                      timeline,
                    ],
                  );
                },
              ),
            ],
          ),
          ),
        );
            if (title == null || out.isEmpty) return focusBlock;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                focusBlock,
                const SizedBox(height: 16),
                _SeasonMarks(
                  seen: seenOut,
                  out: out.length,
                  whole: _season != null,
                  done: whole,
                  onTap: () => setEpisodesWatched(
                    context,
                    title,
                    [for (final e in out) mark(e)],
                    watched: !whole,
                    what: _season == null ? 'All episodes' : (sn == 0 ? 'Specials' : 'Season $sn'),
                  ),
                  onDownloadBatch: NavLayout.downloadsHere && widget.show != null && _season != null
                      ? () => _downloadSeasonBatch(context, widget.show!, sn, out, seen)
                      : null,
                ),
              ],
            );
          },
        );
      },
    );

    if (seasons.isEmpty) return stage;
    if (phone) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [index, const SizedBox(height: 18), stage]);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        index,
        const SizedBox(width: 48, height: 400),
        Expanded(child: stage),
      ],
    );
  }
}

class _SeasonNumber extends StatelessWidget {
  const _SeasonNumber({required this.season, required this.selected, required this.onTap, this.horizontal = false});
  final Season season;
  final bool selected;
  final bool horizontal;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final label = season.number == 0 ? 'SP' : season.number.toString().padLeft(2, '0');
    return Pressable(
      tooltip: season.name,
      onTap: onTap,
      railEntry: selected,
      builder: (context, hovered, _) {
        final numeral = Text(
          label,
          style: selected
              ? TextStyle(fontSize: 46, height: 1, fontWeight: FontWeight.w900, letterSpacing: -2, color: VesperColors.text)
              : TextStyle(
                  fontSize: 46,
                  height: 1,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -2,
                  foreground: Paint()
                    ..style = PaintingStyle.stroke
                    ..strokeWidth = 1.4
                    ..color = VesperColors.ink.withValues(alpha: hovered ? .7 : .28),
                ),
        );
        final meta = AnimatedOpacity(
          opacity: selected || hovered ? 1 : 0,
          duration: const Duration(milliseconds: 180),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                season.number == 0 ? 'Specials' : '${season.episodes} episodes',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
              ),
              if (season.year != null)
                Text(season.year!, style: TextStyle(fontSize: 11, color: VesperColors.textFaint)),
            ],
          ),
        );
        return Padding(
          padding: EdgeInsets.only(bottom: horizontal ? 0 : 10, right: horizontal ? 20 : 0),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                width: 3,
                height: selected ? 30 : 0,
                margin: const EdgeInsets.only(right: 10),
                decoration: BoxDecoration(color: VesperColors.accent, borderRadius: BorderRadius.circular(2)),
              ),
              numeral,
              const SizedBox(width: 10),
              meta,
            ],
          ),
        );
      },
    );
  }
}

class _Preview extends StatelessWidget {
  const _Preview({
    super.key,
    required this.show,
    required this.season,
    required this.episode,
    required this.compact,
    this.backdrop,
    this.onPlay,
    this.seen = false,
    this.onMark,
    this.playNode,
    this.markNode,
  });
  final Media? show;
  final bool seen;

  final FocusNode? playNode;
  final FocusNode? markNode;

  final VoidCallback? onMark;
  final Season? season;
  final ExplorerEpisode episode;
  final String? backdrop;
  final void Function(ExplorerEpisode episode)? onPlay;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final e = episode;
    final s = season, show = this.show;
    final code = s == null
        ? 'Episode ${e.number}'
        : 'Season ${s.number}, episode ${e.number}';
    final art = e.still ?? show?.backdrop() ?? backdrop;
    final still = AspectRatio(
      aspectRatio: 16 / 9,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: VesperColors.surfaceHi,
          borderRadius: BorderRadius.circular(22),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (art != null)
              LayoutBuilder(
                builder: (context, c) => CachedNetworkImage(
                  imageUrl: art,
                  httpHeaders: NetImage.effectiveHeaders(art),
                  fit: BoxFit.cover,
                  memCacheWidth: NetImage.decodeWidthFor(context, c.maxWidth, most: 3840),
                  fadeInDuration: const Duration(milliseconds: 250),
                  placeholder: (_, _) => ColoredBox(color: VesperColors.surfaceHi),
                ),
              ),
            Positioned(
              right: 14,
              bottom: -6,
              child: Text(
                e.number.toString().padLeft(2, '0'),
                style: TextStyle(
                  fontSize: compact ? 64 : 96,
                  height: 1,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -4,
                  color: VesperColors.ink.withValues(alpha: .18),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(code, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: VesperColors.textDim)),
        const SizedBox(height: 8),
        Text(
          e.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: compact ? 22 : 28, fontWeight: FontWeight.w800, letterSpacing: -.8, height: 1.1),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 14,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (e.aired != null)
              Text(
                '${e.upcoming ? 'Airs ' : ''}${e.aired!.day} ${_months[e.aired!.month - 1]} ${e.aired!.year}',
                style: TextStyle(fontSize: 13, color: VesperColors.textSoft),
              ),
            if (e.runtime != null && e.runtime! > 0)
              Text(fmtRuntime(e.runtime!), style: TextStyle(fontSize: 13, color: VesperColors.textSoft)),
            if (e.rating > 0 && !AppSettings.hideSpoilers.value)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.star_rounded, size: 15, color: VesperColors.star),
                  const SizedBox(width: 3),
                  Text(
                    e.rating.toStringAsFixed(1),
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: VesperColors.star),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 12),
        ValueListenableBuilder<bool>(
          valueListenable: AppSettings.hideSpoilers,
          builder: (context, hide, _) => Text(
            hide ? 'Episode synopsis hidden by Spoiler Guard.' : (e.overview.isEmpty ? 'No synopsis yet.' : e.overview),
            maxLines: compact ? 4 : 5,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13.5, height: 1.6, color: VesperColors.textSoft),
          ),
        ),
        if (show != null && s != null) ...[
          const SizedBox(height: 18),
          _PlayEpisode(
            focusNode: playNode,
            label: e.upcoming ? 'Try E${e.number}' : 'Play E${e.number}',
            enabled: true,
            onTap: () => openPlayer(
              context,
              show,
              episode: PlayerEpisode(season: s.number, number: e.number, name: e.name, runtime: e.runtime),
            ),
          ),
        ] else if (onPlay != null) ...[
          const SizedBox(height: 18),
          _PlayEpisode(focusNode: playNode, label: e.upcoming ? 'Try E${e.number}' : 'Play E${e.number}', enabled: true, onTap: () => onPlay!(e)),
        ],
        if (onMark != null) ...[
          const SizedBox(height: 10),
          _MarkEpisode(seen: seen, onTap: onMark!, focusNode: markNode),
        ],
      ],
    );

    if (compact) return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [still, const SizedBox(height: 18), info]);
    return LayoutBuilder(
      builder: (context, c) => Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(width: math.min(560, c.maxWidth * .52), child: still),
          const SizedBox(width: 30),
          Expanded(child: info),
        ],
      ),
    );
  }
}

class _MarkEpisode extends StatelessWidget {
  const _MarkEpisode({required this.seen, required this.onTap, this.focusNode});
  final bool seen;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusNode: focusNode,
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .95 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 34,
        padding: const EdgeInsets.fromLTRB(9, 0, 15, 0),
        decoration: BoxDecoration(
          color: seen ? watchedGreen.withValues(alpha: hovered ? .2 : .12) : Colors.white.withValues(alpha: hovered ? .14 : .06),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            WatchedTick(seen: seen, hovered: hovered),
            const SizedBox(width: 8),
            Text(seen ? 'Watched' : 'Mark watched', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    ),
  );
}

class _SeasonMarks extends StatelessWidget {
  const _SeasonMarks({required this.seen, required this.out, required this.whole, required this.done, required this.onTap, this.onDownloadBatch});
  final int seen;
  final int out;
  final bool whole;
  final bool done;
  final VoidCallback onTap;
  final VoidCallback? onDownloadBatch;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 12,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(
        '$seen of $out watched',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: seen > 0 ? watchedGreen : VesperColors.textFaint),
      ),
      Pressable(
        onTap: onTap,
        builder: (context, hovered, pressed) => AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: hovered ? .13 : .05),
            borderRadius: BorderRadius.circular(19),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(done ? Icons.remove_done_rounded : Icons.done_all_rounded, size: 15, color: VesperColors.textDim),
              const SizedBox(width: 6),
              Text(
                'Mark ${whole ? 'season' : 'all'} ${done ? 'unwatched' : 'watched'}',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
      if (onDownloadBatch != null)
        Pressable(
          onTap: onDownloadBatch!,
          builder: (context, hovered, pressed) => AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: hovered ? .13 : .05),
              borderRadius: BorderRadius.circular(19),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.download_rounded, size: 15, color: VesperColors.textDim),
                const SizedBox(width: 6),
                const Text('Download episodes…', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ),
    ],
  );
}

Future<void> _downloadSeasonBatch(
  BuildContext context,
  Media show,
  int season,
  List<ExplorerEpisode> episodes,
  bool Function(ExplorerEpisode) seen,
) async {
  final unwatched = {for (final e in episodes) if (!seen(e)) e.number};
  final selected = unwatched.isNotEmpty ? {...unwatched} : {for (final e in episodes) e.number};
  final confirmed = await showDialog<List<ExplorerEpisode>>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        backgroundColor: VesperColors.surfaceHi,
        title: Text('Download ${season == 0 ? 'Specials' : 'Season $season'}', style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 420,
          height: 360,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ActionChip(label: const Text('All'), onPressed: () => setState(() => selected.addAll(episodes.map((e) => e.number)))),
                  if (unwatched.isNotEmpty)
                    ActionChip(label: const Text('Unwatched'), onPressed: () => setState(() => selected..clear()..addAll(unwatched))),
                  ActionChip(label: const Text('Clear'), onPressed: () => setState(selected.clear)),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView.builder(
                  itemCount: episodes.length,
                  itemBuilder: (_, idx) {
                    final e = episodes[idx];
                    final on = selected.contains(e.number);
                    return CheckboxListTile(
                      dense: true,
                      value: on,
                      onChanged: (v) => setState(() => v == true ? selected.add(e.number) : selected.remove(e.number)),
                      title: Text('E${e.number.toString().padLeft(2, '0')} · ${e.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5)),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: selected.isEmpty ? null : () => Navigator.pop(ctx, [for (final e in episodes) if (selected.contains(e.number)) e]),
            child: Text('Download ${selected.length}'),
          ),
        ],
      ),
    ),
  );
  if (confirmed == null || confirmed.isEmpty || !context.mounted) return;
  showToast(context, Text('Finding streams for ${confirmed.length} episode(s)…', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.download_rounded);
  final res = await queueEpisodeDownloads(
    show,
    season,
    [for (final e in confirmed) (number: e.number, name: e.name, runtime: e.runtime)],
  );
  if (!context.mounted) return;
  final parts = [
    if (res.queued > 0) '${res.queued} queued',
    if (res.skipped > 0) '${res.skipped} already in Downloads',
    if (res.failed > 0) '${res.failed} had no direct source',
  ];
  showToast(
    context,
    Text(parts.isEmpty ? 'Nothing queued' : parts.join(' · '), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
    icon: res.queued > 0 ? Icons.download_done_rounded : Icons.info_outline_rounded,
  );
}

class _PlayEpisode extends StatelessWidget {
  const _PlayEpisode({required this.label, required this.enabled, required this.onTap, this.focusNode});
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: enabled ? onTap : null,
    focusNode: focusNode,
    railEntry: true,
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .95 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 46,
        padding: const EdgeInsets.fromLTRB(14, 0, 20, 0),
        decoration: BoxDecoration(
          color: !enabled ? VesperColors.ink.withValues(alpha: .08) : (hovered ? Colors.white : const Color(0xFFF1F1F5)),
          borderRadius: BorderRadius.circular(Look.control),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(enabled ? Icons.play_arrow_rounded : Icons.schedule_rounded, size: 23, color: enabled ? Colors.black : VesperColors.textDim),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: enabled ? Colors.black : VesperColors.textDim),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Timeline extends StatefulWidget {
  const _Timeline({required this.episodes, required this.picked, required this.onPick, this.offset = 0, int? slots, this.shift = 0, this.seen = const {}})
    : slots = slots ?? episodes.length;

  final Set<int> seen;

  final List<ExplorerEpisode> episodes;
  final int offset;
  final int picked;
  final ValueChanged<int> onPick;

  final int slots;
  final double shift;

  @override
  State<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<_Timeline> {
  int? _hover;

  int _at(double x, double w) {
    final n = widget.episodes.length, slots = widget.slots;
    if (n == 1 || slots <= 1) return widget.offset;
    return widget.offset + ((x - _pad) / (w - _pad * 2) * (slots - 1) + widget.shift).round().clamp(0, n - 1);
  }

  static const _pad = 14.0;

  static double _edgeFade(double x, double w, int slots) {
    final step = slots <= 1 ? w : (w - _pad * 2) / (slots - 1);
    final out = x < _pad ? _pad - x : (x > w - _pad ? x - (w - _pad) : 0.0);
    return (1 - out / step).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final eps = widget.episodes;
    final n = eps.length;
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final slots = widget.slots, shift = widget.shift;
        double xOf(int i) => n == 1 || slots <= 1 ? w / 2 : _pad + (w - _pad * 2) * (i - shift) / (slots - 1);
        final rel = widget.picked - widget.offset;
        final fillTo = (rel < 0 ? _pad : (rel >= n ? w - _pad : xOf(rel))).clamp(_pad, w - _pad);
        final hover = _hover == null ? null : _hover! - widget.offset;
        final dense = (w - _pad * 2) / math.max(1, slots - 1) < 26;

        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onHover: (e) => setState(() => _hover = _at(e.localPosition.dx, w)),
          onExit: (_) => setState(() => _hover = null),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => widget.onPick(_at(d.localPosition.dx, w)),
            onHorizontalDragStart: (d) => widget.onPick(_at(d.localPosition.dx, w)),
            onHorizontalDragUpdate: (d) {
              final i = _at(d.localPosition.dx, w);
              setState(() => _hover = i);
              widget.onPick(i);
            },
            onHorizontalDragEnd: (_) => setState(() => _hover = null),
            child: SizedBox(
              height: 92,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: _pad,
                    right: _pad,
                    top: 55,
                    child: Container(height: 2, color: VesperColors.ink.withValues(alpha: .1)),
                  ),
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    left: _pad,
                    width: math.max(0, fillTo - _pad),
                    top: 55,
                    child: Container(
                      height: 2,
                      decoration: BoxDecoration(
                        color: VesperColors.accent,
                      ),
                    ),
                  ),
                  for (var i = 0; i < n; i++)
                    if (_edgeFade(xOf(i), w, slots) > 0)
                      Positioned(
                        left: xOf(i) - 14,
                        top: 42,
                        width: 28,
                        height: 50,
                        child: Opacity(
                          opacity: _edgeFade(xOf(i), w, slots),
                          child: _Stop(
                            number: eps[i].number,
                            picked: i == rel,
                            passed: i < rel,
                            hovered: i == hover,
                            upcoming: eps[i].upcoming,
                            seen: widget.seen.contains(eps[i].number),
                            showNumber: !dense || i == rel || i == hover || i == 0 || i == n - 1,
                          ),
                        ),
                      ),
                  if (hover != null && hover >= 0 && hover < n && hover != rel)
                    Positioned(
                      left: (xOf(hover) - 110).clamp(0.0, math.max(0.0, w - 220)),
                      top: -6,
                      width: 220,
                      child: IgnorePointer(child: _HoverCard(episode: eps[hover])),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RangeBar extends StatelessWidget {
  const _RangeBar({
    required this.total,
    required this.start,
    required this.size,
    required this.picked,
    required this.goto,
    required this.onMove,
    required this.onStep,
    required this.onJump,
  });
  final int total;
  final int start;
  final int size;
  final int picked;
  final TextEditingController goto;
  final ValueChanged<int> onMove;
  final ValueChanged<int> onStep;
  final ValueChanged<int> onJump;

  int _clamp(int v) => v.clamp(0, total - size);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Text(
            'EPISODES ${start + 1}–${start + size}',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: VesperColors.textDim),
          ),
          const SizedBox(width: 8),
          Text('of $total', style: TextStyle(fontSize: 11, color: VesperColors.textFaint)),
          const Spacer(),
          _JumpBox(controller: goto, total: total, onJump: onJump),
          const SizedBox(width: 6),
          _StepButton(icon: Icons.chevron_left_rounded, onTap: start == 0 ? null : () => onStep(_clamp(start - size))),
          const SizedBox(width: 4),
          _StepButton(
            icon: Icons.chevron_right_rounded,
            onTap: start + size >= total ? null : () => onStep(_clamp(start + size)),
          ),
        ],
      ),
      const SizedBox(height: 10),
      LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth;
          final unit = w / total;
          final winW = math.max(28.0, size * unit);
          final winX = (start * unit).clamp(0.0, w - winW);
          void moveTo(double x) => onMove(_clamp((x / w * total - size / 2).round()));
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => moveTo(d.localPosition.dx),
            onHorizontalDragUpdate: (d) => moveTo(d.localPosition.dx),
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeLeftRight,
              child: SizedBox(
                height: 22,
                child: Stack(
                  children: [
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 8,
                      child: Container(
                        height: 6,
                        decoration: BoxDecoration(color: VesperColors.ink.withValues(alpha: .07), borderRadius: BorderRadius.circular(3)),
                      ),
                    ),
                    Positioned(
                      left: (picked * unit).clamp(0.0, w - 2),
                      top: 6,
                      child: Container(width: 2, height: 10, color: VesperColors.text),
                    ),
                    AnimatedPositioned(
                      duration: const Duration(milliseconds: 140),
                      curve: Curves.easeOutCubic,
                      left: winX,
                      width: winW,
                      top: 2,
                      height: 18,
                      child: Container(
                        decoration: BoxDecoration(
                          color: VesperColors.accent.withValues(alpha: .22),
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ],
  );
}

class _StepButton extends StatelessWidget {
  const _StepButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: onTap == null ? Colors.transparent : VesperColors.ink.withValues(alpha: hovered ? .16 : .07),
      ),
      child: Icon(icon, size: 18, color: onTap == null ? VesperColors.textFaint : VesperColors.text),
    ),
  );
}

class _JumpBox extends StatelessWidget {
  const _JumpBox({required this.controller, required this.total, required this.onJump});
  final TextEditingController controller;
  final int total;
  final ValueChanged<int> onJump;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 84,
    height: 28,
    child: TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      textInputAction: TextInputAction.go,
      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
      cursorColor: VesperColors.accent,
      onSubmitted: (v) {
        final k = int.tryParse(v);
        if (k != null && k >= 1 && k <= total) onJump(k - 1);
        controller.clear();
      },
      decoration: InputDecoration(
        isDense: true,
        hintText: 'Go to #',
        hintStyle: TextStyle(fontSize: 12, color: VesperColors.textFaint),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        filled: true,
        fillColor: VesperColors.ink.withValues(alpha: .06),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: VesperColors.accent),
        ),
      ),
    ),
  );
}

class _Stop extends StatelessWidget {
  const _Stop({
    required this.number,
    required this.picked,
    required this.passed,
    required this.hovered,
    required this.upcoming,
    required this.showNumber,
    this.seen = false,
  });
  final int number;
  final bool picked;
  final bool passed;
  final bool hovered;
  final bool upcoming;
  final bool showNumber;
  final bool seen;

  @override
  Widget build(BuildContext context) {
    final size = picked ? 16.0 : (hovered ? 12.0 : 8.0);
    return Column(
      children: [
        SizedBox(
          height: 26,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutBack,
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: picked
                    ? VesperColors.accent
                    : upcoming
                        ? Colors.transparent
                        : seen
                            ? watchedGreen.withValues(alpha: hovered ? 1 : .8)
                            : (passed ? VesperColors.accent.withValues(alpha: .55) : VesperColors.ink.withValues(alpha: hovered ? .9 : .35)),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        AnimatedOpacity(
          opacity: showNumber ? 1 : 0,
          duration: const Duration(milliseconds: 150),
          child: Text(
            '$number',
            style: TextStyle(
              fontSize: 11,
              fontWeight: picked ? FontWeight.w800 : FontWeight.w600,
              color: picked ? VesperColors.text : VesperColors.textFaint,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _HoverCard extends StatelessWidget {
  const _HoverCard({required this.episode});
  final ExplorerEpisode episode;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(6),
    decoration: BoxDecoration(
      color: const Color(0xF21D1D20),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(11),
          child: SizedBox(
            width: 56,
            height: 32,
            child: episode.thumb == null
                ? ColoredBox(color: VesperColors.surfaceHi)
                : CachedNetworkImage(
                    imageUrl: episode.thumb!,
                    httpHeaders: NetImage.effectiveHeaders(episode.thumb!),
                    fit: BoxFit.cover,
                    memCacheWidth: NetImage.decodeWidthFor(context, 56),
                    fadeInDuration: Duration.zero,
                  ),
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Episode ${episode.number}', style: TextStyle(fontSize: 10, color: VesperColors.textFaint)),
              Text(
                episode.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
