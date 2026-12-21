import 'dart:math' as math;
import 'dart:ui' show PathMetric;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/anime/anilist.dart';
import '../../data/app_settings.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/playback/watch_progress.dart';
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart' show NetImage;
import '../../widgets/watched_marks.dart';
import 'player_menus.dart';
import 'player_page.dart' show PlayerEpisode;
import 'tv_menus.dart';
import '../../core/look.dart';

class EpisodeInfo {
  const EpisodeInfo(this.season, this.number, this.name, this.overview, this.still, this.runtime, this.aired);
  final int season;
  final int number;
  final String name;
  final String overview;
  final String? still;
  final int? runtime;
  final DateTime? aired;

  factory EpisodeInfo.fromJson(int season, Map<String, dynamic> j) => EpisodeInfo(
    season,
    j['episode_number'] as int,
    (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] as String : 'Episode ${j['episode_number']}',
    (j['overview'] as String?) ?? '',
    j['still_path'] as String?,
    (j['runtime'] as num?)?.toInt(),
    DateTime.tryParse((j['air_date'] as String?) ?? ''),
  );

  bool get upcoming => aired != null && aired!.isAfter(DateTime.now());
  String? stillUrl([String size = 'w300']) => still == null ? null : (still!.startsWith('http') ? still : 'https://image.tmdb.org/t/p/$size$still');
  PlayerEpisode toPlayer() => PlayerEpisode(season: season, number: number, name: name, runtime: runtime);
  EpisodeMark toMark() => (season: season, number: number, name: name, runtime: runtime);
}

class EpisodeStore {
  EpisodeStore(this.show);
  final Media show;
  final _seasons = <int, Future<List<EpisodeInfo>>>{};

  late final Future<List<Season>> seasons = HomeFeed.instance.details(show).then((d) {
    final list = [for (final s in d.seasons) if (s.episodes > 0) s];
    list.sort((a, b) => a.number == 0 ? 1 : (b.number == 0 ? -1 : a.number.compareTo(b.number)));
    return list;
  });

  Future<List<EpisodeInfo>> season(int n) => _seasons.putIfAbsent(n, () async {
    try {
      if (show.isAddon) {
        return [for (final v in (await MetaAddons.meta(show)).season(n)) EpisodeInfo(n, v.episode, v.name, v.overview, v.thumbnail, v.runtime, v.released)];
      }
      final j = await Tmdb.get('/tv/${show.id}/season/$n');
      return [for (final e in (j['episodes'] as List? ?? const [])) EpisodeInfo.fromJson(n, e as Map<String, dynamic>)];
    } catch (_) {
      _seasons.remove(n);
      rethrow;
    }
  });

  Future<EpisodeInfo?> after(PlayerEpisode e) async {
    final eps = await season(e.season);
    final i = eps.indexWhere((x) => x.number == e.number);
    if (i >= 0 && i + 1 < eps.length) return eps[i + 1];
    if (e.season == 0) return null;
    final later = (await seasons).where((s) => s.number > e.season).toList();
    if (later.isEmpty) return null;
    final next = await season(later.first.number);
    return next.isEmpty ? null : next.first;
  }

  Future<EpisodeInfo?> before(PlayerEpisode e) async {
    final eps = await season(e.season);
    final i = eps.indexWhere((x) => x.number == e.number);
    if (i > 0) return eps[i - 1];
    if (e.season == 0) return null;
    final earlier = (await seasons).where((s) => s.number > 0 && s.number < e.season).toList();
    if (earlier.isEmpty) return null;
    final prev = await season(earlier.last.number);
    return prev.isEmpty ? null : prev.last;
  }

  List<EpisodeInfo> shown(List<EpisodeInfo> all, PlayerEpisode current) => all;
}

class AnimeEpisodeStore extends EpisodeStore {
  AnimeEpisodeStore(this.anime) : super(anime.media);
  final Anime anime;

