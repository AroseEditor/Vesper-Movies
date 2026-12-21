import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';

import '../../core/layout.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/logs/perf.dart';
import '../../core/theme.dart';
import '../../core/tv_theme.dart';
import '../../data/app_settings.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/catalog/tmdb_reach.dart';
import '../../data/sources/addons.dart';
import '../../dpad/dpad_navigator.dart';
import '../../dpad/dpad_reveal.dart';
import '../../dpad/dpad_traversal.dart' show DpadStart;
import '../../widgets/common.dart';
import '../../widgets/dialogs/tmdb_help.dart' show installTmdbHelp;
import '../../widgets/hero_carousel.dart';
import 'package:cached_network_image/cached_network_image.dart';

import '../../data/playback/watch_progress.dart';
import 'addon_home.dart';
import 'continue_watching.dart';
import 'home_look.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/tv.dart' show TvCard;

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _idleToSpotlight = Duration(seconds: 10);

  final _scroll = ScrollController();
  final _focus = FocusNode();
  final _heroKey = GlobalKey<HeroCarouselState>();
  final _feed = HomeFeed.instance;
  late Future<List<Media>> _hero = _loadHero();

  late String _heroFrom = _heroSource;
  String get _heroSource => Addons.tmdbOn
      ? 'tmdb'
      : [
          for (final r in MetaAddons.catalogs)
            if (r.catalog.board && AddonHome.isAllowedOnHome(r.addon, r.catalog)) r.key,
        ].take(3).join(',');
  Future<List<Media>> _loadHero() => TmdbReach.again(() => Addons.tmdbOn ? _feed.hero() : AddonHome.hero());

  String get _addonsShown {
    String ref(CatalogRef r) => '${r.key}=${r.title}${r.catalog.genreRequired ? '/${r.catalog.genres.firstOrNull}' : ''}';
    String addon(Addon a) {
      if (a.manifestUrl == Addon.tmdb.manifestUrl) return '${a.manifestUrl} ${a.enabled}';
      final (rows, more) = AddonHome.split(a);
      return '${a.manifestUrl} ${a.enabled} ${a.name}: ${rows.map(ref).join(', ')} | ${more.map(ref).join(', ')}';
    }

    return [
      Addons.tmdbOn,
      Addons.catalogAddons.isNotEmpty,
      AppSettings.showAdultHomeCatalogs.value,
      _heroSource,
      AddonHome.genreSource?.key,
      for (final a in _order) addon(a),
    ].join('\n');
  }

  late String _shownAddons;

  void _onAddons() {
    if (!mounted) return;
    if (afterBuild(_onAddons)) return;
    final shown = _addonsShown;
    if (shown == _shownAddons) return;
    _shownAddons = shown;
    setState(() {
      final from = _heroSource;
      if (from == _heroFrom) return;
      _heroFrom = from;
      _hero = _loadHero();
    });
  }

  bool _immersive = false;
  Timer? _idle;
  DateTime _lastExit = DateTime(0);
  double _immersiveDragDy = 0;
  double _panZoomDy = 0;
  final Map<int, double> _activePointers = <int, double>{};

  bool get _pageActive =>
      mounted &&
      // ignore: deprecated_member_use
      TickerMode.of(context) &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_pageActive) {
      _idle?.cancel();
      _activePointers.clear();
      _immersiveDragDy = 0;
      _panZoomDy = 0;
      if (_immersive) {
        _immersive = false;
        _lastExit = DateTime.now();
      }
    } else {
      _armIdle();
    }
  }

  void _onLook() {
    if (!mounted) return;
    if (afterBuild(_onLook)) return;
    if (!HomeLook.hero && _immersive) return _setImmersive(false);
    setState(() {});
    _armIdle();
  }

  void _onUnreleased() {
    if (!mounted) return;
    if (afterBuild(_onUnreleased)) return;
    setState(() => _hero = _loadHero());
  }

  bool _heroFailed = false;
  void _onReach() {
    if (!mounted || !_heroFailed) return;
    setState(() => _hero = _loadHero()..ignore());
  }

  @override
  void initState() {
    super.initState();
    installTmdbHelp();
    TmdbReach.retry.addListener(_onReach);
    _scroll.addListener(_onScroll);
    _shownAddons = _addonsShown;
    Addons.list.addListener(_onAddons);
    AppSettings.showAdultHomeCatalogs.addListener(_onAddons);
    HomeLook.changes.addListener(_onLook);
    AppSettings.unreleased.addListener(_onUnreleased);
  }

  @override
  void dispose() {
    TmdbReach.retry.removeListener(_onReach);
    AppSettings.unreleased.removeListener(_onUnreleased);
    HomeLook.changes.removeListener(_onLook);
    AppSettings.showAdultHomeCatalogs.removeListener(_onAddons);
    Addons.list.removeListener(_onAddons);
    _idle?.cancel();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool get _atTop => !_scroll.hasClients || _scroll.offset <= 1;

  bool get _cooledDown =>
      DateTime.now().difference(_lastExit) > const Duration(milliseconds: 600);

  void _onScroll() {
    if (_immersive) {
      if (!_atTop) _setImmersive(false);
      return;
    }
    if (!_atTop || !_cooledDown) return;
    if (_scroll.position.userScrollDirection == ScrollDirection.forward) {
      _setImmersive(true);
    }
  }

  void _exitFromGesture() {
    _immersiveDragDy = 0;
    _panZoomDy = 0;
    _activePointers.clear();
    if (_immersive) _setImmersive(false);
  }

  void _armIdle() {
    _idle?.cancel();
    if (_immersive || !HomeLook.hero || !_pageActive) return;
    _idle = Timer(_idleToSpotlight, () {
      if (_pageActive && _atTop) _setImmersive(true);
    });
  }

  void _setImmersive(bool value) {
    if (value == _immersive || (value && (Layout.isPhone(context) || PlatformDetector.isPhone(context) || !HomeLook.hero || !_pageActive))) return;
    if (value && !_atTop) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeInOutCubic,
      );
    }
    perfMark(value ? 'enter spotlight' : 'leave spotlight');
    setState(() => _immersive = value);
    if (!value) {
      _lastExit = DateTime.now();
      _armIdle();
    }
  }

  bool get _heroFocused {
    final hero = _heroKey.currentContext;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (hero == null || focused == null) return false;
    var inside = false;
    focused.visitAncestorElements((e) {
      inside = identical(e, hero);
      return !inside;
    });
    return inside;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    _armIdle();
    final hero = _heroKey.currentState;
    final key = e.logicalKey;
    if (_immersive) {
      if (key == LogicalKeyboardKey.arrowRight) {
        hero?.next();
      } else if (key == LogicalKeyboardKey.arrowLeft) {
        hero?.prev();
      } else if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.pageDown || key.isBackKey) {
        if (e is KeyDownEvent) _setImmersive(false);
      } else if (key != LogicalKeyboardKey.arrowUp) {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && _atTop && _heroFocused) {
      _setImmersive(true);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _onPointerSignal(PointerSignalEvent e) {
    _armIdle();
    if (e is! PointerScrollEvent) return;
    final dy = e.scrollDelta.dy;
    if (_immersive && dy > 0) {
      _exitFromGesture();
    } else if (!_immersive && dy < 0 && _atTop && _cooledDown) {
      _setImmersive(true);
    }
  }

  void _onPointerDown(PointerDownEvent e) {
    _armIdle();
    _activePointers[e.pointer] = e.position.dy;
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (!_immersive) return;
    final startY = _activePointers[e.pointer];
    if (startY == null) return;
    if (e.position.dy - startY <= -12) _exitFromGesture();
  }

  void _onPointerUpOrCancel(PointerEvent e) {
    _activePointers.remove(e.pointer);
  }

  void _onPanZoom(PointerPanZoomUpdateEvent e) {
    _armIdle();
    final dy = e.panDelta.dy;
    _panZoomDy += dy;
    if (_immersive && (_panZoomDy <= -6 || dy < -4)) {
      _exitFromGesture();
    } else if (!_immersive && (_panZoomDy >= 10 || dy > 4) && _atTop && _cooledDown) {
      _panZoomDy = 0;
      _setImmersive(true);
    }
  }

  List<Addon> get _order {
    final l = Addons.list.value;
    return [
      if (!l.any((a) => a.manifestUrl == Addon.tmdb.manifestUrl)) Addon.tmdb,
      for (final a in l)
        if (a.enabled && (a.manifestUrl == Addon.tmdb.manifestUrl || (!a.builtIn && a.catalogs.isNotEmpty)) && HomeLook.rowsOf(a)) a,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final ff = Layout.of(context);
    final phone = ff == FormFactor.phone;
    final w = size.width;
    if (phone && _immersive) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _setImmersive(false) : null);

    final tv = tvLook;
    final heroH = phone
        ? (size.height * .74).clamp(460.0, 700.0)
        : tv
            ? size.height * .8
            : (size.height * .86).clamp(500.0, 1200.0);

    final cards = HomeLook.cards;
    final scale = HomeLook.size.scale;
    final logos = HomeLook.logos;
    final names = HomeLook.names;
    final showHero = HomeLook.hero;
    final categories = HomeLook.categories;
    final standIns = cards != HomeCards.classic;
    final shapes = RowShapes(cards);

    final posterW = scale * (tv
        ? 124.0
        : switch (ff) {
            FormFactor.phone => 108.0,
            FormFactor.tablet => 128.0,
            FormFactor.desktop => (w * .106).clamp(140.0, 200.0),
          });
    final landW = scale * (tv
        ? 196.0
        : switch (ff) {
            FormFactor.phone => 230.0,
            FormFactor.tablet => 250.0,
            FormFactor.desktop => (w * .2).clamp(250.0, 380.0),
          });
    final topW = cards == HomeCards.backdrops
        ? landW
        : scale * (tv
            ? 196.0
            : switch (ff) {
            FormFactor.phone => 200.0,
            FormFactor.tablet => 210.0,
            FormFactor.desktop => (w * .14).clamp(200.0, 270.0),
          });
    final titleH = tv ? TvCard.textHeight(context) : 0.0;
    final titleSubH = tv ? TvCard.textHeight(context, subtitle: true) : 0.0;

    Widget posters(String title, Future<List<Media>> Function() load, {bool ranked = false}) =>
        Shelf<Media>(
          title: title,
          load: load,
          maxItems: ranked ? 10 : 20,
          itemWidth: posterW,
          itemHeight: posterW * 1.5 + (tv ? titleH : (names ? CardName.height : 0)),
          itemBuilder: (_, m, i) =>
              PosterCard(media: m, heroTag: 'home/$title/${m.key}', named: names, rank: ranked ? i + 1 : null),
        );
    Widget landscape(String title, Future<List<Media>> Function() load) =>
        Shelf<Media>(
          title: title,
          load: load,
          itemWidth: landW,
          itemHeight: landW * 9 / 16 + titleSubH,
          itemBuilder: (_, m, _) => LandscapeCard(media: m, logo: logos, standIns: standIns),
        );
    Widget titles(String title, Future<List<Media>> Function() load, CardShape own) =>
        shapes.next(own) == CardShape.poster ? posters(title, load) : landscape(title, load);
    Widget top10(String title, Future<List<Media>> Function() load) =>
        shapes.next(CardShape.backdrop) == CardShape.poster
            ? posters(title, load, ranked: true)
            : Shelf<Media>(
                title: title,
                load: load,
                maxItems: 10,
                itemWidth: topW,
                itemHeight: topW * 9 / 16,
                itemBuilder: (_, m, i) => Top10Card(media: m, rank: i + 1),
              );
    List<ShelfLook> addonLooks(Addon a) => [
      for (final s in shapes.take(AddonHome.split(a).$1.length, CardShape.poster))
        ShelfLook(shape: s, landscapeWidth: landW, logos: logos, names: names, standIns: standIns),
    ];

    final unreleased = ValueKey('unreleased/${AppSettings.unreleased.value}');
    Widget row(Key key, Widget child) => IgnorePointer(
      key: key,
      ignoring: _immersive,
      child: ExcludeFocus(
        excluding: _immersive,
        child: _FadeAway(hidden: _immersive, child: KeyedSubtree(key: unreleased, child: child)),
      ),
    );

    return Focus(
      focusNode: _focus,
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Listener(
        onPointerHover: (_) => _armIdle(),
        onPointerDown: _onPointerDown,
        onPointerMove: _onPointerMove,
        onPointerUp: _onPointerUpOrCancel,
        onPointerCancel: _onPointerUpOrCancel,
        onPointerSignal: _onPointerSignal,
        onPointerPanZoomStart: (_) => _panZoomDy = 0,
        onPointerPanZoomUpdate: _onPanZoom,
        onPointerPanZoomEnd: (_) => _panZoomDy = 0,
        child: PageScrollbar(
          controller: _scroll,
          hidden: _immersive,
          child: GestureDetector(
            onVerticalDragStart: _immersive ? (_) => _immersiveDragDy = 0 : null,
            onVerticalDragUpdate: _immersive
                ? (d) {
                    _immersiveDragDy += d.delta.dy;
                    if (_immersiveDragDy <= -8) _exitFromGesture();
                  }
                : null,
            onVerticalDragEnd: _immersive ? (_) => _immersiveDragDy = 0 : null,
            onVerticalDragCancel: _immersive ? () => _immersiveDragDy = 0 : null,
            child: ListView(
              controller: _scroll,
              // ignore: deprecated_member_use
              cacheExtent: size.height,
              padding: EdgeInsets.only(
                bottom: phone ? 90 + MediaQuery.paddingOf(context).bottom : 40,
              ),
              physics: _immersive ? const NeverScrollableScrollPhysics() : null,
              children: [
                if (!showHero)
                  SizedBox(height: Layout.topChrome(context) + (phone ? 12 : 26))
                else
                FutureBuilder<List<Media>>(
                  future: _hero,
                  builder: (context, snap) {
                    _heroFailed = snap.hasError;
                    if (snap.hasError) {
                      return _HeroError(
                        from: Addons.tmdbOn ? 'TMDB' : 'your addons',
                        onRetry: () => setState(() => _hero = _loadHero()),
                      );
                    }
                    final items = (snap.data ?? const <Media>[])
                        .where((m) => m.backdropPath != null)
                        .take(8)
                        .toList();
                    if (items.isEmpty && snap.connectionState == ConnectionState.done && !Addons.tmdbOn) {
                      return SizedBox(height: Layout.topChrome(context) + 12);
                    }
                    if (items.isEmpty) {
                      return SizedBox(
                        height: tv ? size.height : heroH,
                        child: Padding(
                          padding: HeroCarousel.frame(context),
                          child: Shimmer(
                            child: SkeletonBox(width: double.infinity, height: double.infinity, radius: HeroCarousel.corner(context)),
                          ),
                        ),
                      );
                    }
                    return DpadRevealBlock(
                      child: HeroCarousel(
                        key: _heroKey,
                        items: items,
                        scroll: _scroll,
                        immersive: _immersive,
                        height: _immersive ? size.height : heroH,
                      ),
                    );
                  },
                ),
                row(const ValueKey('top'), SizedBox(height: phone ? 8 : 4)),
                row(
                  const ValueKey('continue'),
                  ContinueWatchingRow(
                    posterWidth: cards == HomeCards.posters ? posterW : null,
                    scale: scale,
                    logos: logos,
                    names: names,
                  ),
                ),
                for (final a in _order)
                  if (a.manifestUrl == Addon.tmdb.manifestUrl) ...[
                    row(const ValueKey('tmdb/hot'), titles('Hot right now', _feed.hero, CardShape.backdrop)),
                    row(
                      const ValueKey('tmdb/because'),
                      _BecauseRow(
                        hero: _hero,
                        feed: _feed,
                        posterWidth: posterW,
                        shape: shapes.next(CardShape.poster),
                        landscapeWidth: landW,
                        logos: logos,
                        names: names,
                        standIns: standIns,
                      ),
                    ),
                    row(const ValueKey('tmdb/top-films'), top10("Today's top 10 films", _feed.topMoviesToday)),
                    row(const ValueKey('tmdb/series'), titles('Series everyone is watching', _feed.popularTv, CardShape.poster)),
                    row(
                      const ValueKey('tmdb/services'),
                      Shelf<WatchProvider>(
                        title: 'Streaming services',
                        load: _feed.providers,
                        itemWidth: (phone ? 120 : (tv ? 150 : 172)) * scale,
                        itemHeight: (phone ? 92 : (tv ? 100 : 118)) * scale,
                        maxItems: 40,
                        itemBuilder: (_, p, _) => PlatformTile(provider: p),
                      ),
                    ),
                    row(const ValueKey('tmdb/cinemas'), titles('In cinemas now', _feed.nowPlaying, CardShape.backdrop)),
                    row(const ValueKey('tmdb/anime'), titles('Anime picks', _feed.anime, CardShape.poster)),
                    row(const ValueKey('tmdb/top-series'), top10("Today's top 10 series", _feed.topTvToday)),
                    if (categories) row(const ValueKey('tmdb/genres'), const GenreGrid()),
                    row(const ValueKey('tmdb/greats'), titles('All-time greats', _feed.topRated, CardShape.poster)),
                    row(const ValueKey('tmdb/soon'), titles('Coming soon', _feed.upcoming, CardShape.backdrop)),
                  ] else
                    for (final piece in AddonSection(addon: a, posterWidth: posterW, looks: addonLooks(a), collections: categories).pieces(context))
                      row(piece.key!, piece),
                if (!Addons.tmdbOn)
                  if (!Addons.catalogAddons.any((a) => AddonHome.isAllowedOnHome(a)))
                    row(const ValueKey('no-metadata'), const NoMetadata())
                  else if (categories)
                    row(const ValueKey('addon-genres'), const AddonGenreGrid()),
                row(const ValueKey('footer'), const _Footer()),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FadeAway extends StatelessWidget {
  const _FadeAway({required this.hidden, required this.child});
  final bool hidden;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: hidden ? 1 : 0),
    duration: const Duration(milliseconds: 380),
    curve: Curves.easeOut,
    child: child,
    builder: (context, t, child) => Stack(
      children: [
        child!,
        if (t > 0)
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(color: VesperColors.bg.withValues(alpha: t)),
            ),
          ),
      ],
    ),
  );
}

class _HeroError extends StatelessWidget {
  const _HeroError({required this.from, required this.onRetry});
  final String from;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 420,
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.cloud_off_rounded,
            size: 36,
            color: VesperColors.textFaint,
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder<bool>(
            valueListenable: TmdbReach.offline,
            builder: (context, offline, _) => Text(
              offline ? "You're offline. Connect to the internet and try again." : "Couldn't reach $from. Check your connection.",
              textAlign: TextAlign.center,
              style: TextStyle(color: VesperColors.textDim),
            ),
          ),
          const SizedBox(height: 14),
          TextButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    ),
  );
}

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(Layout.inset(context), 18, 24, 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 22),
        const Row(
          children: [
            VesperMark(size: 24),
            SizedBox(width: 8),
            VesperWordmark(fontSize: 15),
          ],
        ),
        const SizedBox(height: 10),
        Pressable(
          onTap: () => openDiscord(context),
          builder: (context, hovered, _) => Padding(
            padding: const EdgeInsets.fromLTRB(0, 6, 16, 6),
            child: Text(
              'Discord',
              style: TextStyle(
                fontSize: 12,
                color: hovered ? VesperColors.text : VesperColors.textFaint,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'This product uses the TMDB API but is not endorsed or certified by TMDB.',
          style: TextStyle(fontSize: 11, color: VesperColors.textFaint),
        ),
      ],
    ),
  );
}

class _BecauseRow extends StatefulWidget {
  const _BecauseRow({
    required this.hero,
    required this.feed,
    required this.posterWidth,
    required this.shape,
    required this.landscapeWidth,
    required this.logos,
    required this.names,
    required this.standIns,
  });
  final Future<List<Media>> hero;
  final HomeFeed feed;
  final double posterWidth;

  final CardShape shape;
  final double landscapeWidth;
  final bool logos;
  final bool names;
  final bool standIns;

  @override
  State<_BecauseRow> createState() => _BecauseRowState();
}

class _BecauseRowState extends State<_BecauseRow> {
  String? _pickedKey;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<WatchEntry>>(
    valueListenable: WatchProgress.entries,
    builder: (context, entries, _) => FutureBuilder<List<Media>>(
      future: widget.hero,
      builder: (context, snap) {
        final watching = [for (final e in entries) if (e.inContinue && !e.media.anime && !e.media.isAddon) e.media];
        final keys = {for (final m in watching) m.key};
        final trending = [for (final m in snap.data ?? const <Media>[]) if (!keys.contains(m.key)) m].take(8).toList();
        final all = [...watching, ...trending];
        if (all.isEmpty) return const SizedBox.shrink();
        final seed = all.where((m) => m.key == _pickedKey).firstOrNull ?? all.first;
        final wide = widget.shape == CardShape.backdrop;
        final w = wide ? widget.landscapeWidth : widget.posterWidth;
        return Shelf<Media>(
          key: ValueKey('because/${seed.key}'),
          title: 'If you like ${seed.title}',
          titleWidget: _SeedPicker(
            seed: seed,
            watching: watching,
            trending: trending,
            onPick: (m) => setState(() => _pickedKey = m.key),
          ),
          load: () => widget.feed.because(seed),
          itemWidth: w,
          itemHeight: tvLook
              ? (wide ? w * 9 / 16 + TvCard.textHeight(context, subtitle: true) : w * 1.5 + TvCard.textHeight(context))
              : (wide ? w * 9 / 16 : w * 1.5 + (widget.names ? CardName.height : 0)),
          itemBuilder: (_, m, _) => wide
              ? LandscapeCard(media: m, logo: widget.logos, standIns: widget.standIns)
              : PosterCard(media: m, heroTag: 'home/because/${seed.key}/${m.key}', named: widget.names),
        );
      },
    ),
  );
}

class _SeedPicker extends StatelessWidget {
  const _SeedPicker({required this.seed, required this.watching, required this.trending, required this.onPick});
  final Media seed;
  final List<Media> watching;
  final List<Media> trending;
  final ValueChanged<Media> onPick;

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    return Row(children: [
      const Text('If you like '),
      Flexible(
        child: MenuAnchor(
          alignmentOffset: const Offset(0, 6),
          style: MenuStyle(
            backgroundColor: WidgetStatePropertyAll(VesperColors.bg.withValues(alpha: 0.97)),
            surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
            elevation: const WidgetStatePropertyAll(18),
            shadowColor: const WidgetStatePropertyAll(Color(0xCC000000)),
            padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 8)),
            maximumSize: WidgetStatePropertyAll(Size(phone ? 300 : 340, 440)),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
            ),
          ),
          menuChildren: [
            if (watching.isNotEmpty) ...[
              const _MenuLabel('CONTINUE WATCHING'),
              for (final m in watching) _SeedItem(media: m, selected: m.key == seed.key, onTap: () => onPick(m)),
            ],
            if (trending.isNotEmpty) ...[
              if (watching.isNotEmpty) Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), color: VesperColors.ink.withValues(alpha: .07)),
              const _MenuLabel('TRENDING'),
              for (final m in trending) _SeedItem(media: m, selected: m.key == seed.key, onTap: () => onPick(m)),
            ],
          ],
          builder: (context, controller, _) => Pressable(
            onTap: () => controller.isOpen ? controller.close() : controller.open(),
            builder: (context, hovered, _) => AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.fromLTRB(8, 2, 4, 2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: VesperColors.accent.withValues(alpha: hovered || controller.isOpen ? .16 : .08),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: Text(seed.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
                AnimatedRotation(
                  turns: controller.isOpen ? .5 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: VesperColors.accent),
                ),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }
}

class _MenuLabel extends StatelessWidget {
  const _MenuLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
    child: Text(text, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: VesperColors.textFaint)),
  );
}

