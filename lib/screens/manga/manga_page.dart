import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/app_settings.dart';
import '../../data/manga/manga_library.dart';
import '../../data/manga/plugin_comics.dart';
import '../../data/manga/sites/manga_site.dart';
import '../../data/manga/sites/site_comics.dart';
import '../../data/manga/sites/site_list.dart';
import '../../data/merge/cross_source_merge.dart';
import '../../data/sources/addons.dart';
import '../../data/sources/plugins/js_plugins.dart' show PluginCatalog;
import '../../models/manga/manga.dart';
import '../../services/manga/manga_service.dart';
import '../../widgets/common.dart';
import 'manga_widgets.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'manga_details_page.dart';
import 'manga_reader_page.dart';
import 'manga_sources_page.dart';
import '../../widgets/ambient.dart';

Future<void> openManga(
  BuildContext context,
  Manga m, {
  String? heroTag,
  List<Manga> alternates = const [],
}) => Navigator.of(context).push(
  ShellRoute(child: MangaDetailsPage(manga: m, heroTag: heroTag, initialMirrors: alternates)),
);

class MangaPage extends StatefulWidget {
  const MangaPage({super.key, this.initialTag, this.source, this.site, this.builtIn = false, this.initialQuery});

  final bool builtIn;

  final String? initialQuery;

  final String? initialTag;

  final ComicSource? source;

  final MangaSite? site;

  @override
  State<MangaPage> createState() => _MangaPageState();
}

class _MangaPageState extends State<MangaPage> {
  final _scroll = ScrollController();
  final _text = TextEditingController();
  Timer? _debounce;