  late final Future<List<EpisodeInfo>> _all = AnimeExtras.episodesOf(anime).then((list) => [
    for (final e in list)
      EpisodeInfo(0, e.number, e.title, e.overview, e.image, e.runtime,
          e.upcoming ? (e.aired ?? DateTime.now().add(const Duration(days: 7))) : e.aired),
  ]);

  @override
  Future<List<Season>> get seasons => Future.value([Season(0, 'Episodes', anime.episodes ?? 0, anime.year?.toString(), null)]);

  @override
  Future<List<EpisodeInfo>> season(int n) => _all;
}


class EpisodesPanel extends StatefulWidget {
  const EpisodesPanel({super.key, required this.store, required this.current, required this.onPick, required this.onClose, this.onPrevious});
  final EpisodeStore store;
  final PlayerEpisode current;
  final ValueChanged<EpisodeInfo> onPick;
  final VoidCallback onClose;
  final VoidCallback? onPrevious;

  @override
  State<EpisodesPanel> createState() => _EpisodesPanelState();
}

class _EpisodesPanelState extends State<EpisodesPanel> {
  late int _season = widget.current.season;
  final _currentKey = GlobalKey();

  @override
  void didUpdateWidget(EpisodesPanel old) {
    super.didUpdateWidget(old);
    if (old.current.season != widget.current.season || old.current.number != widget.current.number) {
      _season = widget.current.season;
    }
  }


  bool _seen(EpisodeInfo e) => WatchProgress.isSeen(widget.store.show, season: e.season, episode: e.number);

  void _mark(EpisodeInfo e) => setEpisodesWatched(context, widget.store.show, [e.toMark()], watched: !_seen(e));

