import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/look.dart';
import '../../core/format.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/catalog/discover.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/catalog/tmdb_reach.dart';
import '../../data/sources/addons.dart';
import '../../data/sources/plugins/plugin_catalogs.dart' show PluginCatalogs;
import '../../dpad/dpad_traversal.dart' show DpadRail;
import '../../widgets/common.dart';
import '../../widgets/dialogs/tmdb_help.dart' show installTmdbHelp;
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart' show NetImage, GenreChip, GenreLegend, VesperSearchField;
import '../home/addon_home.dart' show NoMetadata, afterBuild;
import '../profile/plugin_index_page.dart' show PluginIndexPage;
import '../../widgets/ambient.dart';

@immutable
class DiscoverCatalogGroup {
  const DiscoverCatalogGroup({
    required this.key,
    required this.label,
    required this.addon,
    required this.feeds,
    required this.note,
  });

  final String key;
  final String label;
  final Addon addon;
  final List<({CatalogRef ref, String label})> feeds;
  final String? note;

  CatalogRef get defaultCatalog => feeds.first.ref;

  bool contains(CatalogRef? c) => c != null && feeds.any((f) => f.ref == c);

  static int _feedRank(String rawLabel) {
    final low = rawLabel.trim().toLowerCase();
    if (low == 'popular' || low.startsWith('popular ') || low == 'trending' || low.startsWith('trending ') || low == 'hot' || low == 'featured') {
      return 0;
    }
    if (low == 'top rated' || low == 'top' || low.startsWith('top ') || low == 'best' || low == 'highest rated') {
      return 1;
    }
    if (low == 'latest' ||
        low.startsWith('latest ') ||
        low == 'recent' ||
        low.startsWith('recent') ||
        low == 'newest' ||
        low == 'new' ||
        low.startsWith('new ')) {
      return 2;
    }
    if (low == 'a-z' || low == 'a–z' || low == 'alphabetical') {
      return 3;
    }
    if (low == 'oldest') {
      return 4;
    }
    return 5;
  }

  static List<DiscoverCatalogGroup> group(List<CatalogRef> catalogs) {
    if (catalogs.isEmpty) return const [];
    final buckets = <String, ({String label, Addon addon, List<({CatalogRef ref, String feed})> items})>{};
    final order = <String>[];
    for (final r in catalogs) {
      final isPlugin = r.addon.plugins && r.catalog.id.contains('/');
      final String key;
      final String groupLabel;
      final String feedLabel;
      if (isPlugin) {
        final pluginId = r.catalog.id.substring(0, r.catalog.id.indexOf('/'));
        key = '${r.addon.manifestUrl}|plugin:$pluginId';
        final sep = r.catalog.name.indexOf(' · ');
        if (sep > 0) {
          groupLabel = r.catalog.name.substring(0, sep).trim();
          feedLabel = r.catalog.name.substring(sep + 3).trim();
        } else {
          final plain = PluginCatalogs.plainName(r.catalog.name);
          groupLabel = plain.isNotEmpty ? plain : r.addon.name;
          feedLabel = r.catalog.name.isNotEmpty ? r.catalog.name : MetaAddons.typeLabel(r.catalog.type);
        }
      } else {
        key = '${r.addon.manifestUrl}|addon';
        groupLabel = r.addon.name;
        feedLabel = r.catalog.name.isNotEmpty ? r.catalog.name : MetaAddons.typeLabel(r.catalog.type);
      }
      final existing = buckets[key];
      if (existing == null) {
        order.add(key);
        buckets[key] = (label: groupLabel, addon: r.addon, items: [(ref: r, feed: feedLabel)]);
      } else {
        existing.items.add((ref: r, feed: feedLabel));
      }
    }

    final distinctRepos = {for (final k in order) buckets[k]!.addon.manifestUrl}.length;
    final out = <DiscoverCatalogGroup>[];
    for (final key in order) {
      final b = buckets[key]!;
      final counts = <String, int>{};
      for (final item in b.items) {
        final low = item.feed.toLowerCase();
        counts[low] = (counts[low] ?? 0) + 1;
      }
      final indexed = [
        for (var i = 0; i < b.items.length; i++)
          (
            index: i,
            rank: _feedRank(b.items[i].feed),
            ref: b.items[i].ref,
            label: (counts[b.items[i].feed.toLowerCase()] ?? 0) > 1
                ? '${b.items[i].feed} · ${MetaAddons.typeLabel(b.items[i].ref.catalog.type)}'
                : b.items[i].feed,
          ),
      ]..sort((a, c) => a.rank != c.rank ? a.rank.compareTo(c.rank) : a.index.compareTo(c.index));

      final showNote = distinctRepos > 1 &&
          b.addon.plugins &&
          !b.addon.name.toLowerCase().contains(b.label.toLowerCase());
      out.add(
        DiscoverCatalogGroup(
          key: key,
          label: b.label,
          addon: b.addon,
          feeds: [for (final e in indexed) (ref: e.ref, label: e.label)],
          note: showNote ? b.addon.name : null,
        ),
      );
    }
    return out;
  }
}

class DiscoverPage extends StatefulWidget {
  const DiscoverPage({
    super.key,
    this.title = 'Discover',
    this.subtitle = 'Movies and TV shows',
    this.initial = const DiscoverQuery(),
    this.logo,
    this.catalog,
    this.genre,
  });

  final String title;
  final String subtitle;
  final DiscoverQuery initial;

  final String? logo;

  final CatalogRef? catalog;
  final String? genre;

  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  late List<CatalogRef> _catalogs = _fitting();
  late List<DiscoverCatalogGroup> _groups = DiscoverCatalogGroup.group(_catalogs);

  static bool _isShortsCatalog(AddonCatalog c) =>
      c.type == 'shorts' || c.type == 'short' || c.name.toLowerCase().contains('short');

  bool get _hasTmdbFeed => Addons.tmdbOn && widget.initial.type != MediaType.shorts;

  List<CatalogRef> _fitting() {
    final q = widget.initial;
    final tmdbOnly = widget.catalog == null && (widget.logo != null || q.providers.isNotEmpty || q.companies.isNotEmpty || q.networks.isNotEmpty || q.hasGenres);
    if (tmdbOnly && Addons.tmdbOn) return const <CatalogRef>[];
    bool fits(AddonCatalog c) => switch (q.type) {
      MediaType.movie => c.type == 'movie',
      MediaType.shorts => _isShortsCatalog(c),
      MediaType.tv => c.type != 'movie' && !_isShortsCatalog(c),
      MediaType.all => true,
    };
    final all = [for (final r in MetaAddons.catalogs) if (r.catalog.browsable && (widget.catalog != null || fits(r.catalog))) r];
    return [if (widget.catalog != null && !all.contains(widget.catalog)) widget.catalog!, ...all];
  }

  late final CatalogRef? _first = widget.catalog ?? (_hasTmdbFeed ? null : _groups.firstOrNull?.defaultCatalog);