  late String? _tag = widget.initialTag;
  String? _genre;
  late String _query = widget.initialQuery?.trim() ?? '';
  final _items = <Manga>[];
  final _ids = <String>{};
  int _page = 1;
  int _generation = 0;
  bool _loading = false;
  bool _done = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    MangaFavorites.load();
    MangaSites.load();
    if (_query.isNotEmpty) _text.text = _query;
    _text.addListener(_onTyped);
    _scroll.addListener(() {
      if (!_home && _scroll.position.extentAfter < 900) _loadMore();
    });
    if (_home) {
      if (_query.isNotEmpty) _searchAll();
    } else {
      _loadMore();
    }
  }

  bool get _home => widget.source == null && widget.site == null && !widget.builtIn && _tag == null;


  final _found = <({_Provider p, List<Manga> items})>[];
  int _waiting = 0, _asked = 0, _searchGen = 0;

  Future<void> _searchAll() async {
    final gen = ++_searchGen;
    final q = _query;
    setState(() {
      _found.clear();
      _waiting = 0;
      _asked = 0;
    });
    final providers = [..._providers(context, searching: true)];
    try {
      final plugins = await PluginComics.sources();
      for (final c in plugins) {
        if (c.search != null) providers.insert(1, _Provider.plugin(c));
      }
    } catch (_) {}
    if (!mounted || gen != _searchGen) return;
    setState(() => _waiting = _asked = providers.length);
    var next = 0;
    Future<void> worker() async {
      while (next < providers.length) {
        final p = providers[next++];
        var l = const <Manga>[];
        try {
          l = await p.search!(q).timeout(const Duration(seconds: 30));
        } catch (_) {}
        if (!mounted || gen != _searchGen) return;
        setState(() {
          _waiting--;
          if (l.isNotEmpty) _found.add((p: p, items: l));
        });
      }
    }

    await Future.wait([for (var w = 0; w < 10; w++) worker()]);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onTyped() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 420), () => _search(_text.text));
  }

  void _search(String q) {
    q = q.trim();
    if (q == _query) return;
    _query = q;
    if (_home) {
      if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
      _query.isEmpty ? setState(() => _searchGen++) : _searchAll();
      return;
    }
    _restart();
  }

  void _pickTag(String? tag) {
    if (tag == _tag) return;
    _tag = tag;
    _genre = null;
    if (_query.isNotEmpty) _text.clear();
    _query = '';
    _searchGen++;
    if (_home) {
      setState(() {});
      if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
      return;
    }
    _restart();
  }

  void _pickGenre(String? genre) {
    if (genre == _genre) return;
    _genre = genre;
    if (_query.isNotEmpty) _text.clear();
    _query = '';
    _restart();
  }

  void _restart() {
    _generation++;
    setState(() {
      _items.clear();
      _ids.clear();
      _page = 1;
      _done = false;
      _error = null;
      _loading = false;
    });
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || _done) return;
    final gen = _generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = widget.source;
      final site = widget.site;
      final batch = site != null
          ? (_query.isNotEmpty
                ? (site.searchable ? await SiteComics.search(site, _query, page: _page) : const <Manga>[])
                : await SiteComics.page(site, _siteList(site), page: _page))
          : s != null
          ? (_query.isNotEmpty
                ? (s.search == null ? const <Manga>[] : await PluginComics.page(s, s.search!, page: _page, search: _query))
                : await PluginComics.page(s, _list(s), page: _page, genre: _genre))
          : _query.isNotEmpty
          ? await mangaService.searchManga(_query, page: _page)
          : await mangaService.getManga(page: _page, tag: _tag);
      if (!mounted || gen != _generation) return;
      setState(() {
        final fresh = batch.where((m) => _ids.add(m.id)).toList();
        _items.addAll(fresh);
        _page++;
        _done = fresh.isEmpty;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  PluginCatalog _list(ComicSource s) => s.shelves.where((c) => c.name == _tag).firstOrNull ?? s.shelves.first;

  String _siteList(MangaSite s) => s.lists.contains(_tag) ? _tag! : s.lists.first;

  @override
  Widget build(BuildContext context) {
    final ff = Layout.of(context);
    final phone = ff == FormFactor.phone;
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);
    final coverW = switch (ff) {
      FormFactor.phone => 112.0,
      FormFactor.tablet => 140.0,
      FormFactor.desktop => (MediaQuery.sizeOf(context).width * .1).clamp(150.0, 190.0),
    };
    final browsing = _query.isEmpty;
    final source = widget.source;
    final site = widget.site;
    final tags = site != null ? (site.lists.length > 1 ? site.lists : const <String>[]) : source != null ? [for (final c in source.shelves) c.name] : MangaService.availableTags;
    final all = source == null && site == null;
    final picked = site != null ? _siteList(site) : source != null ? _list(source).name : _tag;
    final activeShelf = source == null || source.shelves.isEmpty ? null : _list(source);
    final genres = activeShelf?.genres ?? const <String>[];

    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        const Positioned(top: -220, right: -160, child: PageGlow()),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(controller: _scroll, slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, top, right, 18),
              sliver: SliverToBoxAdapter(
                child: SectionHeader(
                  title: site?.name ?? source?.name ?? _tag ?? (widget.builtIn ? _builtInName : 'Manga'),
                  subtitle: site != null
                      ? '${languageName(site.lang)} · ${site.id}'
                      : widget.builtIn && _tag == null
                      ? 'Built in · weebcentral.com'
                      : source != null
                      ? 'From ${source.addon.name}'
                      : _tag == null
                      ? 'Read series, one chapter at a time'
                      : 'Manga tagged $_tag',
                  trailing: _home
                      ? PillButton(label: 'Sources', icon: Icons.travel_explore_rounded, onTap: () => openMangaSources(context))
                      : site != null
                      ? ValueListenableBuilder<List<String>>(
                          valueListenable: MangaSites.pinned,
                          builder: (context, pinned, _) => PillButton(
                            label: pinned.contains(site.id) ? 'Pinned' : 'Pin',
                            icon: pinned.contains(site.id) ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                            onTap: () => MangaSites.togglePin(site),
                          ),
                        )
                      : null,
                ),
              ),
            ),
            if (site != null ? site.searchable : (source == null || source.search != null))
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, 0, right, 14),
              sliver: SliverToBoxAdapter(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 620),
                    child: FadeSlideIn(
                      delay: const Duration(milliseconds: 90),
                      offset: 10,
                      child: VesperSearchField(
                        controller: _text,
                        hint: 'Search manga',
                        busy: _home ? _waiting > 0 && _found.isEmpty : _loading && !browsing && _items.isEmpty,
                        onSubmit: _search,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (tags.isNotEmpty)
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 34,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.only(left: inset, right: right),
                    itemCount: tags.length + (all ? 1 : 0),
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, i) => all && i == 0
                        ? FilterChipPill(label: widget.builtIn ? 'All' : 'Everything', selected: _tag == null && browsing, onTap: () => _pickTag(null))
                        : FilterChipPill(
                            label: tags[i - (all ? 1 : 0)],
                            selected: browsing && picked == tags[i - (all ? 1 : 0)],
                            onTap: () => _pickTag(tags[i - (all ? 1 : 0)]),
                          ),
                  ),
                ),
              ),
            if (genres.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: 10)),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 34,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.only(left: inset, right: right),
                    itemCount: genres.length + (activeShelf?.genreRequired == true ? 0 : 1),
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, i) {
                      final req = activeShelf?.genreRequired == true;
                      if (!req && i == 0) {
                        return FilterChipPill(label: 'All genres', selected: _genre == null && browsing, onTap: () => _pickGenre(null));
                      }
                      final g = genres[i - (req ? 0 : 1)];
                      final sel = browsing && (_genre == g || (req && _genre == null && i == 0));
                      return FilterChipPill(label: g, selected: sel, onTap: () => _pickGenre(g));
                    },
                  ),
                ),
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 26)),
            if (_home && browsing) ...[
              SliverToBoxAdapter(child: _ContinueShelf(coverW: coverW)),
              SliverToBoxAdapter(child: _FavoritesShelf(coverW: coverW)),
              ..._providerSliders(context, coverW),
              SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
            ] else if (_home) ...[
              if (_found.isNotEmpty)
                SliverToBoxAdapter(child: _mergedSearchShelf(coverW)),
              SliverList.builder(
                itemCount: _found.length,
                itemBuilder: (context, i) => _providerShelf(context, _found[i].p, coverW, found: _found[i].items),
              ),
              SliverToBoxAdapter(child: _searchFooter()),
              SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
            ] else if (source != null || site != null || widget.builtIn && _tag == null)
              SliverToBoxAdapter(child: ShelfHeader(title: browsing ? picked ?? 'Browse' : 'Results for "$_query"'))
            else
              SliverToBoxAdapter(child: ShelfHeader(title: browsing ? 'Browse' : 'Results for "$_query"')),
            if (!_home) ...[
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 4, right, 0),
                sliver: _grid(coverW),
              ),
              SliverToBoxAdapter(child: _footer()),
              SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
            ],
          ]),
        ),
      ]),
    );
  }

  static const _builtInName = 'WeebCentral';

  List<_Provider> _providers(BuildContext context, {bool searching = false}) {
    if (AppSettings.userSourcesOnly.value) return const [];
    final adult = MangaSites.adult.value;
    final pinned = MangaSites.pinned.value;
    final activeSites = MangaSites.active;
    final langs = activeSites.map((l) => l.lang.split('-').first).toSet().toList();
    final at = {for (final (i, s) in activeSites.indexed) s.id: i};
    int rank(MangaSite s) {
      final p = pinned.indexOf(s.id);
      if (p >= 0) return p;
      final l = s.lang.split('-').first;
      return 1000 + (l == 'en' ? 0 : 1 + langs.indexOf(l)) * 1000 + at[s.id]!;
    }

    final sites = [for (final s in activeSites) if ((adult || !s.nsfw) && (!searching || s.searchable)) s]..sort((a, b) => rank(a) - rank(b));
    return [
      _Provider(
        key: 'builtin',
        name: _builtInName,
        list: 'Latest',
        latest: () => mangaService.getManga(page: 1),
        search: (q) => mangaService.searchManga(q, page: 1),
        open: (q) => MangaPage(builtIn: true, initialQuery: q),
      ),
      for (final s in sites) _Provider.site(s),
    ];
  }

  List<Widget> _providerSliders(BuildContext context, double coverW) => [
        SliverToBoxAdapter(
          child: ValueListenableBuilder<bool>(
            valueListenable: AppSettings.userSourcesOnly,
            builder: (context, userOnly, _) => userOnly
                ? const SizedBox.shrink()
                : _providerShelf(context, _providers(context).first, coverW),
          ),
        ),
        SliverToBoxAdapter(child: _PluginShelves(coverW: coverW)),
        ListenableBuilder(
          listenable: Listenable.merge([MangaSites.pinned, MangaSites.adult, AppSettings.userSourcesOnly]),
          builder: (context, _) {
            final all = _providers(context);
            final rest = all.length > 1 ? all.skip(1).toList() : const <_Provider>[];
            return SliverList.builder(itemCount: rest.length, itemBuilder: (context, i) => _providerShelf(context, rest[i], coverW));
          },
        ),
      ];

  Widget _providerShelf(BuildContext context, _Provider p, double coverW, {List<Manga>? found}) => Shelf<Object>(
        key: ValueKey('provider/${p.key}/${found == null ? '' : '$_searchGen/$_query'}'),
        title: found == null ? '${p.name} · ${p.list}' : 'Results from ${p.name}',
        hideOnError: true,
        load: () async {
          final l = found ?? await p.latest();
          return l.isEmpty ? const <Object>[] : <Object>[...l.take(19), p];
        },
        itemWidth: coverW,
        itemHeight: coverW * 1.5 + 38,
        itemBuilder: (context, item, _) => switch (item) {
          final Manga m => MangaCard(
            manga: m,
            heroTag: 'manga/${p.key}/${m.id}',
            onTap: () => openManga(context, m, heroTag: 'manga/${p.key}/${m.id}'),
          ),
          _ => _SeeAll(open: () => p.open(found == null ? null : _query), width: coverW, height: coverW * 1.5),
        },
      );

  Widget _mergedSearchShelf(double coverW) {
    final merged = mergeByTitle<Manga>(
      items: [for (final r in _found) ...r.items],
      titleOf: (m) => m.title,
      idOf: (m) => m.id,
      coverOf: (m) => m.coverNormal ?? m.coverSmall ?? '',
      sourceKeyOf: mangaSourceKey,
    )..sort((a, b) => b.sourceCount.compareTo(a.sourceCount));
    if (merged.isEmpty) return const SizedBox.shrink();
    return Shelf<MergedGroup<Manga>>(
      key: ValueKey('manga/merged/$_query/${merged.length}/${_found.length}'),
      title: 'Merged Matches',
      load: () async => merged,
      itemWidth: coverW,
      itemHeight: coverW * 1.5 + 38,
      itemBuilder: (context, grp, i) {
        final m = grp.primary;
        final srcName = mangaSourceName(m);
        return MangaCard(
          manga: m,
          heroTag: 'manga/merged/${m.id}/$i',
          caption: grp.alternates.isEmpty ? srcName : '$srcName +${grp.alternates.length}',
          sourceBadge: grp.sourceCount > 1 ? '${grp.sourceCount} sources' : null,
          onTap: () => openManga(context, m, heroTag: 'manga/merged/${m.id}/$i', alternates: grp.alternates),
        );
      },
    );
  }

  Widget _searchFooter() {
    if (_waiting > 0) {
      return Padding(
        padding: const EdgeInsets.all(28),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.accent)),
          const SizedBox(width: 12),
          Flexible(
            child: Text('Searching ${_asked - _waiting} of $_asked sources…', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: VesperColors.textDim)),
          ),
        ]),
      );
    }
    if (_found.isEmpty && _asked > 0) {
      return EmptyState(icon: Icons.search_off_rounded, title: 'No results for "$_query"', body: 'None of the $_asked sources has it. Try another title.');
    }
    return const SizedBox(height: 12);
  }

  Widget _grid(double coverW) {
    if (_items.isEmpty && _loading) {
      return captionedGrid(
        maxWidth: coverW,
        aspect: 1.5,
        caption: 40,
        itemCount: 18,
        itemBuilder: (_, _) => Shimmer(child: SkeletonBox(width: coverW, height: coverW * 1.5 + 40, radius: 7)),
      );
    }
    return captionedGrid(
      maxWidth: coverW,
      aspect: 1.5,
      caption: 40,
      itemCount: _items.length,
      itemBuilder: (context, i) {
        final m = _items[i];
        final tag = 'manga/grid/${m.id}';
        return FadeSlideIn(
          key: ValueKey(m.id),
          delay: Duration(milliseconds: 25 * (i % 12)),
          offset: 10,
          child: MangaCard(manga: m, heroTag: tag, onTap: () => openManga(context, m, heroTag: tag)),
        );
      },
    );
  }

  Widget _footer() {
    if (_error != null) {
      return EmptyState(
        icon: Icons.wifi_off_rounded,
        title: "Couldn't load manga",
        body: 'Check your connection and try again.',
        action: ('Retry', _loadMore),
      );
    }
    if (_done && _items.isEmpty) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: _query.isEmpty ? 'Nothing here yet' : 'No results for "$_query"',
        body: 'Try a different title or tag.',
      );
    }
    if (_loading && _items.isNotEmpty) {
      return Padding(
        padding: EdgeInsets.all(28),
        child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.accent))),
      );
    }
    return const SizedBox(height: 12);
  }
}