class _SeedItem extends StatelessWidget {
  const _SeedItem({required this.media, required this.selected, required this.onTap});
  final Media media;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => DpadStart(
    start: selected,
    child: MenuItemButton(
      onPressed: onTap,
      style: ButtonStyle(
        padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10, vertical: 6)),
        overlayColor: WidgetStatePropertyAll(VesperColors.ink.withValues(alpha: .06)),
        minimumSize: const WidgetStatePropertyAll(Size(260, 0)),
      ),
      child: Row(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: SizedBox(
            width: 30,
            height: 45,
            child: media.poster() == null
                ? ColoredBox(color: VesperColors.surface)
                : CachedNetworkImage(
                    imageUrl: media.poster()!,
                    httpHeaders: netImageHeaders(media.poster()!),
                    fit: BoxFit.cover,
                    memCacheWidth: decodeWidth(context, 30),
                    errorWidget: (_, _, _) => ColoredBox(color: VesperColors.surface),
                  ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(
              media.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, fontWeight: selected ? FontWeight.w800 : FontWeight.w600, color: selected ? Colors.white : VesperColors.textSoft),
            ),
            const SizedBox(height: 2),
            Text(
              [media.kind, media.year ?? ''].where((s) => s.isNotEmpty).join('  ·  '),
              style: TextStyle(fontSize: 11, color: VesperColors.textFaint),
            ),
          ]),
        ),
        if (selected) ...[
          const SizedBox(width: 8),
          Icon(Icons.check_rounded, size: 18, color: VesperColors.accent),
        ],
      ]),
    ),
  );
}