  bool get _empty => !_hasTmdbFeed && (_made?.catalog ?? _first) == null && _catalogs.isEmpty;

  DiscoverCatalogGroup? _groupFor(CatalogRef? cat) {
    if (cat == null) return null;
    for (final g in _groups) {
      if (g.contains(cat)) return g;
    }
    return null;
  }

  void _onAddons() {
    if (!mounted) return;
    if (afterBuild(_onAddons)) return;
    setState(() {
      _catalogs = _fitting();
      _groups = DiscoverCatalogGroup.group(_catalogs);
      final made = _made;
      if (made == null) return;
      final cat = made.catalog;
      if (cat != null && !_catalogs.contains(cat)) {
        _browse(_hasTmdbFeed ? null : _groups.firstOrNull?.defaultCatalog);
      } else if (cat == null && !_hasTmdbFeed && _groups.isNotEmpty) {
        _browse(_groups.first.defaultCatalog);
      }
    });
  }

  DiscoverController? _made;
  DiscoverController get _c => _made ??= DiscoverController(
    widget.initial,
    _first,
    widget.genre ?? (_first?.catalog.genreRequired == true ? _first!.catalog.genres.firstOrNull : null),
  );
  final _scroll = ScrollController();
  final _filterScroll = ScrollController();
  final _search = TextEditingController();

  void _browse(CatalogRef? r) {
    _c.browse(r, genre: r != null && r.catalog.genreRequired ? r.catalog.genres.firstOrNull : null);
    if (_scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
  }

  void _pickGroup(DiscoverCatalogGroup? g) {
    if (g == null) {
      _browse(null);
      return;
    }
    if (g.contains(_c.catalog)) return;
    _browse(g.defaultCatalog);
  }

  void _pickFeed(CatalogRef next) {
    final currentGenre = _c.genre;
    final preserved = currentGenre != null && next.catalog.genres.contains(currentGenre) ? currentGenre : null;
    final genre = preserved ?? (next.catalog.genreRequired ? next.catalog.genres.firstOrNull : null);
    _c.browse(next, genre: genre);
    if (_scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
  }

  void _pickGenre(String? g) {
    final r = _c.catalog;
    if (r == null) return;
    _c.browse(r, genre: g);
    if (_scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
  }

  void _onReach() {
    final c = _made;
    if (!mounted || c == null || c.catalog != null) return;
    if (c.loading) {
      if (!_waiting) c.addListener(_afterLoad);
      _waiting = true;
    } else if (c.error != null) {
      c.retry();
    }
  }

  bool _waiting = false;
  void _afterLoad() {
    final c = _made;
    if (c == null || c.loading) return;
    c.removeListener(_afterLoad);
    _waiting = false;
    if (mounted && c.error != null) c.retry();
  }

  @override
  void initState() {
    super.initState();
    installTmdbHelp();
    TmdbReach.retry.addListener(_onReach);
    Addons.list.addListener(_onAddons);
    _search.addListener(() => _c.setSearch(_search.text, debounce: true));
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 1000) _c.loadMore();
    });
  }

  @override
  void dispose() {
    TmdbReach.retry.removeListener(_onReach);
    Addons.list.removeListener(_onAddons);
    _made?.dispose();
    _search.dispose();
    _scroll.dispose();
    _filterScroll.dispose();
    super.dispose();
  }