class _ContinueShelf extends StatelessWidget {
  const _ContinueShelf({required this.coverW});
  final double coverW;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: MangaHistory.revision,
        builder: (context, rev, _) => FutureBuilder<List<MangaProgress>>(
          key: ValueKey(rev),
          future: MangaHistory.load(),
          builder: (context, snap) {
            final rows = snap.data ?? const <MangaProgress>[];
            if (rows.isEmpty) return const SizedBox.shrink();
            return Shelf<MangaProgress>(
              key: ValueKey('continue/$rev'),
              title: 'Continue reading',
              load: () async => rows,
              itemWidth: coverW,
              itemHeight: coverW * 1.5 + 38,
              itemBuilder: (context, p, _) {
                final tag = 'manga/continue/${p.manga.id}';
                return MangaCard(
                  manga: p.manga,
                  heroTag: tag,
                  caption: p.chapterLabel ?? 'Chapter ${p.chapterIndex + 1}',
                  onTap: () => resumeReading(context, p),
                  onRemove: () => MangaHistory.remove(p.manga),
                );
              },
            );
          },
        ),
      );
}

class _FavoritesShelf extends StatelessWidget {
  const _FavoritesShelf({required this.coverW});
  final double coverW;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<Manga>>(
        valueListenable: MangaFavorites.items,
        builder: (context, favs, _) {
          if (favs.isEmpty) return const SizedBox.shrink();
          return Shelf<Manga>(
            key: ValueKey('favs/${favs.length}/${favs.first.id}'),
            title: 'Favorites',
            load: () async => favs,
            itemWidth: coverW,
            itemHeight: coverW * 1.5 + 38,
            maxItems: 60,
            itemBuilder: (context, m, _) {
              final tag = 'manga/favs/${m.id}';
              return MangaCard(manga: m, heroTag: tag, onTap: () => openManga(context, m, heroTag: tag));
            },
          );
        },
      );
}

