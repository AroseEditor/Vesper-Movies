import 'dart:async';
import 'dart:io' show File, Platform;

import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/merge/cross_source_merge.dart';
import '../../data/novel/epub_picker.dart';
import '../../data/novel/local_epub.dart';
import '../../data/novel/novel_library.dart';
import '../../data/novel/novel_plugins.dart';
import '../../data/sources/addons.dart';
import '../../dpad/dpad_traversal.dart' show DpadRail;
import '../../models/novel/novel.dart';
import '../../widgets/common.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'novel_details_page.dart';
import 'novel_sources_page.dart';
import '../../widgets/ambient.dart';

Future<void> openNovel(
  BuildContext context,
  Novel n, {
  String? heroTag,
  List<Novel> alternates = const [],
}) => Navigator.of(context).push(
  ShellRoute(child: NovelDetailsPage(novel: n, heroTag: heroTag, initialMirrors: alternates)),
);

class NovelsPage extends StatefulWidget {
  const NovelsPage({super.key, this.source, this.initialQuery});

  final NovelSource? source;

  final String? initialQuery;

  @override
  State<NovelsPage> createState() => _NovelsPageState();
}

class _NovelsPageState extends State<NovelsPage> {
  final _scroll = ScrollController();
  final _text = TextEditingController();
  Timer? _debounce;

  late String _query = widget.initialQuery?.trim() ?? '';

  bool get _hub => widget.source == null;