  int _fillFor = -1, _fills = 0;
  void _fill() {
    final c = _c, q = c.query;
    if (c.loading || !c.hasMore || c.error != null) return;
    final tmdbAuto = c.catalog == null && q.sides.any((tv) => q.genreAsks(tv: tv).check);
    final catAuto = c.catalog != null && _scroll.hasClients && _scroll.position.extentAfter < 1000;
    if (!tmdbAuto && !catAuto) return;
    if (_fillFor != c.generation) {
      _fillFor = c.generation;
      _fills = 0;
    }
    if (_fills >= (c.catalog != null ? 2 : 4)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || c.loading || !_scroll.hasClients || _scroll.position.extentAfter >= 1000) return;
      _fills++;
      c.loadMore();
    });
  }

  void _apply(DiscoverQuery q, {bool debounce = false}) {
    if (q.type == MediaType.shorts) {
      final shorts = [
        for (final r in MetaAddons.catalogs)
          if (r.catalog.browsable && _isShortsCatalog(r.catalog)) r,
      ];
      if (shorts.isNotEmpty) {
        _browse(shorts.first);
      } else {
        showToast(
          context,
          const Text('No Shorts sources installed. Open Browse plugins > Shorts to install DramaBox or ReelShort.', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          icon: Icons.smart_display_rounded,
        );
      }
      return;
    }
    _c.update(q, debounce: debounce);
    if (_scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
  }

  String get _applyButtonLabel {
    if (_c.catalog != null && _c.total == 0) {
      if (_c.items.isEmpty) return 'Show titles';
      return 'Show ${_c.items.length}${_c.hasMore ? '+' : ''} titles';
    }
    return 'Show ${fmtThousands(_c.total)} titles';
  }

  void _openFilterDrawer() {
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Filters',
      barrierColor: Colors.black.withValues(alpha: .45),
      transitionDuration: const Duration(milliseconds: 340),
      transitionBuilder: (_, a, _, child) => SlideTransition(
        position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
        child: child,
      ),
      pageBuilder: (panel, _, _) => Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: VesperColors.surface,
          child: Container(
            width: 400,
            decoration: BoxDecoration(color: Look.fill),
            child: ListenableBuilder(
              listenable: _c,
              builder: (context, _) {
                final cat = _c.catalog;
                final feeds = _groupFor(cat)?.feeds ?? (cat == null ? const [] : [(ref: cat, label: cat.catalog.name)]);
                final canReset = cat == null ? _c.query.activeFilters > 0 : (_c.genre != null && !cat.catalog.genreRequired);
                return Column(children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(24, Layout.topChrome(context) + 8, 12, 4),
                    child: Row(children: [
                      Icon(Icons.tune_rounded, size: 20, color: VesperColors.accent),
                      const SizedBox(width: 10),
                      const Expanded(child: Text('Filters', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
                      if (canReset)
                        TextButton(
                          onPressed: () => cat == null ? _apply(_c.query.cleared()) : _pickGenre(null),
                          child: const Text('Clear all'),
                        ),
                      IconButton(
                        onPressed: () => Navigator.pop(panel),
                        icon: Icon(Icons.close_rounded, color: VesperColors.textDim),
                      ),
                    ]),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      controller: _filterScroll,
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                      child: cat == null
                          ? _FilterPanel(query: _c.query, onChanged: _apply)
                          : _ExtensionFilterPanel(
                              feeds: feeds,
                              selected: cat,
                              genre: _c.genre,
                              onPickFeed: _pickFeed,
                              onPickGenre: _pickGenre,
                            ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
                    child: Pressable(
                      onTap: () => Navigator.pop(panel),
                      builder: (context, hovered, pressed) => AnimatedScale(
                        scale: pressed ? .97 : 1,
                        duration: const Duration(milliseconds: 120),
                        child: Container(
                          height: 46,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: hovered ? Colors.white : const Color(0xFFF1F1F5),
                            borderRadius: BorderRadius.circular(23),
                          ),
                          child: _c.initialLoading || _c.reloading
                              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                              : Text(_applyButtonLabel,
                                  style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700, fontSize: 14)),
                        ),
                      ),
                    ),
                  ),
                ]);
              },
            ),
          ),
        ),
      ),
    );
  }

  void _openFilterSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: .6),
      builder: (sheet) => DraggableScrollableSheet(
        initialChildSize: .86,
        minChildSize: .5,
        maxChildSize: .95,
        builder: (context, sc) => Container(
          decoration: BoxDecoration(
            color: VesperColors.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: ListenableBuilder(
            listenable: _c,
            builder: (context, _) {
              final cat = _c.catalog;
              final feeds = _groupFor(cat)?.feeds ?? (cat == null ? const [] : [(ref: cat, label: cat.catalog.name)]);
              return Column(children: [
                Expanded(
                  child: ListView(controller: sc, padding: const EdgeInsets.fromLTRB(18, 10, 18, 18), children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(color: VesperColors.strokeHi, borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                    const SizedBox(height: 14),
                    cat == null
                        ? _FilterPanel(query: _c.query, onChanged: _apply)
                        : _ExtensionFilterPanel(
                            feeds: feeds,
                            selected: cat,
                            genre: _c.genre,
                            onPickFeed: _pickFeed,
                            onPickGenre: _pickGenre,
                          ),
                  ]),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
                    child: Pressable(
                      onTap: () => Navigator.pop(sheet),
                      builder: (context, hovered, pressed) => AnimatedScale(
                        scale: pressed ? .97 : 1,
                        duration: const Duration(milliseconds: 120),
                        child: Container(
                          height: 46,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                          child: _c.initialLoading || _c.reloading
                              ? const SizedBox.square(
                                  dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                              : Text(_applyButtonLabel,
                                  style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700, fontSize: 14)),
                        ),
                      ),
                    ),
                  ),
                ),
              ]);
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final desktop = Layout.of(context) == FormFactor.desktop;
    final top = Layout.topChrome(context) + (Layout.isPhone(context) ? 12 : 26);

    if (_empty) {
      final phone = Layout.isPhone(context);
      final isShorts = widget.initial.type == MediaType.shorts;
      return ColoredBox(
        color: Ambient.base(context),
        child: ListView(
          padding: EdgeInsets.fromLTRB(phone ? 16.0 : Layout.inset(context), top, phone ? 16.0 : 40.0, 40),
          children: [
            _Header(title: widget.title, subtitle: 'From your addons', total: 0, logo: null),
            NoMetadata(
              compact: true,
              message: isShorts
                  ? 'No Shorts sources installed yet. Install DramaBox, ReelShort, or ShortTV in Browse plugins.'
                  : 'TMDB is off and none of your metadata addons has a catalog for this page. Turn one on in Settings > Sources > Addons.',
            ),
            if (isShorts) ...[
              const SizedBox(height: 16),
              Center(
                child: PillButton(
                  label: 'Browse Shorts plugins',
                  icon: Icons.extension_rounded,
                  primary: true,
                  onTap: () => Navigator.of(context).push(ShellRoute<void>(child: const PluginIndexPage(shortsOnly: true))),
                ),
              ),
            ],
          ],
        ),
      );
    }

    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        ListenableBuilder(
          listenable: _c,
          builder: (context, _) {
            _fill();
            final cat = _c.catalog;
            final group = _groupFor(cat);
            final feeds = group?.feeds ?? (cat == null ? const <({CatalogRef ref, String label})>[] : [(ref: cat, label: cat.catalog.name)]);
            final choices = (_hasTmdbFeed && widget.catalog == null ? 1 : 0) + _groups.length;
            final hasFilters = cat == null || cat.catalog.genres.isNotEmpty || feeds.length > 1;
            final first = _c.items.firstOrNull;
            return LitBy(art: first?.backdrop('w780') ?? first?.poster(), child: _Results(
              controller: _c,
              scroll: _scroll,
              top: top,
              header: _Header(
                title: widget.title,
                subtitle: cat == null ? widget.subtitle : 'From ${group?.label ?? cat.addon.name}',
                total: _c.total,
                logo: widget.logo,
              ),
              searchController: _search,
              searchHint: cat != null ? 'Search ${group?.label ?? cat.addon.name}' : 'Search ${widget.title}',
              onSearchSubmit: (v) => _c.setSearch(v, debounce: false),
              onClearSearch: () {
                _search.clear();
                _c.setSearch('', debounce: false);
              },
              onApply: _apply,
              onOpenFilters: hasFilters ? (desktop ? _openFilterDrawer : _openFilterSheet) : null,
              sources: choices < 2
                  ? null
                  : _CatalogBar(
                      groups: _groups,
                      tmdb: _hasTmdbFeed && widget.catalog == null,
                      selectedGroup: group,
                      onPickGroup: _pickGroup,
                    ),
              extensionFeeds: cat == null ? null : feeds,
              selectedGenre: _c.genre,
              onPickFeed: _pickFeed,
              onPickGenre: _pickGenre,
            ));
          },
        ),
      ]),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.title, required this.subtitle, required this.total, this.logo});
  final String title;
  final String subtitle;
  final int total;
  final String? logo;

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    final phone = Layout.isPhone(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (canPop) ...[
        Transform.translate(offset: const Offset(-8, 0), child: _BackLink(onTap: () => Navigator.of(context).maybePop())),
        const SizedBox(height: 10),
      ],
      if (logo != null) ...[
        FadeSlideIn(offset: 10, child: StudioLogo(url: logo!, height: phone ? 46 : 56)),
        const SizedBox(height: 14),
      ],
      FadeSlideIn(
        offset: 10,
        child: Text(title,
            style: Look.display(phone ? 34 : 44)),
      ),
      const SizedBox(height: 6),
      FadeSlideIn(
        delay: const Duration(milliseconds: 60),
        offset: 8,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
            child: Text(subtitle,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: VesperColors.textDim, fontSize: 13)),
          ),
          if (total > 0) ...[
            Text('  ·  ', style: TextStyle(color: VesperColors.textFaint, fontSize: 13)),
            TweenAnimationBuilder<double>(
              tween: Tween(end: total.toDouble()),
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeOutCubic,
              builder: (_, v, _) => Text('${fmtThousands(v.round())} titles',
                  style: TextStyle(color: VesperColors.textFaint, fontSize: 13, fontFeatures: [FontFeature.tabularFigures()])),
            ),
          ],
        ]),
      ),
    ]);
  }
}

class _BackLink extends StatelessWidget {
  const _BackLink({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.fromLTRB(6, 5, 12, 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Look.chip),
            color: hovered ? Look.fillHover : Colors.transparent,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.chevron_left_rounded, size: 20, color: hovered ? VesperColors.text : VesperColors.textDim),
            Text('Back',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: hovered ? VesperColors.text : VesperColors.textDim)),
          ]),
        ),
      );
}