class _PluginShelves extends StatelessWidget {
  const _PluginShelves({required this.coverW});
  final double coverW;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([Addons.list, MangaSites.adult]),
    builder: (context, _) {
      final addons = Addons.list.value;
      final showAdult = MangaSites.adult.value;
      return FutureBuilder<List<ComicSource>>(
        key: ValueKey(Object.hashAll([showAdult, for (final a in addons) if (a.plugins) '${a.manifestUrl}${a.enabled}${a.comicsOff.join(',')}'])),
        future: PluginComics.sources(),
        builder: (context, snap) {
          final sources = [
            for (final s in snap.data ?? const <ComicSource>[])
              if (s.shelves.isNotEmpty &&
                  (showAdult || (!s.plugin.isAdult && !s.addon.isAdult && !s.plugin.catalogs.any((c) => Addons.isAdultRepo('${c.type} ${c.name}')))))
                s,
          ];
          if (sources.isEmpty) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final s in sources)
                Shelf<Object>(
                  key: ValueKey('comics/${s.key}'),
                  title: '${s.name} · ${s.shelves.first.name}',
                  hideOnError: true,
                  load: () async {
                    final l = await PluginComics.page(s, s.shelves.first);
                    return l.isEmpty ? const <Object>[] : <Object>[...l.take(19), s];
                  },
                  itemWidth: coverW,
                  itemHeight: coverW * 1.5 + 38,
                  itemBuilder: (context, item, _) => switch (item) {
                    final Manga m => MangaCard(
                      manga: m,
                      heroTag: 'manga/plugin/${s.key}/${m.id}',
                      onTap: () => openManga(context, m, heroTag: 'manga/plugin/${s.key}/${m.id}'),
                    ),
                    _ => _SeeAll(open: () => MangaPage(source: s), width: coverW, height: coverW * 1.5),
                  },
                ),
            ],
          );
        },
      );
    },
  );
}