  @override
  void initState() {
    super.initState();
    if (_query.isNotEmpty) _text.text = _query;
    _text.addListener(_onTyped);
    _scroll.addListener(() {
      if (!_hub && _scroll.position.extentAfter < 900) _loadMore();
    });
    if (_hub) {
      Addons.list.addListener(_refreshSources);
      NovelSourcesPrefs.changes.addListener(_onPrefsChanged);
      _refreshSources();
    } else {
      _loadFilters();
      _loadMore();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    if (_hub) {
      Addons.list.removeListener(_refreshSources);
      NovelSourcesPrefs.changes.removeListener(_onPrefsChanged);
    }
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
    if (!mounted || q == _query) return;
    _query = q;
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    if (_hub) {
      _query.isEmpty ? setState(() => _searchGen++) : _searchAll();
      return;
    }
    _restart();
  }


  List<NovelSource> _sources = const [];
  bool _sourcesLoading = true;

  void _onPrefsChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshSources() async {
    final list = await NovelPlugins.sources();
    if (!mounted) return;
    setState(() {
      _sources = list;
      _sourcesLoading = false;
    });
    if (_query.isNotEmpty) _searchAll();
  }

  List<NovelSource> _featured() {
    final pinned = NovelSourcesPrefs.pinned.value;
    final lang = NovelSourcesPrefs.selectedLang.value;
    final inLang = [for (final s in _sources) if (lang == 'All' || s.lang.trim() == lang) s];
    final pool = inLang.isNotEmpty ? inLang : _sources;
    final starred = [for (final s in pool) if (pinned.contains(s.key)) s];
    if (starred.isNotEmpty) return starred;
    final english = [for (final s in pool) if (s.lang.toLowerCase().contains('en')) s];
    return (english.isNotEmpty ? english : pool).take(6).toList();
  }

  final _found = <({NovelSource source, List<Novel> items})>[];
  int _waiting = 0, _asked = 0, _searchGen = 0;

  Future<void> _searchAll() async {
    final gen = ++_searchGen;
    final q = _query;
    final asked = _featured().take(8).toList();
    setState(() {
      _found.clear();
      _waiting = _asked = asked.length;
    });
    await Future.wait([
      for (final s in asked)
        () async {
          var l = const <Novel>[];
          try {
            l = await NovelPlugins.search(s, q).timeout(const Duration(seconds: 30));
          } catch (_) {}
          if (!mounted || gen != _searchGen) return;
          setState(() {
            _waiting--;
            if (l.isNotEmpty) _found.add((source: s, items: l));
          });
        }(),
    ]);
  }


  bool _latest = false;
  final _items = <Novel>[];
  final _ids = <String>{};
  int _page = 1;
  int _gen = 0;
  bool _loading = false;
  bool _done = false;
  Object? _error;
  List<NovelFilterField> _filterFields = const [];
  Map<String, Object?> _filterValues = const {};

  Future<void> _loadFilters() async {
    final s = widget.source;
    if (s == null) return;
    final fields = await NovelPlugins.filters(s);
    if (!mounted || fields.isEmpty) return;
    setState(() {
      _filterFields = fields;
      _filterValues = _defaultFilters(fields);
    });
  }

  static Map<String, Object?> _defaultFilters(List<NovelFilterField> fields) => {
    for (final f in fields)
      f.key: {
        'type': f.type,
        'value': f.defaultValue is List ? List<String>.from(f.defaultValue as List) : f.defaultValue,
      },
  };

  int _filtersSet() {
    var count = 0;
    for (final f in _filterFields) {
      final cur = (_filterValues[f.key] as Map?)?['value'];
      final def = f.defaultValue;
      if (cur is List && def is List) {
        if (cur.length != def.length || !cur.toSet().containsAll(def)) count++;
      } else if (cur != def) {
        count++;
      }
    }
    return count;
  }

  void _pickLatest(bool latest) {
    if (latest == _latest && _query.isEmpty) return;
    _latest = latest;
    if (_query.isNotEmpty) {
      _query = '';
      _text.clear();
    }
    _restart();
  }

  void _restart() {
    _gen++;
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
    final s = widget.source;
    if (s == null || _loading || _done) return;
    final g = _gen;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final batch = _query.isNotEmpty
          ? await NovelPlugins.search(s, _query, page: _page)
          : await NovelPlugins.popular(s, page: _page, latest: _latest, filters: _filterFields.isEmpty ? const {} : _filterValues);
      if (!mounted || g != _gen) return;
      setState(() {
        final fresh = batch.where((n) => _ids.add(n.id)).toList();
        _items.addAll(fresh);
        _page++;
        _done = fresh.isEmpty;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || g != _gen) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _openFilters() async {
    if (_filterFields.isEmpty) return;
    final picked = await showModalBottomSheet<Map<String, Object?>>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: VesperColors.surfaceHi,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => _FiltersSheet(title: widget.source!.name, fields: _filterFields, values: _filterValues, defaults: _defaultFilters(_filterFields)),
    );
    if (picked == null || !mounted) return;
    setState(() => _filterValues = picked);
    _restart();
  }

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
    final s = widget.source;

    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        const Positioned(top: -220, right: -160, child: PageGlow()),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(controller: _scroll, slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, top, right, 18),
              sliver: SliverToBoxAdapter(child: _header(s)),
            ),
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
                        hint: s == null ? 'Search novels' : 'Search ${s.name}',
                        busy: _hub ? _waiting > 0 && _found.isEmpty : _loading && _query.isNotEmpty && _items.isEmpty,
                        onSubmit: _search,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (s != null) SliverToBoxAdapter(child: _chips(inset, right)),
            const SliverToBoxAdapter(child: SizedBox(height: 26)),
            if (s == null) ..._hubSlivers(coverW) else ..._gridSlivers(coverW, inset, right),
          ]),
        ),
      ]),
    );
  }

  bool _adding = false;

  Future<void> _addEpub() async {
    if (_adding) return;
    void say(String words) {
      if (mounted) showToast(context, Text(words, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
    }

    String? path;
    try {
      path = await pickEpubFile();
    } catch (_) {
      return say('This device has no file picker.');
    }
    if (path == null || !mounted) return;
    setState(() => _adding = true);
    try {
      final novel = await LocalEpubs.add(path);
      if (Platform.isAndroid) File(path).delete().then((_) {}, onError: (Object _) {});
      if (mounted) unawaited(openNovel(context, novel));
    } on EpubException catch (e) {
      say(e.message);
    } catch (_) {
      say("That file couldn't be read as an EPUB.");
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Widget _header(NovelSource? s) {
    if (s == null) {
      return SectionHeader(
        title: 'Novels',
        subtitle: 'Read web and light novels, one chapter at a time',
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (canPickEpub) ...[
            if (Layout.isPhone(context))
              GlassIconButton(icon: Icons.file_open_rounded, label: 'Open an EPUB book', onTap: _addEpub, size: 46)
            else
              PillButton(label: _adding ? 'Adding…' : 'Open EPUB', icon: Icons.file_open_rounded, onTap: _addEpub),
            const SizedBox(width: 8),
          ],
          PillButton(label: 'Sources', icon: Icons.travel_explore_rounded, onTap: () => openNovelSources(context)),
        ]),
      );
    }
    final host = Uri.tryParse(s.site)?.host ?? '';
    final about = [if (s.lang.trim().isNotEmpty) s.lang.trim(), if (host.isNotEmpty) host];
    return SectionHeader(
      title: s.name,
      subtitle: about.isEmpty ? 'Novel source' : about.join(' · '),
      trailing: ValueListenableBuilder<Set<String>>(
        valueListenable: NovelSourcesPrefs.pinned,
        builder: (context, pinned, _) => PillButton(
          label: pinned.contains(s.key) ? 'Pinned' : 'Pin',
          icon: pinned.contains(s.key) ? Icons.push_pin_rounded : Icons.push_pin_outlined,
          onTap: () => NovelSourcesPrefs.togglePin(s.key),
        ),
      ),
    );
  }

  Widget _chips(double inset, double right) {
    final set = _filtersSet();
    final browsing = _query.isEmpty;
    return SizedBox(
      height: 34,
      child: DpadRail(
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.only(left: inset, right: right),
          children: [
            FilterChipPill(label: 'Popular', selected: browsing && !_latest, onTap: () => _pickLatest(false)),
            const SizedBox(width: 8),
            FilterChipPill(label: 'Latest', selected: browsing && _latest, onTap: () => _pickLatest(true)),
            if (_filterFields.isNotEmpty) ...[
              const SizedBox(width: 16),
              FilterChipPill(label: set > 0 ? 'Filters · $set' : 'Filters', icon: Icons.tune_rounded, selected: set > 0, onTap: _openFilters),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _hubSlivers(double coverW) {
    if (_query.isNotEmpty) {
      return [
        if (_found.isNotEmpty) SliverToBoxAdapter(child: _mergedShelf(coverW)),
        SliverList.builder(
          itemCount: _found.length,
          itemBuilder: (context, i) => _sourceShelf(context, _found[i].source, coverW, found: _found[i].items),
        ),
        SliverToBoxAdapter(child: _searchFooter()),
        SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
      ];
    }
    final featured = _featured();
    return [
      SliverToBoxAdapter(child: _ContinueShelf(coverW: coverW)),
      SliverToBoxAdapter(child: _FavoritesShelf(coverW: coverW)),
      SliverToBoxAdapter(child: _BooksShelf(coverW: coverW)),
      if (_sourcesLoading)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(36),
            child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.accent))),
          ),
        )
      else if (featured.isEmpty)
        SliverToBoxAdapter(
          child: Column(children: [
            const EmptyState(
              icon: Icons.extension_rounded,
              title: 'No novel sources yet',
              body: 'Add a novel plugin repository in Sources to browse and read. Each plugin is fetched when you first open it.',
            ),
            PillButton(label: 'Open Sources', icon: Icons.travel_explore_rounded, primary: true, onTap: () => openNovelSources(context)),
          ]),
        )
      else
        SliverList.builder(itemCount: featured.length, itemBuilder: (context, i) => _sourceShelf(context, featured[i], coverW)),
      SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
    ];
  }

  Widget _sourceShelf(BuildContext context, NovelSource s, double coverW, {List<Novel>? found}) => Shelf<Object>(
    key: ValueKey('novels/${s.key}/${found == null ? '' : '$_searchGen/$_query'}'),
    title: found == null ? '${s.name} · Popular' : 'Results from ${s.name}',
    hideOnError: true,
    load: () async {
      final l = found ?? await NovelPlugins.popular(s);
      return l.isEmpty ? const <Object>[] : <Object>[...l.take(19), s];
    },
    itemWidth: coverW,
    itemHeight: coverW * 1.5 + 38,
    itemBuilder: (context, item, _) => switch (item) {
      final Novel n => _NovelCard(
        novel: n,
        heroTag: 'novel/${found == null ? 'list' : 'found'}/${s.key}/${n.id}',
        onTap: () => openNovel(context, n, heroTag: 'novel/${found == null ? 'list' : 'found'}/${s.key}/${n.id}'),
      ),
      _ => _SeeAll(open: () => NovelsPage(source: s, initialQuery: found == null ? null : _query), width: coverW, height: coverW * 1.5),
    },
  );

  Widget _mergedShelf(double coverW) {
    final merged = mergeByTitle<Novel>(
      items: [for (final r in _found) ...r.items],
      titleOf: (n) => n.title,
      idOf: (n) => n.id,
      coverOf: (n) => n.cover,
      sourceKeyOf: (n) => '${n.sourceRepo}|${n.sourcePluginId}',
    )..removeWhere((g) => g.sourceCount < 2);
    if (merged.isEmpty) return const SizedBox.shrink();
    merged.sort((a, b) => b.sourceCount.compareTo(a.sourceCount));
    return Shelf<MergedGroup<Novel>>(
      key: ValueKey('novels/merged/$_searchGen/${merged.length}/${_found.length}'),
      title: 'Found on more than one source',
      load: () async => merged,
      itemWidth: coverW,
      itemHeight: coverW * 1.5 + 38,
      itemBuilder: (context, grp, i) {
        final n = grp.primary;
        return _NovelCard(
          novel: n,
          heroTag: 'novel/merged/${n.id}/$i',
          caption: '${n.sourceName} +${grp.alternates.length}',
          sourceBadge: '${grp.sourceCount} sources',
          onTap: () => openNovel(context, n, heroTag: 'novel/merged/${n.id}/$i', alternates: grp.alternates),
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
    if (_found.isEmpty) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: 'No results for "$_query"',
        body: _asked == 0 ? 'Add a novel source in Sources first.' : 'None of the $_asked sources has it. Try another title.',
      );
    }
    return const SizedBox(height: 12);
  }

  List<Widget> _gridSlivers(double coverW, double inset, double right) => [
    SliverToBoxAdapter(child: ShelfHeader(title: _query.isNotEmpty ? 'Results for "$_query"' : (_latest ? 'Latest' : 'Popular'))),
    SliverPadding(padding: EdgeInsets.fromLTRB(inset, 4, right, 0), sliver: _grid(coverW)),
    SliverToBoxAdapter(child: _footer()),
    SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
  ];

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
    final key = widget.source!.key;
    return captionedGrid(
      maxWidth: coverW,
      aspect: 1.5,
      caption: 40,
      itemCount: _items.length,
      itemBuilder: (context, i) {
        final n = _items[i];
        final tag = 'novel/grid/$key/${n.id}';
        return FadeSlideIn(
          key: ValueKey(n.id),
          delay: Duration(milliseconds: 25 * (i % 12)),
          offset: 10,
          child: _NovelCard(novel: n, heroTag: tag, onTap: () => openNovel(context, n, heroTag: tag)),
        );
      },
    );
  }

  Widget _footer() {
    if (_error != null) {
      return Column(children: [
        EmptyState(icon: Icons.wifi_off_rounded, title: "Couldn't load novels", body: '${widget.source!.name} did not answer. Check your connection and try again.'),
        PillButton(label: 'Try again', icon: Icons.refresh_rounded, onTap: _loadMore),
      ]);
    }
    if (_done && _items.isEmpty) {
      return EmptyState(
        icon: Icons.search_off_rounded,
        title: _query.isEmpty ? 'Nothing here yet' : 'No results for "$_query"',
        body: _query.isEmpty ? '${widget.source!.name} returned no novels for this list.' : 'Try another title.',
      );
    }
    if (_loading && _items.isNotEmpty) {
      return Padding(
        padding: const EdgeInsets.all(28),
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
    valueListenable: NovelHistory.revision,
    builder: (context, rev, _) => FutureBuilder<List<NovelProgress>>(
      key: ValueKey(rev),
      future: NovelHistory.load(),
      builder: (context, snap) {
        final rows = snap.data ?? const <NovelProgress>[];
        if (rows.isEmpty) return const SizedBox.shrink();
        final shown = Object.hashAll([for (final p in rows) '${p.novel.id}/${p.chapterIndex}/${(p.scrollFraction * 10).floor()}']);
        return Shelf<NovelProgress>(
          key: ValueKey('novels/continue/$shown'),
          title: 'Continue reading',
          load: () async => rows,
          itemWidth: coverW,
          itemHeight: coverW * 1.5 + 38,
          itemBuilder: (context, p, _) {
            final tag = 'novel/continue/${p.novel.id}';
            return _NovelCard(
              novel: p.novel,
              heroTag: tag,
              caption: p.chapterName?.trim().isNotEmpty == true ? p.chapterName!.trim() : 'Chapter ${p.chapterIndex + 1}',
              progress: p.scrollFraction,
              onTap: () => openNovel(context, p.novel, heroTag: tag),
              onRemove: () => NovelHistory.remove(p.novel),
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
  Widget build(BuildContext context) => ValueListenableBuilder<List<Novel>>(
    valueListenable: NovelFavorites.items,
    builder: (context, favs, _) {
      if (favs.isEmpty) return const SizedBox.shrink();
      return Shelf<Novel>(
        key: ValueKey('novels/favs/${favs.length}/${favs.first.id}'),
        title: 'Favorites',
        load: () async => favs,
        itemWidth: coverW,
        itemHeight: coverW * 1.5 + 38,
        maxItems: 60,
        itemBuilder: (context, n, _) {
          final tag = 'novel/favs/${n.id}';
          return _NovelCard(novel: n, heroTag: tag, onTap: () => openNovel(context, n, heroTag: tag));
        },
      );
    },
  );
}

class _BooksShelf extends StatelessWidget {
  const _BooksShelf({required this.coverW});
  final double coverW;

  static Future<void> _remove(BuildContext context, Novel n) async {
    await LocalEpubs.remove(n);
    await NovelHistory.remove(n);
    if (NovelFavorites.contains(n)) await NovelFavorites.toggle(n);
    if (context.mounted) {
      showToast(context, Text('Removed from your books: ${n.title}', maxLines: 1, overflow: TextOverflow.ellipsis), icon: Icons.delete_outline_rounded);
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<Novel>>(
    valueListenable: LocalEpubs.items,
    builder: (context, books, _) {
      if (books.isEmpty) return const SizedBox.shrink();
      return Shelf<Novel>(
        key: ValueKey('novels/books/${books.length}/${books.first.id}'),
        title: 'Your books',
        load: () async => books,
        itemWidth: coverW,
        itemHeight: coverW * 1.5 + 38,
        maxItems: 80,
        itemBuilder: (context, n, _) {
          final tag = 'novel/books/${n.id}';
          return _NovelCard(novel: n, heroTag: tag, onTap: () => openNovel(context, n, heroTag: tag), onRemove: () => _remove(context, n));
        },
      );
    },
  );
}

class _NovelCard extends StatelessWidget {
  const _NovelCard({
    required this.novel,
    required this.heroTag,
    required this.onTap,
    this.caption,
    this.sourceBadge,
    this.onRemove,
    this.progress,
  });

  final Novel novel;
  final String heroTag;
  final VoidCallback onTap;

  final String? caption;

  final String? sourceBadge;

  final VoidCallback? onRemove;

  final double? progress;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Expanded(
      child: OutlineCard(
        label: novel.title,
        onTap: onTap,
        onLongPress: onRemove,
        builder: (hovered) => Stack(fit: StackFit.expand, children: [
          Hero(tag: heroTag, child: NetImage(url: novel.cover, fallback: Icons.auto_stories_rounded)),
          IgnorePointer(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              color: Colors.black.withValues(alpha: hovered ? 0 : .08),
            ),
          ),
          if (NovelFavorites.contains(novel))
            Positioned(
              top: 6,
              right: 6,
              child: Icon(Icons.favorite_rounded, size: 16, color: VesperColors.accent, shadows: const [Shadow(blurRadius: 8)]),
            ),
          if (progress != null && progress! > .01)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                height: 3,
                color: Colors.black.withValues(alpha: .55),
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(widthFactor: progress!.clamp(0.0, 1.0), child: ColoredBox(color: VesperColors.accent)),
              ),
            ),
          if (sourceBadge != null)
            Positioned(
              bottom: 6,
              right: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: Colors.black.withValues(alpha: .78),
                ),
                child: Text(sourceBadge!, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: VesperColors.accent)),
              ),
            ),
          if (onRemove != null)
            Positioned(
              top: 6,
              left: 6,
              child: AnimatedOpacity(
                opacity: hovered || Layout.isPhone(context) ? 1 : 0,
                duration: const Duration(milliseconds: 160),
                child: Pressable(
                  onTap: onRemove,
                  focusable: false,
                  builder: (context, h, _) => AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: h ? Colors.white : Colors.black.withValues(alpha: .72)),
                    child: Icon(Icons.close_rounded, size: 16, color: h ? Colors.black : Colors.white),
                  ),
                ),
              ),
            ),
        ]),
      ),
    ),
    const SizedBox(height: 7),
    Text(novel.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
    const SizedBox(height: 1),
    Text(
      caption ?? (novel.sourceName.isEmpty ? 'Novel' : novel.sourceName),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 11, color: caption != null ? VesperColors.accent : VesperColors.textFaint),
    ),
  ]);
}

class _SeeAll extends StatelessWidget {
  const _SeeAll({required this.open, required this.width, required this.height});
  final Widget Function() open;
  final double width, height;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    SizedBox(
      width: width,
      height: height,
      child: OutlineCard(
        label: 'See all',
        onTap: () => Navigator.of(context).push(ShellRoute(child: open())),
        builder: (hovered) => ColoredBox(
          color: hovered ? VesperColors.surfaceHi : const Color(0xFF0D0D0F),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.arrow_forward_rounded, size: 26, color: hovered ? VesperColors.text : VesperColors.textDim),
            const SizedBox(height: 8),
            Text('See all', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: hovered ? VesperColors.text : VesperColors.textDim)),
          ]),
        ),
      ),
    ),
  ]);
}