class _Results extends StatelessWidget {
  const _Results({
    required this.controller,
    required this.scroll,
    required this.top,
    required this.header,
    required this.searchController,
    required this.searchHint,
    required this.onSearchSubmit,
    required this.onClearSearch,
    required this.onApply,
    required this.onOpenFilters,
    this.sources,
    this.extensionFeeds,
    this.selectedGenre,
    this.onPickFeed,
    this.onPickGenre,
  });

  final DiscoverController controller;
  final ScrollController scroll;
  final double top;
  final Widget? header;
  final TextEditingController searchController;
  final String searchHint;
  final ValueChanged<String> onSearchSubmit;
  final VoidCallback onClearSearch;
  final void Function(DiscoverQuery q, {bool debounce}) onApply;
  final VoidCallback? onOpenFilters;

  final Widget? sources;

  final List<({CatalogRef ref, String label})>? extensionFeeds;
  final String? selectedGenre;
  final ValueChanged<CatalogRef>? onPickFeed;
  final ValueChanged<String?>? onPickGenre;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final q = c.query;
    final cat = c.catalog;
    final phone = Layout.isPhone(context);
    final ff = Layout.of(context);
    final side = phone ? 16.0 : Layout.inset(context);
    final right = phone ? 16.0 : 40.0;

    final maxExtent = switch (ff) {
      FormFactor.phone => 128.0,
      FormFactor.tablet => 160.0,
      FormFactor.desktop => (MediaQuery.sizeOf(context).width * .11).clamp(160.0, 210.0),
    };

    return PageScrollbar(
      controller: scroll,
      child: CustomScrollView(controller: scroll, slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(side, top, right, 0),
          sliver: SliverToBoxAdapter(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (header != null) ...[header!, const SizedBox(height: 20)],
              if (sources != null) ...[sources!, const SizedBox(height: 12)],
              Row(children: [
                Expanded(
                  child: cat == null
                      ? _SortBar(sort: q.sort, onChanged: (s) => onApply(q.copyWith(sort: s)))
                      : _FeedBar(feeds: extensionFeeds ?? const [], selected: cat, onPick: onPickFeed!),
                ),
                if (!phone) ...[
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 240,
                    child: VesperSearchField(
                      controller: searchController,
                      hint: searchHint,
                      height: 40,
                      busy: c.reloading && c.search.isNotEmpty,
                      onSubmit: onSearchSubmit,
                    ),
                  ),
                ],
                if (onOpenFilters != null) ...[
                  const SizedBox(width: 10),
                  _FiltersButton(
                    count: cat == null ? q.activeFilters : (selectedGenre != null ? 1 : 0),
                    onTap: onOpenFilters!,
                  ),
                ],
              ]),
              if (phone) ...[
                const SizedBox(height: 10),
                VesperSearchField(
                  controller: searchController,
                  hint: searchHint,
                  height: 44,
                  busy: c.reloading && c.search.isNotEmpty,
                  onSubmit: onSearchSubmit,
                ),
              ],
              if (cat == null)
                _ActiveFilters(query: q, onChanged: onApply)
              else if (selectedGenre != null)
                _ExtensionActiveFilters(
                  genre: selectedGenre!,
                  required: cat.catalog.genreRequired,
                  onClear: () => onPickGenre?.call(null),
                  onOpenFilters: onOpenFilters,
                ),
              const SizedBox(height: 16),
              AnimatedOpacity(
                opacity: c.reloading ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: ClipRRect(
                  borderRadius: BorderRadius.all(Radius.circular(2)),
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    color: VesperColors.accent,
                    backgroundColor: Color(0x14FFFFFF),
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ]),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(side, 0, right, 0),
          sliver: ValueListenableBuilder<bool>(
            valueListenable: PosterNames.changes,
            builder: (context, _, _) => _grid(context, maxExtent),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(side, 24, right, phone ? 110 + MediaQuery.paddingOf(context).bottom : 48),
            child: _footer(context),
          ),
        ),
      ]),
    );
  }

  Widget _grid(BuildContext context, double maxExtent) {
    final c = controller;
    final shape = c.catalog == null ? 'poster' : MetaAddons.shapeOf(c.catalog!);
    final named = PosterNames.on;
    final nameH = named ? CardName.heightOf(context) : 0.0;
    final delegate = PosterGridDelegate(
      maxCrossAxisExtent: maxExtent * switch (shape) { 'landscape' => 1.8, 'square' => 1.15, _ => 1.0 },
      aspectRatio: switch (shape) { 'landscape' => 16 / 9, 'square' => 1.0, _ => 2 / 3 },
      extra: nameH,
      mainAxisSpacing: 14,
      crossAxisSpacing: 12,
    );

    if (c.initialLoading || (c.items.isEmpty && c.loading)) {
      return SliverGrid(
        gridDelegate: delegate,
        delegate: SliverChildBuilderDelegate(
          (_, i) => FadeSlideIn(
            delay: Duration(milliseconds: 20 * (i % 12)),
            offset: 6,
            child: PosterSkeleton(extra: nameH),
          ),
          childCount: 18,
        ),
      );
    }

    final cat = c.catalog;
    if (c.items.isEmpty && c.error == null && c.search.isNotEmpty) {
      return SliverToBoxAdapter(
        child: _Message(
          icon: Icons.search_off_rounded,
          title: 'Nothing matches "${c.search}"',
          body: cat != null ? '${cat.addon.name} found no matching titles.' : 'Try another search term or adjust filters.',
          action: 'Clear search',
          onAction: onClearSearch,
        ),
      );
    }

    if (c.items.isEmpty && cat != null) {
      return SliverToBoxAdapter(
        child: _Message(
          icon: c.error != null ? Icons.wifi_off_rounded : Icons.travel_explore_rounded,
          title: c.error != null ? "Couldn't reach ${cat.addon.name}" : 'Nothing here',
          body: c.error != null ? 'Check your connection and try again.' : '${cat.addon.name} lists nothing here${c.genre == null ? '' : ' for ${c.genre}'}.',
          action: 'Retry',
          onAction: c.retry,
        ),
      );
    }

    if (c.items.isEmpty) {
      return SliverToBoxAdapter(
        child: c.error != null
            ? ValueListenableBuilder<bool>(
                valueListenable: TmdbReach.offline,
                builder: (context, offline, _) => _Message(
                  icon: Icons.wifi_off_rounded,
                  title: offline ? "You're offline" : "Couldn't reach TMDB",
                  body: offline ? 'Connect to the internet and try again.' : 'Check your connection and try again.',
                  action: 'Retry',
                  onAction: c.retry,
                ),
              )
            : _Message(
                icon: Icons.travel_explore_rounded,
                title: 'Nothing matches these filters',
                body: 'Try widening the years, lowering the rating, or removing a genre.',
                action: 'Clear filters',
                onAction: () => onApply(c.query.cleared()),
              ),
      );
    }

    return SliverAnimatedOpacity(
      opacity: c.reloading ? .35 : 1,
      duration: const Duration(milliseconds: 220),
      sliver: SliverGrid(
        gridDelegate: delegate,
        delegate: SliverChildBuilderDelegate(
          (_, i) {
            final m = c.items[i];
            return FadeSlideIn(
              key: ValueKey('${c.generation}/${m.key}'),
              delay: Duration(milliseconds: 22 * (i % 20)),
              offset: 12,
              child: _DiscoverCard(media: m, showKind: cat == null && c.query.type == MediaType.all, named: named),
            );
          },
          childCount: c.items.length,
        ),
      ),
    );
  }

  Widget _footer(BuildContext context) {
    final c = controller;
    if (c.items.isEmpty) return const SizedBox.shrink();
    if (c.error != null) {
      return Center(child: TextButton(onPressed: c.retry, child: const Text("Couldn't load more · Retry")));
    }
    if (c.loading && !c.reloading) {
      return Center(
        child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.accent)),
      );
    }
    if (!c.hasMore) {
      return Center(
        child: Text("That's everything", style: TextStyle(color: VesperColors.textFaint, fontSize: 12)),
      );
    }
    return const SizedBox(height: 22);
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.title, required this.body, required this.action, required this.onAction});
  final IconData icon;
  final String title;
  final String body;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => FadeSlideIn(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 70),
          child: Column(children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(shape: BoxShape.circle, color: VesperColors.ink.withValues(alpha: .05)),
              child: Icon(icon, size: 28, color: VesperColors.textDim),
            ),
            const SizedBox(height: 16),
            Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(body, textAlign: TextAlign.center, style: TextStyle(color: VesperColors.textDim, fontSize: 13)),
            const SizedBox(height: 18),
            _Chip(label: action, selected: true, onTap: onAction),
          ]),
        ),
      );
}