class _SeeAll extends StatelessWidget {
  const _SeeAll({required this.open, required this.width, required this.height});
  final Widget Function() open;
  final double width, height;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: width,
        height: height,
        child: OutlineCard(
          label: 'See all',
          onTap: () => Navigator.of(context).push(ShellRoute(child: open())),
          builder: (hovered) => ColoredBox(
            color: hovered ? VesperColors.surfaceHi : const Color(0xFF0D0D0F),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.arrow_forward_rounded, size: 26, color: hovered ? VesperColors.text : VesperColors.textDim),
                const SizedBox(height: 8),
                Text('See all', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: hovered ? VesperColors.text : VesperColors.textDim)),
              ],
            ),
          ),
        ),
      ),
    ],
  );
}

class _Provider {
  const _Provider({required this.key, required this.name, required this.list, required this.latest, this.search, required this.open});

  factory _Provider.site(MangaSite s) => _Provider(
        key: 'site/${s.id}',
        name: s.name,
        list: s.lists.first,
        latest: () => SiteComics.page(s, s.lists.first),
        search: s.searchable ? (q) => SiteComics.search(s, q) : null,
        open: (q) => MangaPage(site: s, initialQuery: q),
      );

  factory _Provider.plugin(ComicSource c) => _Provider(
        key: 'plugin/${c.key}',
        name: c.name,
        list: c.shelves.isEmpty ? 'Latest' : c.shelves.first.name,
        latest: () => c.shelves.isEmpty ? Future.value(const <Manga>[]) : PluginComics.page(c, c.shelves.first),
        search: c.search == null ? null : (q) => PluginComics.page(c, c.search!, search: q),
        open: (q) => MangaPage(source: c, initialQuery: q),
      );

  final String key, name;

  final String list;
  final Future<List<Manga>> Function() latest;
  final Future<List<Manga>> Function(String query)? search;

  final Widget Function(String? query) open;
}