  Widget _prev(double size) => Pressable(
    tooltip: 'Previous episode',
    onTap: widget.onPrevious!,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: hovered ? .16 : .07)),
      child: Icon(Icons.skip_previous_rounded, size: size * .54),
    ),
  );

  Widget _close(double size) => Pressable(
    tooltip: 'Close',
    onTap: widget.onClose,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: hovered ? .16 : .07)),
      child: Icon(Icons.close_rounded, size: size * .52),
    ),
  );

  Widget _seasons(double height, {bool title = false}) => FutureBuilder<List<Season>>(
    future: widget.store.seasons,
    builder: (context, snap) {
      final seasons = snap.data ?? const <Season>[];
      if (seasons.length < 2) {
        if (!title) return const SizedBox.shrink();
        return Align(
          alignment: Alignment.centerLeft,
          child: Text(widget.store.show.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: MenuInk.dim)),
        );
      }
      return SizedBox(
        height: height,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final s in seasons)
              _SeasonPill(
                label: s.number == 0 ? 'Specials' : 'Season ${s.number}',
                selected: s.number == _season,
                playing: s.number == widget.current.season,
                onTap: () => setState(() => _season = s.number),
              ),
          ],
        ),
      );
    },
  );


  static Widget _onRing(VoidCallback arrived, Widget child) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    onFocusChange: (has) {
      if (has) arrived();
    },
    child: child,
  );

  static String _seasonName(int number) => number == 0 ? 'Specials' : 'Season $number';

  static const _tvRow = 104.0;

  Widget _tv(BuildContext context) => TvMenuScreen(
        child: TvMenuScope(
          child: TvMenuFrame(
            title: 'Episodes',
            detail: '${widget.store.show.title}  ·  Hold OK to mark watched',
            child: FutureBuilder<List<Season>>(
              future: widget.store.seasons,
              builder: (context, snap) {
                final seasons = snap.data ?? const <Season>[];
                final many = seasons.length > 1;
                return TvRails([
                  if (many)
                    TvRail(
                      title: 'Seasons',
                      width: 190,
                      children: [
                        for (final s in seasons)
                          _onRing(
                            () {
                              if (_season != s.number) setState(() => _season = s.number);
                            },
                            MenuRow(
                              title: _seasonName(s.number),
                              detail: s.number == widget.current.season ? 'Playing' : null,
                              selected: s.number == _season,
                              start: false,
                              entry: s.number == _season,
                              onTap: () {
                                setState(() => _season = s.number);
                                stepRightSoon(this);
                              },
                            ),
                          ),
                      ],
                    ),
                  _tvEpisodes(many ? 650 : 760),
                ]);
              },
            ),
          ),
        ),
  );

  Widget _tvEpisodes(double width) => FutureBuilder<List<EpisodeInfo>>(
    key: ValueKey(_season),
    future: widget.store.season(_season),
    builder: (context, snap) {
      final title = _seasonName(_season);
      if (snap.hasError) {
        return TvRail(
          title: title,
          width: width,
          children: [MenuRow(title: "Couldn't load episodes", detail: 'OK tries again', start: true, onTap: () => setState(() {}))],
        );
      }
      final all = snap.data;
      if (all == null) return TvRail(title: title, width: width, children: const [TvNote('Loading…', busy: true)]);
      final eps = widget.store.shown(all, widget.current);
      final at = eps.indexWhere((e) => e.season == widget.current.season && e.number == widget.current.number);
      final start = at < 0 ? null : (at + 1 < eps.length && !eps[at + 1].upcoming ? eps[at + 1] : (at > 0 ? eps[at - 1] : null));
      final into = start ?? eps.where((e) => !e.upcoming).firstOrNull;
      return ValueListenableBuilder<List<WatchEntry>>(
        valueListenable: WatchProgress.entries,
        builder: (context, _, _) => TvRail.lazy(
          title: title,
          width: width,
          count: eps.length,
          itemCount: eps.length,
          itemExtent: _tvRow,
          startAt: at - 1,
          itemBuilder: (context, i) {
            final e = eps[i];
            final playing = e.season == widget.current.season && e.number == widget.current.number;
            return _EpisodeRow(
              key: playing ? _currentKey : null,
              episode: e,
              compact: false,
              playing: playing,
              start: identical(e, start),
              entry: identical(e, into),
              onTap: () => widget.onPick(e),
              seen: _seen(e),
              onMark: e.upcoming ? null : () => _mark(e),
            );
          },
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) => tvMenus ? _tv(context) : LayoutBuilder(
    builder: (context, box) {
      final top = Layout.windowChrome(context);
      final safe = MediaQuery.paddingOf(context);
      final full = box.maxWidth >= MediaQuery.sizeOf(context).width - 1;
      final short = MediaQuery.sizeOf(context).height < 520;
      final compact = short || box.maxWidth < 470;
      return DecoratedBox(
        decoration: BoxDecoration(
          color: full ? const Color(0xF705070D) : null,
          gradient: full
              ? null
              : LinearGradient(
                  begin: Alignment.centerRight,
                  end: Alignment.centerLeft,
                  colors: const [Color(0xF7000000), Color(0xE6000000), Color(0x00000000)],
                  stops: short ? const [0, .92, 1] : const [0, .78, 1],
                ),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: Padding(
            padding: EdgeInsets.fromLTRB(full ? 14 + safe.left : (short ? 30 : (compact ? 40 : 56)), top + (short ? 8 : (compact ? 12 : 20)), (compact ? 12 : 22) + safe.right, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (short)
                  SizedBox(
                    height: 38,
                    child: Row(
                      children: [
                        const Text('Episodes', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, letterSpacing: -.3, color: MenuInk.title)),
                        const SizedBox(width: 14),
                        Expanded(child: _seasons(34, title: true)),
                        const SizedBox(width: 8),
                        if (widget.onPrevious != null) ...[_prev(36), const SizedBox(width: 6)],
                        _close(36),
                      ],
                    ),
                  )
                else ...[
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Episodes', style: TextStyle(fontSize: compact ? 21 : 25, height: 1.15, fontWeight: FontWeight.w800, letterSpacing: -.5, color: MenuInk.title)),
                            const SizedBox(height: 1),
                            Text(
                              widget.store.show.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5, height: 1.3, color: MenuInk.dim),
                            ),
                          ],
                        ),
                      ),
                      if (widget.onPrevious != null) ...[_prev(38), const SizedBox(width: 8)],
                      _close(38),
                    ],
                  ),
                  SizedBox(height: compact ? 10 : 16),
                  _seasons(36),
                ],
                SizedBox(height: short ? 2 : 8),
                Expanded(
                  child: FutureBuilder<List<EpisodeInfo>>(
                    key: ValueKey(_season),
                    future: widget.store.season(_season),
                    builder: (context, snap) {
                      if (snap.hasError) {
                        return Center(
                          child: TextButton(onPressed: () => setState(() {}), child: const Text("Couldn't load episodes · Retry")),
                        );
                      }
                      final all = snap.data;
                      if (all == null) {
                        return const Center(
                          child: SizedBox.square(dimension: 26, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white)),
                        );
                      }
                      final eps = widget.store.shown(all, widget.current);
                      final at = eps.indexWhere((e) => e.season == widget.current.season && e.number == widget.current.number);
                      final start = at < 0 ? null : (at + 1 < eps.length && !eps[at + 1].upcoming ? eps[at + 1] : (at > 0 ? eps[at - 1] : null));
                      final k = '$_season/${widget.current.season}/${widget.current.number}';
                      final thumb = short ? 100.0 : (compact ? 116.0 : 148.0);
                      final extent = thumb * 9 / 16 + (short ? 12 : 16) + (short ? 2 : 4);
                      return EdgeFade(
                        shader: (r) => LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: const [Color(0x00FFFFFF), Colors.white, Colors.white, Color(0x00FFFFFF)],
                          stops: [0, 10 / r.height, 1 - 26 / r.height, 1],
                        ).createShader(r),
                        child: ValueListenableBuilder<List<WatchEntry>>(
                          valueListenable: WatchProgress.entries,
                          builder: (context, _, _) => _EpisodeList(
                            key: ValueKey(k),
                            padding: EdgeInsets.only(top: short ? 4 : 6, bottom: (short ? 14 : 30) + safe.bottom),
                            extent: extent,
                            count: eps.length,
                            startAt: at - 1,
                            itemBuilder: (context, i) {
                              final e = eps[i];
                              final playing = e.season == widget.current.season && e.number == widget.current.number;
                              return _EpisodeRow(
                                key: playing ? _currentKey : null,
                                episode: e,
                                compact: compact,
                                short: short,
                                playing: playing,
                                start: identical(e, start),
                                onTap: () => widget.onPick(e),
                                seen: _seen(e),
                                onMark: e.upcoming ? null : () => _mark(e),
                              );
                            },
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _EpisodeList extends StatefulWidget {
  const _EpisodeList({super.key, required this.padding, required this.extent, required this.count, required this.startAt, required this.itemBuilder});
  final EdgeInsets padding;
  final double extent;
  final int count;
  final int startAt;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<_EpisodeList> createState() => _EpisodeListState();
}

class _EpisodeListState extends State<_EpisodeList> {
  late final _scroll = ScrollController(initialScrollOffset: math.max(0, widget.startAt) * widget.extent);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView.builder(
    controller: _scroll,
    padding: widget.padding,
    itemExtent: widget.extent,
    itemCount: widget.count,
    itemBuilder: widget.itemBuilder,
  );
}

class _SeasonPill extends StatelessWidget {
  const _SeasonPill({required this.label, required this.selected, required this.playing, required this.onTap});
  final String label;
  final bool selected;
  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: 6),
    child: Pressable(
      onTap: onTap,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        curve: MenuInk.ease,
        padding: const EdgeInsets.symmetric(horizontal: 15),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: Colors.white.withValues(alpha: selected ? .19 : (hovered ? .1 : .06)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (playing) ...[
              Container(width: 5, height: 5, decoration: BoxDecoration(color: VesperColors.accent, shape: BoxShape.circle)),
              const SizedBox(width: 7),
            ],
            Text(
              label,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: -.1, color: selected || hovered ? Colors.white : MenuInk.dim),
            ),
          ],
        ),
      ),
    ),
  );
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({
    super.key,
    required this.episode,
    required this.playing,
    required this.compact,
    required this.onTap,
    this.short = false,
    this.start = false,
    this.entry = false,
    this.seen = false,
    this.onMark,
  });
  final EpisodeInfo episode;
  final bool playing;

  final bool seen;
  final VoidCallback? onMark;

  final bool entry;

  final bool start;
  final bool compact;
  final bool short;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final e = episode;
    final w = short ? 100.0 : (compact ? 116.0 : 148.0);
    final meta = [
      'Episode ${e.number}',
      if (e.upcoming && e.aired != null) 'Out ${e.aired!.day}/${e.aired!.month}/${e.aired!.year}' else if (e.runtime != null) '${e.runtime} min',
    ].join('  ·  ');
    return Opacity(
      opacity: onTap == null && !playing ? .45 : 1,
      child: Pressable(
        onTap: playing ? null : onTap,
        onLongPress: playing || onTap == null ? null : onMark,
        autofocus: start,
        railEntry: entry,
        builder: (context, hovered, pressed) => AnimatedScale(
          scale: pressed ? .985 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: MenuInk.ease,
            margin: EdgeInsets.symmetric(vertical: short ? 1 : 2),
            padding: EdgeInsets.all(short ? 6 : 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(19),
              color: playing ? Look.fillStrong : (hovered ? MenuInk.hover : const Color(0x00FFFFFF)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    width: w,
                    height: w * 9 / 16,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AnimatedScale(
                          scale: hovered ? 1.06 : 1,
                          duration: const Duration(milliseconds: 420),
                          curve: MenuInk.ease,
                          child: e.stillUrl() != null
                              ? CachedNetworkImage(imageUrl: e.stillUrl()!, fit: BoxFit.cover, memCacheWidth: 340, fadeInDuration: const Duration(milliseconds: 200))
                              : const ColoredBox(color: VesperDark.surfaceHi, child: Icon(Icons.movie_outlined, color: VesperDark.textFaint)),
                        ),
                        AnimatedOpacity(
                          opacity: playing || hovered ? 1 : 0,
                          duration: const Duration(milliseconds: 160),
                          child: ColoredBox(
                            color: const Color(0x73000000),
                            child: Center(child: playing ? const LiveBars(color: Colors.white, height: 19) : const Icon(Icons.play_arrow_rounded, size: 30, color: Colors.white)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(width: compact ? 11 : 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(height: compact ? 0 : 1),
                      Text(
                        e.name,
                        maxLines: compact ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 13.5 : 14.5,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.15,
                          color: playing || hovered ? Colors.white : MenuInk.body,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        playing ? 'Now playing' : (seen ? '$meta  ·  Watched' : meta),
                        style: TextStyle(fontSize: compact ? 11 : 11.5, fontWeight: FontWeight.w600, color: playing ? VesperColors.accent : MenuInk.dim),
                      ),
                      if (!compact) ...[
                        const SizedBox(height: 4),
                        Text(
                          e.overview.isEmpty ? 'No synopsis yet.' : e.overview,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, height: 1.4, color: MenuInk.dim),
                        ),
                      ],
                    ],
                  ),
                ),
                if (onMark != null)
                  Pressable(
                    tooltip: seen ? 'Mark as unwatched' : 'Mark as watched',
                    onTap: onMark,
                    focusable: false,
                    builder: (context, h, _) => Padding(
                      padding: EdgeInsets.fromLTRB(8, compact ? 2 : 4, 4, 4),
                      child: WatchedTick(seen: seen, size: compact ? 20 : 22, hovered: h || hovered),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}


Duration get upNextWait => Duration(seconds: AppSettings.autoNextSeconds.value.clamp(5, 60));

class UpNextCard extends StatefulWidget {
  const UpNextCard({
    super.key,
    required this.episode,
    required this.auto,
    required this.onPlay,
    required this.onDismiss,
    this.compact = false,
    Duration? countdown,
  }) : countdown = countdown ?? const Duration(seconds: 10);
  final EpisodeInfo episode;
  final bool auto;
  final bool compact;
  final Duration countdown;
  final VoidCallback onPlay;
  final VoidCallback onDismiss;

  @override
  State<UpNextCard> createState() => _UpNextCardState();
}

class _UpNextCardState extends State<UpNextCard> with SingleTickerProviderStateMixin {
  late final _timer = AnimationController(vsync: this, duration: widget.countdown, animationBehavior: AnimationBehavior.preserve);

  @override
  void initState() {
    super.initState();
    _timer.addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.onPlay();
    });
    if (widget.auto) _timer.forward();
  }

  @override
  void didUpdateWidget(UpNextCard old) {
    super.didUpdateWidget(old);
    if (widget.auto && !old.auto) _timer.forward(from: 0);
    if (!widget.auto && old.auto) _timer.reset();
  }

  @override
  void dispose() {
    _timer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.episode;
    final stillW = widget.compact ? 120.0 : 150.0;
    const radius = 20.0;
    return Pressable(
      onTap: widget.onPlay,
      builder: (context, hovered, pressed) => AnimatedScale(
        scale: pressed ? .98 : (hovered ? 1.015 : 1),
        duration: const Duration(milliseconds: 160),
        child: AnimatedBuilder(
          animation: _timer,
          builder: (context, child) => CustomPaint(
            foregroundPainter: widget.auto ? _EdgeTrace(progress: _timer.value, radius: radius) : null,
            child: child,
          ),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xF2101118),
              borderRadius: BorderRadius.circular(radius),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  width: stillW,
                  height: stillW * 9 / 16,
                  child: Stack(fit: StackFit.expand, children: [
                    if (e.stillUrl() != null)
                      CachedNetworkImage(imageUrl: e.stillUrl()!, fit: BoxFit.cover, memCacheWidth: NetImage.decodeWidthFor(context, stillW))
                    else
                      const ColoredBox(color: VesperDark.surfaceHi),
                    ColoredBox(color: Colors.black.withValues(alpha: hovered ? .2 : .35)),
                    const Center(child: Icon(Icons.play_arrow_rounded, size: 34, color: Colors.white)),
                  ]),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(
                      child: Text(
                        'UP NEXT  ·  ${episodeLabel(e.season, e.number)}',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: VesperColors.accent),
                      ),
                    ),
                    Pressable(
                      tooltip: 'Dismiss',
                      onTap: widget.onDismiss,
                      builder: (context, h, _) => Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: h ? .16 : .06)),
                        child: const Icon(Icons.close_rounded, size: 15),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  Text(
                    e.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, height: 1.25),
                  ),
                  const SizedBox(height: 10),
                  AnimatedBuilder(
                    animation: _timer,
                    builder: (context, _) {
                      final left = (widget.countdown.inMilliseconds * (1 - _timer.value) / 1000).ceil();
                      return Container(
                        height: 32,
                        padding: const EdgeInsets.fromLTRB(8, 0, 14, 0),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.play_arrow_rounded, size: 20, color: Colors.black),
                          const SizedBox(width: 4),
                          Text(
                            widget.auto ? 'Playing in $left' : 'Play next',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.black,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ]),
                      );
                    },
                  ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _EdgeTrace extends CustomPainter {
  _EdgeTrace({required this.progress, required this.radius});
  final double progress;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) return;
    final rrect = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)).deflate(.75);
    final path = Path()..addRRect(rrect);
    final PathMetric metric = path.computeMetrics().first;
    final trace = metric.extractPath(0, metric.length * progress);
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..color = VesperColors.accent.withValues(alpha: .35)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = VesperColors.accent;
    canvas
      ..drawPath(trace, glow)
      ..drawPath(trace, line);
  }

  @override
  bool shouldRepaint(_EdgeTrace old) => old.progress != progress;
}