class _DiscoverCard extends StatelessWidget {
  const _DiscoverCard({required this.media, required this.showKind, this.named = false});
  final Media media;
  final bool showKind;

  final bool named;

  @override
  Widget build(BuildContext context) {
    final tag = 'discover/${media.key}';
    return OutlineCard(
      label: media.title,
      art: media.backdrop('w780') ?? media.poster(),
      onTap: () => openDetails(context, media, heroTag: tag),
      below: named ? CardName(title: media.title, detail: media.year ?? media.kind) : null,
      builder: (hovered) => Stack(fit: StackFit.expand, children: [
        LayoutBuilder(
          builder: (context, c) => Hero(
            tag: tag,
            child: media.poster() == null
                ? Container(
                    color: VesperColors.surfaceHi,
                    padding: const EdgeInsets.all(12),
                    alignment: Alignment.center,
                    child: Text(media.title,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: VesperColors.textDim)),
                  )
                : CachedNetworkImage(
                    imageUrl: media.poster()!,
                    httpHeaders: NetImage.effectiveHeaders(media.poster()!),
                    fit: BoxFit.cover,
                    memCacheWidth: NetImage.note(media.poster()!, decodeWidth(context, coverWidth(c))),
                    fadeInDuration: const Duration(milliseconds: 300),
                    placeholder: (_, _) => ColoredBox(color: VesperColors.surface),
                    errorWidget: (_, _, _) => ColoredBox(color: VesperColors.surface),
                  ),
          ),
        ),
        AnimatedOpacity(
          opacity: hovered ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.center,
                colors: [Color(0xF0000000), Color(0x00000000)],
              ),
            ),
          ),
        ),
        Positioned(
          left: 10,
          right: 10,
          bottom: 9,
          child: AnimatedOpacity(
            opacity: hovered ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: AnimatedSlide(
              offset: Offset(0, hovered ? 0 : .3),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                if (!named) ...[
                  Text(media.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, height: 1.2, color: Colors.white)),
                  const SizedBox(height: 3),
                ],
                Row(children: [
                  if (!named) Text(media.year ?? '—', style: TextStyle(fontSize: 10.5, color: VesperColors.textDim)),
                  const Spacer(),
                  const Icon(Icons.star_rounded, size: 12, color: VesperColors.star),
                  const SizedBox(width: 2),
                  Text(media.rating.toStringAsFixed(1), style: const TextStyle(fontSize: 10.5, color: VesperColors.star)),
                ]),
              ]),
            ),
          ),
        ),
        if (showKind && media.isTv)
          Positioned(
            top: 7,
            left: 7,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: .6), borderRadius: BorderRadius.circular(4)),
              child: const Text('Series', style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, letterSpacing: .4, color: Colors.white)),
            ),
          ),
      ]),
    );
  }
}


class _CatalogBar extends StatelessWidget {
  const _CatalogBar({required this.groups, required this.tmdb, required this.selectedGroup, required this.onPickGroup});
  final List<DiscoverCatalogGroup> groups;
  final bool tmdb;
  final DiscoverCatalogGroup? selectedGroup;
  final ValueChanged<DiscoverCatalogGroup?> onPickGroup;

  @override
  Widget build(BuildContext context) => _PillRow(
        options: [
          if (tmdb) (key: 'tmdb', label: 'TMDB', note: null),
          for (final g in groups) (key: g.key, label: g.label, note: g.note),
        ],
        selected: selectedGroup?.key ?? 'tmdb',
        onPick: (k) => onPickGroup(k == 'tmdb' ? null : groups.firstWhere((g) => g.key == k)),
      );
}

class _FeedBar extends StatelessWidget {
  const _FeedBar({required this.feeds, required this.selected, required this.onPick});
  final List<({CatalogRef ref, String label})> feeds;
  final CatalogRef selected;
  final ValueChanged<CatalogRef> onPick;

  @override
  Widget build(BuildContext context) {
    if (feeds.isEmpty) return const SizedBox.shrink();
    return _PillRow(
      options: [
        for (final f in feeds) (key: f.ref.key, label: f.label, note: null),
      ],
      selected: selected.key,
      onPick: (k) => onPick(feeds.firstWhere((f) => f.ref.key == k).ref),
    );
  }
}

class _PillRow extends StatelessWidget {
  const _PillRow({required this.options, required this.selected, required this.onPick});
  final List<({String key, String label, String? note})> options;
  final String selected;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .05),
          borderRadius: BorderRadius.circular(16),
        ),
        child: DpadRail(
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final o in options)
              Pressable(
                onTap: () => onPick(o.key),
                railEntry: o.key == selected,
                builder: (context, hovered, pressed) {
                  final on = o.key == selected;
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(13),
                      color: on ? Look.fillStrong : Colors.white.withValues(alpha: hovered ? .05 : 0),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        width: on ? 6 : 0,
                        height: 6,
                        margin: EdgeInsets.only(right: on ? 7 : 0),
                        decoration: BoxDecoration(color: VesperColors.accent, shape: BoxShape.circle),
                      ),
                      Text(
                        o.label,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: on ? FontWeight.w700 : FontWeight.w600,
                          color: on || hovered ? VesperColors.text : VesperColors.textDim,
                        ),
                      ),
                      if (o.note != null) ...[
                        const SizedBox(width: 6),
                        Text(o.note!, maxLines: 1, softWrap: false, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: VesperColors.textFaint)),
                      ],
                    ]),
                  );
                },
              ),
          ]),
        ),
      ),
    ),
  );
}