class _FiltersSheet extends StatefulWidget {
  const _FiltersSheet({required this.title, required this.fields, required this.values, required this.defaults});
  final String title;
  final List<NovelFilterField> fields;
  final Map<String, Object?> values;
  final Map<String, Object?> defaults;

  @override
  State<_FiltersSheet> createState() => _FiltersSheetState();
}

class _FiltersSheetState extends State<_FiltersSheet> {
  late Map<String, Object?> _draft = _copy(widget.values);

  static Map<String, Object?> _copy(Map<String, Object?> from) => {
    for (final e in from.entries)
      e.key: e.value is Map
          ? {
              ...(e.value as Map),
              if ((e.value as Map)['value'] is List) 'value': List<String>.from((e.value as Map)['value'] as List),
            }
          : e.value,
  };

  Object? _value(NovelFilterField f) => (_draft[f.key] as Map?)?['value'];
  void _set(NovelFilterField f, Object? v) => setState(() => _draft[f.key] = {'type': f.type, 'value': v});

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(phone ? 18 : 26, 18, phone ? 18 : 26, 12),
            child: Row(children: [
              Expanded(
                child: Text(phone ? 'Filters' : 'Filters · ${widget.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 10),
              PillButton(label: 'Reset', icon: Icons.restart_alt_rounded, onTap: () => setState(() => _draft = _copy(widget.defaults))),
              const SizedBox(width: 8),
              PillButton(label: 'Apply', icon: Icons.check_rounded, primary: true, onTap: () => Navigator.of(context).pop(_draft)),
            ]),
          ),
          Divider(height: 1, color: VesperColors.stroke),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(phone ? 18 : 26, 16, phone ? 18 : 26, 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final f in widget.fields) ...[
                  Text(f.label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: VesperColors.textSoft)),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    if (f.type == 'Switch')
                      FilterChipPill(
                        label: _value(f) == true ? 'On' : 'Off',
                        icon: _value(f) == true ? Icons.check_rounded : null,
                        selected: _value(f) == true,
                        onTap: () => _set(f, _value(f) != true),
                      )
                    else if (f.type == 'Checkbox' || f.type == 'XCheckbox')
                      for (final o in f.options)
                        FilterChipPill(
                          label: o.label,
                          selected: ((_value(f) as List?) ?? const []).contains(o.value),
                          onTap: () {
                            final cur = List<String>.from(((_value(f) as List?) ?? const []).cast<String>());
                            if (!cur.remove(o.value)) cur.add(o.value);
                            _set(f, cur);
                          },
                        )
                    else
                      for (final o in f.options) FilterChipPill(label: o.label, selected: '${_value(f) ?? ''}' == o.value, onTap: () => _set(f, o.value)),
                  ]),
                  const SizedBox(height: 18),
                ],
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}