class _SortBar extends StatelessWidget {
  const _SortBar({required this.sort, required this.onChanged});
  final SortBy sort;
  final ValueChanged<SortBy> onChanged;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: VesperColors.ink.withValues(alpha: .05),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (final s in SortBy.values)
                Pressable(
                  onTap: () => onChanged(s),
                  builder: (context, hovered, pressed) {
                    final on = s == sort;
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(13),
                        color: on ? Look.fillStrong : VesperColors.ink.withValues(alpha: hovered ? .05 : 0),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          width: on ? 6 : 0,
                          height: 6,
                          margin: EdgeInsets.only(right: on ? 7 : 0),
                          decoration: BoxDecoration(color: VesperColors.accent, shape: BoxShape.circle),
                        ),
                        AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 220),
                          style: DefaultTextStyle.of(context).style.merge(TextStyle(
                            fontSize: 13,
                            fontWeight: on ? FontWeight.w700 : FontWeight.w600,
                            color: on || hovered ? VesperColors.text : VesperColors.textDim,
                          )),
                          child: Text(s.label),
                        ),
                      ]),
                    );
                  },
                ),
            ]),
          ),
        ),
      );
}

class _FiltersButton extends StatelessWidget {
  const _FiltersButton({required this.count, required this.onTap});
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        builder: (context, hovered, pressed) => AnimatedScale(
          scale: pressed ? .94 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(26),
              color: VesperColors.ink.withValues(alpha: hovered ? .14 : .07),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.tune_rounded, size: 16),
              const SizedBox(width: 6),
              const Text('Filters', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                child: count == 0
                    ? const SizedBox.shrink()
                    : Container(
                        margin: const EdgeInsets.only(left: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(color: VesperColors.accent, borderRadius: BorderRadius.circular(14)),
                        child: Text('$count',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: VesperColors.onAccent)),
                      ),
              ),
            ]),
          ),
        ),
      );
}

class _ActiveFilters extends StatelessWidget {
  const _ActiveFilters({required this.query, required this.onChanged});
  final DiscoverQuery query;
  final void Function(DiscoverQuery q, {bool debounce}) onChanged;

  @override
  Widget build(BuildContext context) {
    final q = query;
    (String, DiscoverQuery, GenreMode) genre(String g, String label, GenreMode m) => (label, q.withGenre(g, GenreMode.off), m);
    final pills = <(String, DiscoverQuery, GenreMode)>[
      for (final g in q.genres) genre(g, g, GenreMode.or),
      for (final g in q.genresAnd) genre(g, 'Must have $g', GenreMode.and),
      for (final g in q.genresNot) genre(g, 'Not $g', GenreMode.not),
      if (q.hasYears) (_yearLabel(q.yearFrom, q.yearTo), q.copyWith(yearFrom: null, yearTo: null), GenreMode.off),
      if (q.upcoming) ('Incl. upcoming', q.copyWith(upcoming: false), GenreMode.off),
      if (q.hasRating) (_ratingLabel(q.minRating, q.maxRating), q.copyWith(minRating: 0, maxRating: 10), GenreMode.off),
      if (q.minVotes != null) ('${_short(q.minVotes!)}+ ratings', q.copyWith(minVotes: null), GenreMode.off),
      if (q.language != null) (languageName(q.language), q.copyWith(language: null), GenreMode.off),
      for (final p in q.providers) (_providerNames[p] ?? 'Provider', q.copyWith(providers: {...q.providers}..remove(p)), GenreMode.off),
    ];

    return AnimatedSize(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topLeft,
      child: pills.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                for (final (label, next, mode) in pills)
                  FadeSlideIn(
                    key: ValueKey(label),
                    offset: 0,
                    dx: -8,
                    child: _RemovablePill(label: label, genre: mode, onRemove: () => onChanged(next)),
                  ),
                Pressable(
                  onTap: () => onChanged(q.cleared()),
                  builder: (context, hovered, _) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    child: Text('Clear all',
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600, color: hovered ? VesperColors.accent : VesperColors.textDim)),
                  ),
                ),
              ]),
            ),
    );
  }
}

final _providerNames = <int, String>{};

class _RemovablePill extends StatelessWidget {
  const _RemovablePill({required this.label, required this.onRemove, this.genre = GenreMode.off});
  final String label;
  final VoidCallback onRemove;

  final GenreMode genre;

  @override
  Widget build(BuildContext context) {
    final tint = genre == GenreMode.off ? VesperColors.accent : GenreChip.tone(genre);
    final mark = GenreChip.mark(genre);
    return Pressable(
      onTap: onRemove,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: EdgeInsets.fromLTRB(mark == null ? 10 : 7, 5, 6, 5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: tint.withValues(alpha: hovered ? .24 : .14),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (mark != null) ...[Icon(mark, size: 13, color: tint), const SizedBox(width: 3)],
          Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          const SizedBox(width: 4),
          Icon(Icons.close_rounded, size: 14, color: hovered ? VesperColors.text : VesperColors.textDim),
        ]),
      ),
    );
  }
}


class _ExtensionActiveFilters extends StatelessWidget {
  const _ExtensionActiveFilters({
    required this.genre,
    required this.required,
    required this.onClear,
    this.onOpenFilters,
  });
  final String genre;
  final bool required;
  final VoidCallback onClear;
  final VoidCallback? onOpenFilters;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          FadeSlideIn(
            key: ValueKey('ext_genre:$genre'),
            offset: 0,
            dx: -8,
            child: required
                ? Pressable(
                    onTap: onOpenFilters ?? () {},
                    builder: (context, hovered, _) => AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        color: VesperColors.accent.withValues(alpha: hovered ? .24 : .14),
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(genre, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                        if (onOpenFilters != null) ...[
                          const SizedBox(width: 4),
                          Icon(Icons.tune_rounded, size: 13, color: hovered ? VesperColors.text : VesperColors.textDim),
                        ],
                      ]),
                    ),
                  )
                : _RemovablePill(label: genre, onRemove: onClear),
          ),
        ]),
      );
}

class _ExtensionFilterPanel extends StatelessWidget {
  const _ExtensionFilterPanel({
    required this.feeds,
    required this.selected,
    required this.genre,
    required this.onPickFeed,
    required this.onPickGenre,
  });

  final List<({CatalogRef ref, String label})> feeds;
  final CatalogRef selected;
  final String? genre;
  final ValueChanged<CatalogRef> onPickFeed;
  final ValueChanged<String?> onPickGenre;

  @override
  Widget build(BuildContext context) {
    final genres = selected.catalog.genres;
    final required = selected.catalog.genreRequired;
    final canReset = !required && genre != null;

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(Icons.tune_rounded, size: 16, color: VesperColors.text),
        const SizedBox(width: 8),
        const Text('Filters', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        const Spacer(),
        AnimatedOpacity(
          opacity: canReset ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: IgnorePointer(
            ignoring: !canReset,
            child: Pressable(
              focusable: canReset,
              onTap: () => onPickGenre(null),
              builder: (context, hovered, _) => Text(
                'Reset',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: hovered ? VesperColors.text : VesperColors.accent,
                ),
              ),
            ),
          ),
        ),
      ]),
      if (feeds.length > 1) ...[
        const _Label('Feed'),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final f in feeds)
            _Chip(
              label: f.label,
              selected: f.ref == selected,
              onTap: () => onPickFeed(f.ref),
            ),
        ]),
      ],
      if (genres.isNotEmpty) ...[
        const _Label('Genres'),
        Wrap(spacing: 6, runSpacing: 6, children: [
          if (!required)
            _Chip(
              label: 'All',
              selected: genre == null,
              onTap: () => onPickGenre(null),
            ),
          for (final g in genres)
            _Chip(
              label: g,
              selected: genre == g,
              onTap: () => onPickGenre(!required && genre == g ? null : g),
            ),
        ]),
      ],
    ]);
  }
}

class _FilterPanel extends StatelessWidget {
  const _FilterPanel({required this.query, required this.onChanged});
  final DiscoverQuery query;
  final void Function(DiscoverQuery q, {bool debounce}) onChanged;

  static final _thisYear = DateTime.now().year;

  static final _decades = <(String, int?, int?)>[
    ('This year', _thisYear, _thisYear),
    ('2020s', 2020, 2029),
    ('2010s', 2010, 2019),
    ('2000s', 2000, 2009),
    ('1990s', 1990, 1999),
    ('Older', null, 1989),
  ];

  @override
  Widget build(BuildContext context) {
    final q = query;

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(Icons.tune_rounded, size: 16, color: VesperColors.text),
        const SizedBox(width: 8),
        const Text('Filters', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        const Spacer(),
        AnimatedOpacity(
          opacity: q.activeFilters > 0 ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: IgnorePointer(
            ignoring: q.activeFilters == 0,
            child: Pressable(
              focusable: q.activeFilters > 0,
              onTap: () => onChanged(q.cleared()),
              builder: (context, hovered, _) => Text('Reset',
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600, color: hovered ? VesperColors.text : VesperColors.accent)),
            ),
          ),
        ),
      ]),
      const _Label('Type'),
      _Segmented(
        options: const ['All', 'Movies', 'TV Shows', 'Shorts'],
        index: q.type.index.clamp(0, 3),
        onChanged: (i) => onChanged(q.copyWith(type: MediaType.values[i]).availableGenresOnly()),
      ),
      const _Label('Genres'),
      const GenreLegend(),
      const SizedBox(height: 10),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final g in discoverGenres)
          if (q.genreAvailable(g)) GenreChip(label: g.name, mode: q.genreMode(g.name), onTap: () => onChanged(q.cycleGenre(g.name))),
      ]),
      const _Label('Release year'),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final (label, from, to) in _decades)
          _Chip(
            label: label,
            selected: q.yearFrom == from && q.yearTo == to,
            onTap: () => q.yearFrom == from && q.yearTo == to
                ? onChanged(q.copyWith(yearFrom: null, yearTo: null))
                : onChanged(q.copyWith(yearFrom: from, yearTo: to)),
          ),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(
          child: _MenuButton<int?>(
            label: q.yearFrom?.toString() ?? 'From',
            active: q.yearFrom != null,
            options: [(null, 'Any'), for (var y = _thisYear + 2; y >= 1920; y--) (y, '$y')],
            onSelected: (y) => onChanged(q.copyWith(
              yearFrom: y,
              yearTo: y != null && q.yearTo != null && q.yearTo! < y ? y : q.yearTo,
            )),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 8),
          child: Text('to', style: TextStyle(fontSize: 12, color: VesperColors.textFaint)),
        ),
        Expanded(
          child: _MenuButton<int?>(
            label: q.yearTo?.toString() ?? 'To',
            active: q.yearTo != null,
            options: [(null, 'Any'), for (var y = _thisYear + 2; y >= 1920; y--) (y, '$y')],
            onSelected: (y) => onChanged(q.copyWith(
              yearTo: y,
              yearFrom: y != null && q.yearFrom != null && q.yearFrom! > y ? y : q.yearFrom,
            )),
          ),
        ),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: Text('Include upcoming releases', style: TextStyle(fontSize: 12.5, color: VesperColors.textDim)),
        ),
        _Toggle(value: q.upcoming, onChanged: (v) => onChanged(q.copyWith(upcoming: v))),
      ]),
      const _Label('Rating'),
      Wrap(spacing: 6, runSpacing: 6, children: [
        _Chip(
          label: 'Any score',
          icon: Icons.star_rounded,
          selected: !q.hasRating,
          onTap: () => onChanged(q.copyWith(minRating: 0, maxRating: 10)),
        ),
        for (final r in const [6, 7, 8, 9])
          _Chip(
            label: '$r+',
            icon: Icons.star_rounded,
            selected: q.minRating == r && q.maxRating == 10,
            onTap: () => onChanged(q.copyWith(minRating: r.toDouble(), maxRating: 10)),
          ),
      ]),
      const SizedBox(height: 6),
      SliderTheme(
        data: SliderThemeData(
          trackHeight: 3,
          activeTrackColor: VesperColors.accent,
          inactiveTrackColor: VesperColors.ink.withValues(alpha: .1),
          thumbColor: Colors.white,
          overlayColor: VesperColors.accent.withValues(alpha: .15),
          rangeThumbShape: const RoundRangeSliderThumbShape(enabledThumbRadius: 7, elevation: 2),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
          rangeTrackShape: const RoundedRectRangeSliderTrackShape(),
          showValueIndicator: ShowValueIndicator.never,
          padding: EdgeInsets.zero,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: RangeSlider(
            values: RangeValues(q.minRating, q.maxRating),
            min: 0,
            max: 10,
            divisions: 20,
            onChanged: (v) => onChanged(q.copyWith(minRating: v.start, maxRating: v.end), debounce: true),
          ),
        ),
      ),
      Text(q.hasRating ? _ratingLabel(q.minRating, q.maxRating) : 'Any score',
          style: TextStyle(fontSize: 11.5, color: VesperColors.textFaint)),
      const _Label('Number of ratings'),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final (label, v) in const [('Auto', null), ('100+', 100), ('1K+', 1000), ('10K+', 10000)])
          _Chip(label: label, selected: q.minVotes == v, onTap: () => onChanged(q.copyWith(minVotes: v))),
      ]),
      const _Label('Original language'),
      _MenuButton<String?>(
        label: languageName(q.language),
        active: q.language != null,
        options: discoverLanguages,
        onSelected: (code) => onChanged(q.copyWith(language: code)),
      ),
      const _Label('Streaming on'),
      _ProviderPicker(
        selected: q.providers,
        onToggle: (id) {
          final set = {...q.providers};
          if (!set.remove(id)) set.add(id);
          onChanged(q.copyWith(providers: set));
        },
      ),
    ]);
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 10),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: VesperColors.textDim)),
      );
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.selected, required this.onTap, this.icon});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        builder: (context, hovered, pressed) => AnimatedScale(
          scale: pressed ? .93 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: selected ? Colors.white : VesperColors.ink.withValues(alpha: hovered ? .12 : .05),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[
                Icon(icon, size: 13, color: selected ? VesperColors.accentHot : VesperColors.star),
                const SizedBox(width: 4),
              ],
              Text(label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.black : (hovered ? VesperColors.text : VesperColors.textDim),
                  )),
            ]),
          ),
        ),
      );
}

class _Segmented extends StatelessWidget {
  const _Segmented({required this.options, required this.index, required this.onChanged});
  final List<String> options;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        height: 36,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: VesperColors.ink.withValues(alpha: .05),
          borderRadius: BorderRadius.circular(14),
        ),
        child: LayoutBuilder(builder: (context, c) {
          final w = c.maxWidth / options.length;
          return Stack(children: [
            AnimatedPositioned(
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeOutBack,
              left: index * w,
              top: 0,
              bottom: 0,
              width: w,
              child: Container(
                decoration: BoxDecoration(
                  color: VesperColors.ink.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(11),
                ),
              ),
            ),
            Row(children: [
              for (var i = 0; i < options.length; i++)
                SizedBox(
                  width: w,
                  child: Pressable(
                    onTap: () => onChanged(i),
                    builder: (context, hovered, _) => Center(
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 200),
                        style: DefaultTextStyle.of(context).style.merge(TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: i == index ? VesperColors.text : (hovered ? VesperColors.text : VesperColors.textFaint),
                        )),
                        child: Text(options[i]),
                      ),
                    ),
                  ),
                ),
            ]),
          ]);
        }),
      );
}

class _Toggle extends StatelessWidget {
  const _Toggle({required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: () => onChanged(!value),
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: 36,
          height: 21,
          padding: const EdgeInsets.all(2.5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            color: value ? VesperColors.accent : VesperColors.ink.withValues(alpha: hovered ? .2 : .13),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutBack,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 16,
              height: 16,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white,
              ),
            ),
          ),
        ),
      );
}

class _MenuButton<T> extends StatelessWidget {
  const _MenuButton({required this.label, required this.active, required this.options, required this.onSelected});
  final String label;
  final bool active;
  final List<(T, String)> options;
  final ValueChanged<T> onSelected;

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final topLeft = box.localToGlobal(Offset(0, box.size.height + 4), ancestor: overlay);
    final picked = await showMenu<int>(
      context: context,
      position: RelativeRect.fromRect(topLeft & Size(box.size.width, 0), Offset.zero & overlay.size),
      constraints: BoxConstraints(minWidth: box.size.width, maxWidth: box.size.width + 60, maxHeight: 320),
      color: VesperColors.surfaceHi,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      items: [
        for (var i = 0; i < options.length; i++)
          PopupMenuItem<int>(
            value: i,
            height: 34,
            child: Text(options[i].$2,
                style: TextStyle(
                  fontSize: 13,
                  color: options[i].$2 == label ? VesperColors.accent : VesperColors.text,
                  fontWeight: options[i].$2 == label ? FontWeight.w700 : FontWeight.w500,
                )),
          ),
      ],
    );
    if (picked != null) onSelected(options[picked].$1);
  }

  @override
  Widget build(BuildContext context) => Builder(
        builder: (context) => Pressable(
          onTap: () => _open(context),
          builder: (context, hovered, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: VesperColors.ink.withValues(alpha: hovered ? .1 : .05),
            ),
            child: Row(children: [
              Expanded(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: active ? VesperColors.text : VesperColors.textDim)),
              ),
              Icon(Icons.expand_more_rounded, size: 16, color: hovered ? VesperColors.text : VesperColors.textFaint),
            ]),
          ),
        ),
      );
}

class _ProviderPicker extends StatefulWidget {
  const _ProviderPicker({required this.selected, required this.onToggle});
  final Set<int> selected;
  final ValueChanged<int> onToggle;

  @override
  State<_ProviderPicker> createState() => _ProviderPickerState();
}

class _ProviderPickerState extends State<_ProviderPicker> {
  late final _providers = HomeFeed.instance.providers();

  @override
  Widget build(BuildContext context) => FutureBuilder<List<WatchProvider>>(
        future: _providers,
        builder: (context, snap) {
          final list = snap.data;
          if (list == null) {
            return Shimmer(
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (var i = 0; i < 10; i++) const SkeletonBox(width: 40, height: 40, radius: 10),
              ]),
            );
          }
          for (final p in list) {
            _providerNames[p.id] = p.name;
          }
          return Wrap(spacing: 8, runSpacing: 8, children: [
            for (final p in list)
              Pressable(
                tooltip: p.name,
                onTap: () => widget.onToggle(p.id),
                builder: (context, hovered, pressed) {
                  final on = widget.selected.contains(p.id);
                  return AnimatedScale(
                    scale: pressed ? .9 : (hovered ? 1.06 : 1),
                    duration: const Duration(milliseconds: 160),
                    child: Stack(clipBehavior: Clip.none, children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          color: Look.fill,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: AnimatedOpacity(
                          opacity: on || hovered || widget.selected.isEmpty ? 1 : .45,
                          duration: const Duration(milliseconds: 180),
                          child: p.logo == null
                              ? Center(child: Text(p.name.characters.first, style: const TextStyle(fontWeight: FontWeight.w800)))
                              : CachedNetworkImage(imageUrl: p.logo!, fit: BoxFit.cover, memCacheWidth: decodeWidth(context, 40)),
                        ),
                      ),
                      Positioned(
                        right: -4,
                        top: -4,
                        child: AnimatedScale(
                          scale: on ? 1 : 0,
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutBack,
                          child: Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: VesperColors.accent,
                              border: Border.all(color: VesperColors.bg, width: 2),
                            ),
                            child: const Icon(Icons.check_rounded, size: 9, color: Colors.black),
                          ),
                        ),
                      ),
                    ]),
                  );
                },
              ),
          ]);
        },
      );
}


String _short(int n) => n >= 1000 ? '${n ~/ 1000}K' : '$n';

String _ratingLabel(double min, double max) =>
    max >= 10 ? '★ ${min.toStringAsFixed(min % 1 == 0 ? 0 : 1)}+' : '★ ${min.toStringAsFixed(1)} – ${max.toStringAsFixed(1)}';

String _yearLabel(int? from, int? to) {
  if (from != null && to != null) return from == to ? '$from' : '$from – $to';
  if (from != null) return 'From $from';
  return 'Before ${to! + 1}';
}
