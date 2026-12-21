import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/anime/anilist.dart';
import '../../data/app_settings.dart';
import '../../dpad/dpad_root.dart' show backBindings;
import '../../dpad/dpad_traversal.dart';
import '../../widgets/common.dart';
import '../../widgets/voice_search.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart' show NetImage, GenreChip, GenreLegend;
import '../details/details_page.dart' show openAnime, animeColor, airsIn;
import '../../core/look.dart';
import '../../widgets/ambient.dart';

class AnimePage extends StatefulWidget {
  const AnimePage({super.key, this.title = 'Anime', this.initial = const AnimeQuery()});
  final String title;
  final AnimeQuery initial;

  @override
  State<AnimePage> createState() => _AnimePageState();
}

class _AnimePageState extends State<AnimePage> {
  late var _q = widget.initial;
  final _items = <Anime>[];
  final _ids = <int>{};
  var _page = 0;
  var _hasMore = true;
  var _total = 0;
  var _loading = false;
  var _reloading = false;
  Object? _error;
  var _generation = 0;
  Timer? _debounce;
  var _searching = false;
  final _changed = ValueNotifier<int>(0);
  final _scroll = ScrollController();
  final _filterScroll = ScrollController();
  final _search = TextEditingController();
  final _searchFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.hasClients && _scroll.position.extentAfter < 1000) {
        _fills = 0;
        _more();
      }
    });
    AniList.streamingSites().then((sites) {
      for (final s in sites) {
        AnimeQuery.streamingIds[s.name] = s.ids;
      }
    }, onError: (Object _) {});
    AniList.tags().then((tags) => _adultTags.addAll([for (final t in tags) if (t.adult) t.name]), onError: (Object _) {});
    AppSettings.animeAdult.addListener(_adultChanged);
    _load();
  }

  static final _adultTags = <String>{};

  AnimeQuery get _sent => AppSettings.animeAdult.value ? _q : _q.withoutAdult(_adultTags);

  void _adultChanged() {
    if (!AppSettings.animeAdult.value) _apply(_q.withoutAdult(_adultTags));
  }

  @override
  void dispose() {
    AppSettings.animeAdult.removeListener(_adultChanged);
    _debounce?.cancel();
    _changed.dispose();
    _scroll.dispose();
    _filterScroll.dispose();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _notify() {
    if (mounted) setState(() {});
    _changed.value++;
  }

  var _fills = 0;
  void _fill() {
    if (_loading || !_hasMore || _error != null || _fills >= 4) return;
    if (!_sent.genrePlan.check && _items.isNotEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _loading || !_scroll.hasClients || _scroll.position.extentAfter >= 1000) return;
      _fills++;
      _more();
    });
  }

  Future<void> _load() async {
    final gen = ++_generation;
    _fills = 0;
    _loading = true;
    _reloading = _items.isNotEmpty;
    _error = null;
    _notify();
    try {
      final r = await AniList.browse(_sent);
      if (!mounted || gen != _generation) return;
      _items
        ..clear()
        ..addAll(r.items);
      _ids
        ..clear()
        ..addAll(r.items.map((a) => a.id));
      _page = 1;
      _hasMore = r.hasMore;
      _total = r.total;
    } catch (e) {
      if (!mounted || gen != _generation) return;
      _error = e;
    }
    _loading = _reloading = false;
    _notify();
    _fill();
  }

  Future<void> _more() async {
    if (_loading || !_hasMore || _error != null || _items.isEmpty) return;
    final gen = _generation;
    _loading = true;
    _notify();
    try {
      final r = await AniList.browse(_sent, page: _page + 1);
      if (!mounted || gen != _generation) return;
      var added = 0;
      for (final a in r.items) {
        if (_ids.add(a.id)) {
          _items.add(a);
          added++;
        }
      }
      _page++;
      _hasMore = r.hasMore && (added > 0 || (_sent.genrePlan.check && r.items.isNotEmpty));
    } catch (e) {
      if (!mounted || gen != _generation) return;
      _error = e;
    }
    _loading = false;
    _notify();
    _fill();
  }

  void _retry() {
    if (_items.isEmpty) {
      _load();
    } else {
      _error = null;
      _more();
    }
  }

  void _apply(AnimeQuery q, {bool debounce = false}) {
    _q = q;
    _notify();
    _debounce?.cancel();
    if (debounce) {
      _debounce = Timer(const Duration(milliseconds: 450), _load);
    } else {
      _load();
    }
    if (_scroll.hasClients && _scroll.offset > 0) {
      _scroll.animateTo(0, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
  }

  void _toggleSearch() {
    if (_searching) {
      _closeSearch();
    } else {
      setState(() => _searching = true);
      WidgetsBinding.instance.addPostFrameCallback((_) => _searchFocus.requestFocus());
    }
  }

  void _closeSearch() {
    final had = _search.text.isNotEmpty;
    _search.clear();
    setState(() => _searching = false);
    if (had) _apply(_q.copyWith(search: ''));
  }

  Widget _showButton(BuildContext context, VoidCallback close, {double radius = 23}) => ValueListenableBuilder<int>(
        valueListenable: _changed,
        builder: (context, _, _) => Pressable(
          onTap: close,
          builder: (context, hovered, pressed) => AnimatedScale(
            scale: pressed ? .97 : 1,
            duration: const Duration(milliseconds: 120),
            child: Container(
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: hovered ? Colors.white : const Color(0xFFF1F1F5), borderRadius: BorderRadius.circular(radius)),
              child: _loading && (_reloading || _items.isEmpty)
                  ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                  : Text('Show ${_countLabel(_total)}', style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700, fontSize: 14)),
            ),
          ),
        ),
      );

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
            width: 420,
            decoration: BoxDecoration(color: Look.fill),
            child: Column(children: [
              Padding(
                padding: EdgeInsets.fromLTRB(24, Layout.topChrome(context) + 8, 12, 4),
                child: ValueListenableBuilder<int>(
                  valueListenable: _changed,
                  builder: (context, _, _) => Row(children: [
                    Icon(Icons.tune_rounded, size: 20, color: VesperColors.accent),
                    const SizedBox(width: 10),
                    const Expanded(child: Text('Filters', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
                    if (_q.activeFilters > 0) TextButton(onPressed: () => _apply(_q.cleared()), child: const Text('Clear all')),
                    IconButton(onPressed: () => Navigator.pop(panel), icon: Icon(Icons.close_rounded, color: VesperColors.textDim)),
                  ]),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  controller: _filterScroll,
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                  child: ValueListenableBuilder<int>(
                    valueListenable: _changed,
                    builder: (context, _, _) => _AnimeFilters(query: _q, onChanged: _apply),
                  ),
                ),
              ),
              Padding(padding: const EdgeInsets.fromLTRB(24, 8, 24, 20), child: _showButton(context, () => Navigator.pop(panel))),
            ]),
          ),
        ),
      ),
    );
  }

  void _openFilterSheet() {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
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
          child: Column(children: [
            Expanded(
              child: ListView(controller: sc, padding: const EdgeInsets.fromLTRB(18, 10, 18, 18), children: [
                Center(
                  child: Container(width: 38, height: 4, decoration: BoxDecoration(color: VesperColors.strokeHi, borderRadius: BorderRadius.circular(2))),
                ),
                ValueListenableBuilder<int>(
                  valueListenable: _changed,
                  builder: (context, _, _) => _AnimeFilters(query: _q, onChanged: _apply),
                ),
              ]),
            ),
            SafeArea(
              top: false,
              child: Padding(padding: const EdgeInsets.fromLTRB(18, 8, 18, 14), child: _showButton(context, () => Navigator.pop(sheet), radius: 12)),
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final ff = Layout.of(context);
    final side = phone ? 16.0 : Layout.inset(context);
    final right = phone ? 16.0 : 40.0;
    final top = Layout.topChrome(context) + (phone ? 12 : 26);
    final maxExtent = switch (ff) {
      FormFactor.phone => 128.0,
      FormFactor.tablet => 160.0,
      FormFactor.desktop => (MediaQuery.sizeOf(context).width * .11).clamp(160.0, 210.0),
    };

    return ColoredBox(
      color: Ambient.base(context),
      child: LitBy(art: _items.firstOrNull?.banner ?? _items.firstOrNull?.cover, child: PageScrollbar(
        controller: _scroll,
        child: CustomScrollView(controller: _scroll, slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(side, top, right, 0),
            sliver: SliverToBoxAdapter(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (Navigator.of(context).canPop()) ...[
                        Transform.translate(offset: const Offset(-8, 0), child: _BackLink(onTap: () => Navigator.of(context).maybePop())),
                        const SizedBox(height: 10),
                      ],
                      Text(widget.title, style: Look.display(phone ? 34 : 44)),
                      const SizedBox(height: 6),
                      Text(
                        _total > 0 ? 'From AniList  ·  ${_countLabel(_total)}' : 'From AniList',
                        style: TextStyle(color: VesperColors.textDim, fontSize: 13),
                      ),
                    ]),
                  ),
                  _RoundButton(
                    icon: _searching ? Icons.close_rounded : Icons.search_rounded,
                    tooltip: _searching ? 'Close search' : 'Search anime',
                    active: _searching,
                    onTap: _toggleSearch,
                  ),
                ]),
                AnimatedSize(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topLeft,
                  child: !_searching
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: _SearchField(
                            controller: _search,
                            focus: _searchFocus,
                            onChanged: (v) => _apply(_q.copyWith(search: v), debounce: true),
                            onClose: _closeSearch,
                          ),
                        ),
                ),
                const SizedBox(height: 18),
                Row(children: [
                  Expanded(
                    child: _SortBar(
                      sort: _q.sort,
                      searching: _q.search.trim().isNotEmpty,
                      onChanged: (s) => _apply(_q.copyWith(sort: s)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _FiltersButton(count: _q.activeFilters, onTap: ff == FormFactor.desktop ? _openFilterDrawer : _openFilterSheet),
                ]),
                _ActiveFilters(query: _q, onChanged: _apply),
                const SizedBox(height: 16),
                AnimatedOpacity(
                  opacity: _reloading ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: ClipRRect(
                    borderRadius: BorderRadius.all(Radius.circular(2)),
                    child: LinearProgressIndicator(minHeight: 2, color: VesperColors.accent, backgroundColor: Color(0x14FFFFFF)),
                  ),
                ),
                const SizedBox(height: 10),
              ]),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(side, 0, right, 0),
            sliver: ValueListenableBuilder<bool>(valueListenable: PosterNames.changes, builder: (context, _, _) => _grid(maxExtent)),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(side, 24, right, phone ? 110 + MediaQuery.paddingOf(context).bottom : 48),
              child: _footer(),
            ),
          ),
        ]),
      )),
    );
  }

  Widget _grid(double maxExtent) {
    final named = PosterNames.on;
    final nameH = named ? CardName.heightOf(context) : 0.0;
    final delegate = PosterGridDelegate(
      maxCrossAxisExtent: maxExtent,
      extra: nameH,
      mainAxisSpacing: 14,
      crossAxisSpacing: 12,
    );
    if (_items.isEmpty && _loading) {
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
    if (_items.isEmpty) {
      return SliverToBoxAdapter(
        child: _error != null
            ? _Message(
                icon: Icons.wifi_off_rounded,
                title: "Couldn't reach AniList",
                body: 'Check your connection and try again.',
                action: 'Retry',
                onAction: _retry,
              )
            : _Message(
                icon: Icons.travel_explore_rounded,
                title: 'Nothing matches',
                body: _q.search.trim().isNotEmpty ? 'Try another name, or fewer filters.' : 'Try removing a filter or widening a range.',
                action: 'Clear filters',
                onAction: () => _apply(_q.cleared()),
              ),
      );
    }
    return SliverAnimatedOpacity(
      opacity: _reloading ? .35 : 1,
      duration: const Duration(milliseconds: 220),
      sliver: SliverGrid(
        gridDelegate: delegate,
        delegate: SliverChildBuilderDelegate(
          (_, i) {
            final a = _items[i];
            return FadeSlideIn(
              key: ValueKey('$_generation/${a.id}'),
              delay: Duration(milliseconds: 22 * (i % 20)),
              offset: 12,
              child: AnimeCard(anime: a, heroTag: 'anime/${a.id}', named: named),
            );
          },
          childCount: _items.length,
        ),
      ),
    );
  }

  Widget _footer() {
    if (_items.isEmpty) return const SizedBox.shrink();
    if (_error != null) return Center(child: TextButton(onPressed: _retry, child: const Text("Couldn't load more · Retry")));
    if (_loading && !_reloading) {
      return Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.accent)));
    }
    if (!_hasMore) return Center(child: Text("That's everything", style: TextStyle(color: VesperColors.textFaint, fontSize: 12)));
    return const SizedBox(height: 22);
  }
}

String _countLabel(int n) => n >= 5000 ? '5,000+ titles' : '${fmtThousands(n)} title${n == 1 ? '' : 's'}';

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tooltip, required this.onTap, this.active = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) => Pressable(
        tooltip: tooltip,
        onTap: onTap,
        builder: (context, hovered, pressed) => AnimatedScale(
          scale: pressed ? .92 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active ? VesperColors.accent.withValues(alpha: .22) : VesperColors.ink.withValues(alpha: hovered ? .14 : .07),
            ),
            child: Icon(icon, size: 21, color: active ? VesperColors.accent : VesperColors.text),
          ),
        ),
      );
}

class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.focus, required this.onChanged, required this.onClose});
  final TextEditingController controller;
  final FocusNode focus;
  final ValueChanged<String> onChanged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
        bindings: backBindings(onClose),
        child: TextField(
          controller: controller,
          focusNode: focus,
          onChanged: onChanged,
          textInputAction: TextInputAction.search,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
          decoration: InputDecoration(
            hintText: 'Search anime by name (English, romaji or Japanese)',
            hintStyle: TextStyle(color: VesperColors.textFaint),
            prefixIcon: Icon(Icons.search_rounded, color: VesperColors.textDim),
            suffixIcon: withVoiceSearch(
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (context, v, _) => v.text.isEmpty
                    ? const SizedBox.shrink()
                    : IconButton(
                        tooltip: 'Clear',
                        onPressed: () {
                          controller.clear();
                          onChanged('');
                          focus.requestFocus();
                        },
                        icon: Icon(Icons.close_rounded, size: 18, color: VesperColors.textDim),
                      ),
              ),
              controller: controller,
              onHeard: onChanged,
              prompt: 'Search anime',
            ),
            filled: true,
            fillColor: VesperColors.ink.withValues(alpha: .06),
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: VesperColors.stroke)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: VesperColors.stroke)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: VesperColors.accent.withValues(alpha: .6))),
          ),
        ),
      );
}

class AnimeCard extends StatelessWidget {
  const AnimeCard({super.key, required this.anime, this.heroTag, this.named = false});
  final Anime anime;
  final String? heroTag;

  final bool named;

  @override
  Widget build(BuildContext context) {
    final a = anime;
    final tag = heroTag;
    final tint = animeColor(a) ?? VesperColors.surface;
    final cover = Layout.isPhone(context) ? a.coverSmall : a.cover;
    final badge = a.nextEpisode != null && a.nextEpisodeAt != null
        ? 'EP ${a.nextEpisode} · ${airsIn(a.nextEpisodeAt!)}'
        : (a.format != 'TV' && a.format.isNotEmpty ? a.formatLabel : null);
    return OutlineCard(
      label: a.title,
      art: a.banner ?? a.cover,
      onTap: () => openAnime(context, a, heroTag: tag),
      below: named ? CardName(title: a.title, detail: [if (a.formatLabel.isNotEmpty) a.formatLabel, if (a.year != null) '${a.year}'].join(' · ')) : null,
      builder: (hovered) => Stack(fit: StackFit.expand, children: [
        LayoutBuilder(
          builder: (context, c) => _MaybeHero(
            tag: tag,
            child: cover == null
                ? Container(
                    color: tint.withValues(alpha: .35),
                    padding: const EdgeInsets.all(12),
                    alignment: Alignment.center,
                    child: Text(a.title, textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: VesperColors.textDim)),
                  )
                : CachedNetworkImage(
                    imageUrl: cover,
                    httpHeaders: NetImage.effectiveHeaders(cover),
                    fit: BoxFit.cover,
                    memCacheWidth: NetImage.note(cover, decodeWidth(context, coverWidth(c))),
                    fadeInDuration: const Duration(milliseconds: 300),
                    placeholder: (_, _) => ColoredBox(color: tint.withValues(alpha: .35)),
                    errorWidget: (_, _, _) => ColoredBox(color: tint.withValues(alpha: .35)),
                  ),
          ),
        ),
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
                  Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, height: 1.2, color: Colors.white)),
                  const SizedBox(height: 3),
                ],
                Row(children: [
                  Expanded(
                    child: Text(
                      [a.formatLabel, if (a.year != null) '${a.year}', if (a.episodes != null && !a.isMovie) '${a.episodes} ep'].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: VesperColors.textDim),
                    ),
                  ),
                  if (a.score != null) ...[
                    const Icon(Icons.star_rounded, size: 12, color: VesperColors.star),
                    const SizedBox(width: 2),
                    Text('${a.score}%', style: const TextStyle(fontSize: 10.5, color: VesperColors.star)),
                  ],
                ]),
              ]),
            ),
          ),
        ),
        if (badge != null)
          Positioned(
            top: 7,
            left: 7,
            right: 7,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(color: Colors.black.withValues(alpha: .65), borderRadius: BorderRadius.circular(4)),
                child: Text(badge, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, letterSpacing: .4)),
              ),
            ),
          ),
      ]),
    );
  }
}

class _MaybeHero extends StatelessWidget {
  const _MaybeHero({required this.tag, required this.child});
  final String? tag;
  final Widget child;

  @override
  Widget build(BuildContext context) => tag == null ? child : Hero(tag: tag!, child: child);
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
            borderRadius: BorderRadius.circular(12),
            color: hovered ? VesperColors.ink.withValues(alpha: .1) : Colors.transparent,
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.chevron_left_rounded, size: 20, color: hovered ? VesperColors.text : VesperColors.textDim),
            Text('Back', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: hovered ? VesperColors.text : VesperColors.textDim)),
          ]),
        ),
      );
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.title, required this.body, required this.action, required this.onAction});
  final IconData icon;
  final String title;
  final String body;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 60),
        child: Center(
          child: Column(children: [
            Icon(icon, size: 40, color: VesperColors.textFaint),
            const SizedBox(height: 12),
            Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(body, textAlign: TextAlign.center, style: TextStyle(color: VesperColors.textDim)),
            const SizedBox(height: 14),
            TextButton(onPressed: onAction, child: Text(action)),
          ]),
        ),
      );
}


class _SortBar extends StatelessWidget {
  const _SortBar({required this.sort, required this.searching, required this.onChanged});
  final AnimeSort sort;
  final bool searching;
  final ValueChanged<AnimeSort> onChanged;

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
            child: DpadRail(child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (final s in AnimeSort.values)
                Pressable(
                  onTap: () => onChanged(s),
                  autofocusFallback: s == sort,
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
                        Text(
                          searching && s == AnimeSort.trending ? 'Best match' : s.label,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: on ? FontWeight.w700 : FontWeight.w600,
                            color: on || hovered ? VesperColors.text : VesperColors.textDim,
                          ),
                        ),
                      ]),
                    );
                  },
                ),
            ])),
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
              if (count > 0)
                Container(
                  margin: const EdgeInsets.only(left: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: VesperColors.accent, borderRadius: BorderRadius.circular(14)),
                  child: Text('$count', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: VesperColors.onAccent)),
                ),
            ]),
          ),
        ),
      );
}

String _range(int? lo, int? hi, String unit) =>
    lo != null && hi != null ? '$lo–$hi$unit' : (lo != null ? '$lo+$unit' : 'up to $hi$unit');

class _ActiveFilters extends StatelessWidget {
  const _ActiveFilters({required this.query, required this.onChanged});
  final AnimeQuery query;
  final void Function(AnimeQuery q, {bool debounce}) onChanged;

  @override
  Widget build(BuildContext context) {
    final q = query;
    Set<String> minus(Set<String> s, String x) => {...s}..remove(x);
    final genrePills = <(String, AnimeQuery, GenreMode)>[
      for (final g in q.genres) (g, q.withGenre(g, GenreMode.off), GenreMode.or),
      for (final g in q.genresAnd) ('Must have $g', q.withGenre(g, GenreMode.off), GenreMode.and),
      for (final g in q.genresNot) ('Not $g', q.withGenre(g, GenreMode.off), GenreMode.not),
    ];
    final pills = <(String, AnimeQuery)>[
      for (final t in q.tags) (t, q.copyWith(tags: minus(q.tags, t))),
      for (final t in q.tagsNot) ('Not $t', q.copyWith(tagsNot: minus(q.tagsNot, t))),
      for (final f in q.formats) (animeFormats[f] ?? f, q.copyWith(formats: minus(q.formats, f))),
      for (final s in q.statuses) (animeStatuses[s] ?? s, q.copyWith(statuses: minus(q.statuses, s))),
      if (q.season != null) (animeSeasons[q.season] ?? q.season!, q.copyWith(season: null)),
      if (q.yearFrom != null || q.yearTo != null)
        (
          q.yearFrom == q.yearTo ? '${q.yearFrom}' : (q.yearFrom != null && q.yearTo != null ? '${q.yearFrom}–${q.yearTo}' : (q.yearFrom != null ? '${q.yearFrom} on' : 'Until ${q.yearTo}')),
          q.copyWith(yearFrom: null, yearTo: null),
        ),
      for (final s in q.sources) (animeSources[s] ?? s, q.copyWith(sources: minus(q.sources, s))),
      if (q.country != null) (animeCountries[q.country] ?? q.country!, q.copyWith(country: null)),
      for (final s in q.streaming) ('On $s', q.copyWith(streaming: minus(q.streaming, s))),
      if (q.episodesMin != null || q.episodesMax != null) (_range(q.episodesMin, q.episodesMax, ' episodes'), q.copyWith(episodesMin: null, episodesMax: null)),
      if (q.durationMin != null || q.durationMax != null) (_range(q.durationMin, q.durationMax, ' min'), q.copyWith(durationMin: null, durationMax: null)),
      if (q.scoreMin != null || q.scoreMax != null) ('Score ${_range(q.scoreMin, q.scoreMax, '%')}', q.copyWith(scoreMin: null, scoreMax: null)),
      if (q.doujin) ('Doujin', q.copyWith(doujin: false)),
      if (q.tagRank != null && (q.tags.isNotEmpty || q.tagsNot.isNotEmpty)) ('Tags ${q.tagRank}%+', q.copyWith(tagRank: null)),
      if (q.adult == AdultFilter.only) ('Adult only', q.copyWith(adult: AdultFilter.include)),
      if (q.adult == AdultFilter.include) ('Incl. adult', q.copyWith(adult: AdultFilter.hide)),
    ];
    return AnimatedSize(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topLeft,
      child: pills.isEmpty && genrePills.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                for (final (label, next, mode) in [...genrePills, for (final (l, n) in pills) (l, n, GenreMode.off)])
                  Pressable(
                    key: ValueKey(label),
                    onTap: () => onChanged(next),
                    builder: (context, hovered, _) {
                      final tint = mode == GenreMode.off ? VesperColors.accent : GenreChip.tone(mode);
                      final mark = GenreChip.mark(mode);
                      return AnimatedContainer(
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
                          Icon(Icons.close_rounded, size: 14, color: VesperColors.textDim),
                        ]),
                      );
                    },
                  ),
                Pressable(
                  onTap: () => onChanged(q.cleared()),
                  builder: (context, hovered, _) => Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    child: Text('Clear all',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: hovered ? VesperColors.accent : VesperColors.textDim)),
                  ),
                ),
              ]),
            ),
    );
  }
}


class _AnimeFilters extends StatefulWidget {
  const _AnimeFilters({required this.query, required this.onChanged});
  final AnimeQuery query;
  final void Function(AnimeQuery q, {bool debounce}) onChanged;

  @override
  State<_AnimeFilters> createState() => _AnimeFiltersState();
}

class _AnimeFiltersState extends State<_AnimeFilters> {
  final _genres = AniList.genres();
  final _tags = AniList.tags();
  final _sites = AniList.streamingSites();
  final _tagSearch = TextEditingController();

  @override
  void dispose() {
    _tagSearch.dispose();
    super.dispose();
  }

  AnimeQuery get q => widget.query;
  bool get _adult => AppSettings.animeAdult.value;

  Future<void> _allowAdult() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VesperColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: const Text('Adult anime (18+)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 380,
          child: Text(
            'This shows hentai and other titles AniList marks as adult, including explicit cover art. '
            "Only turn it on if you're 18 or older. You can turn it off again here.",
            style: TextStyle(color: VesperColors.textDim, height: 1.5),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: VesperColors.accent, foregroundColor: VesperColors.onAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("I'm 18 or older", style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    AppSettings.animeAdult.set(true);
    _set(q.copyWith(adult: AdultFilter.include));
  }
  void _set(AnimeQuery next, {bool debounce = false}) => widget.onChanged(next, debounce: debounce);

  Set<String> _flip(Set<String> s, String x) => s.contains(x) ? ({...s}..remove(x)) : {...s, x};

  void _cycle(String x) {
    final inc = q.tags, exc = q.tagsNot;
    final (Set<String> i, Set<String> e) = inc.contains(x)
        ? ({...inc}..remove(x), {...exc, x})
        : (exc.contains(x) ? (inc, {...exc}..remove(x)) : ({...inc, x}, exc));
    _set(q.copyWith(tags: i, tagsNot: e));
  }

  int _state(String x) => q.tags.contains(x) ? 1 : (q.tagsNot.contains(x) ? 2 : 0);

  @override
  Widget build(BuildContext context) {
    final year = DateTime.now().year + 1;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const _Label('Genres'),
      const GenreLegend(),
      const SizedBox(height: 10),
      _Loaded<List<String>>(
        future: _genres,
        builder: (genres) => Wrap(spacing: 6, runSpacing: 6, children: [
          for (final g in genres)
            if (_adult || !adultGenres.contains(g)) GenreChip(label: g, mode: q.genreMode(g), onTap: () => _set(q.cycleGenre(g))),
        ]),
      ),
      const _Label('Tags', hint: 'Tap once to include, twice to exclude'),
      _Loaded<List<AnimeTag>>(
        future: _tags,
        builder: (tags) => ValueListenableBuilder<TextEditingValue>(
          valueListenable: _tagSearch,
          builder: (context, v, _) {
            final picked = [...q.tags, ...q.tagsNot];
            final find = v.text.trim().toLowerCase();
            final matches = find.isEmpty
                ? const <AnimeTag>[]
                : tags.where((t) => !picked.contains(t.name) && (_adult || !t.adult) && (t.name.toLowerCase().contains(find) || t.category.toLowerCase().contains(find))).take(30).toList();
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(
                controller: _tagSearch,
                style: const TextStyle(fontSize: 13),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Find a tag: isekai, time travel, iyashikei…',
                  hintStyle: TextStyle(color: VesperColors.textFaint, fontSize: 13),
                  prefixIcon: Icon(Icons.sell_outlined, size: 17, color: VesperColors.textDim),
                  filled: true,
                  fillColor: VesperColors.ink.withValues(alpha: .05),
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                ),
              ),
              if (picked.isNotEmpty || matches.isNotEmpty) const SizedBox(height: 10),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final t in picked) _TriChip(label: t, state: _state(t), onTap: () => _cycle(t)),
                for (final t in matches) _TriChip(label: t.name, state: 0, tooltip: t.description, onTap: () => _cycle(t.name)),
              ]),
              if (find.isNotEmpty && matches.isEmpty)
                Padding(padding: EdgeInsets.only(top: 8), child: Text('No tag by that name', style: TextStyle(fontSize: 12, color: VesperColors.textFaint))),
              if (picked.isNotEmpty)
                _Percent(
                  label: 'Minimum tag relevance',
                  value: q.tagRank ?? 0,
                  onChanged: (v) => _set(q.copyWith(tagRank: v == 0 ? null : v), debounce: true),
                ),
            ]);
          },
        ),
      ),
      const _Label('Format'),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final MapEntry(:key, :value) in animeFormats.entries)
          _Chip(label: value, selected: q.formats.contains(key), onTap: () => _set(q.copyWith(formats: _flip(q.formats, key)))),
      ]),
      const _Label('Airing status'),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final MapEntry(:key, :value) in animeStatuses.entries)
          _Chip(label: value, selected: q.statuses.contains(key), onTap: () => _set(q.copyWith(statuses: _flip(q.statuses, key)))),
      ]),
      const _Label('Season'),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final MapEntry(:key, :value) in animeSeasons.entries)
          _Chip(label: value, selected: q.season == key, onTap: () => _set(q.copyWith(season: q.season == key ? null : key))),
      ]),
      const _Label('Year'),
      Row(children: [
        Expanded(
          child: _YearPick(
            label: q.yearFrom == null ? 'From any year' : 'From ${q.yearFrom}',
            active: q.yearFrom != null,
            first: year,
            onPicked: (y) => _set(q.copyWith(yearFrom: y, yearTo: y != null && q.yearTo != null && q.yearTo! < y ? y : q.yearTo)),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _YearPick(
            label: q.yearTo == null ? 'To any year' : 'To ${q.yearTo}',
            active: q.yearTo != null,
            first: year,
            onPicked: (y) => _set(q.copyWith(yearTo: y, yearFrom: y != null && q.yearFrom != null && q.yearFrom! > y ? y : q.yearFrom)),
          ),
        ),
      ]),
      const _Label('Streaming on'),
      _Loaded<List<StreamingSite>>(
        future: _sites,
        builder: (sites) => Wrap(spacing: 6, runSpacing: 6, children: [
          for (final s in sites) _Chip(label: s.name, selected: q.streaming.contains(s.name), onTap: () => _set(q.copyWith(streaming: _flip(q.streaming, s.name)))),
        ]),
      ),
      const _Label('Country of origin'),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final MapEntry(:key, :value) in animeCountries.entries)
          _Chip(label: value, selected: q.country == key, onTap: () => _set(q.copyWith(country: q.country == key ? null : key))),
      ]),
      const _Label('Source material'),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final MapEntry(:key, :value) in animeSources.entries)
          _Chip(label: value, selected: q.sources.contains(key), onTap: () => _set(q.copyWith(sources: _flip(q.sources, key)))),
      ]),
      _Range(
        label: 'Episodes',
        max: AnimeQuery.maxEpisodes,
        lo: q.episodesMin,
        hi: q.episodesMax,
        unit: '',
        onChanged: (lo, hi) => _set(q.copyWith(episodesMin: lo, episodesMax: hi), debounce: true),
      ),
      _Range(
        label: 'Episode length',
        max: AnimeQuery.maxDuration,
        lo: q.durationMin,
        hi: q.durationMax,
        unit: ' min',
        onChanged: (lo, hi) => _set(q.copyWith(durationMin: lo, durationMax: hi), debounce: true),
      ),
      _Range(
        label: 'Average score',
        max: 100,
        lo: q.scoreMin,
        hi: q.scoreMax,
        unit: '%',
        onChanged: (lo, hi) => _set(q.copyWith(scoreMin: lo, scoreMax: hi), debounce: true),
      ),
      const SizedBox(height: 18),
      Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Doujin only', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            SizedBox(height: 2),
            Text('Self-published, unlicensed works', style: TextStyle(fontSize: 11.5, color: VesperColors.textFaint)),
          ]),
        ),
        Switch(value: q.doujin, activeThumbColor: VesperColors.accent, onChanged: (v) => _set(q.copyWith(doujin: v))),
      ]),
      const _Label('Adult content (18+)'),
      if (!_adult)
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Show adult anime', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              SizedBox(height: 2),
              Text('Hentai and other titles AniList marks 18+', style: TextStyle(fontSize: 11.5, color: VesperColors.textFaint)),
            ]),
          ),
          Switch(value: false, activeThumbColor: VesperColors.accent, onChanged: (_) => _allowAdult()),
        ])
      else ...[
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final (f, label) in const [(AdultFilter.hide, 'Hide'), (AdultFilter.include, 'Include'), (AdultFilter.only, 'Only adult')])
            _Chip(label: label, selected: q.adult == f, onTap: () => _set(q.copyWith(adult: f))),
        ]),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: VesperColors.textDim),
            onPressed: () => AppSettings.animeAdult.set(false),
            child: const Text('Turn adult content off', style: TextStyle(fontSize: 12)),
          ),
        ),
      ],
    ]);
  }
}

class _Loaded<T> extends StatelessWidget {
  const _Loaded({required this.future, required this.builder});
  final Future<T> future;
  final Widget Function(T value) builder;

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
        future: future,
        builder: (context, s) {
          if (s.hasData) return builder(s.data as T);
          if (s.hasError) return Text("Couldn't load these from AniList", style: TextStyle(fontSize: 12, color: VesperColors.textFaint));
          return const Shimmer(child: SkeletonBox(width: double.infinity, height: 64, radius: 8));
        },
      );
}

class _Label extends StatelessWidget {
  const _Label(this.text, {this.hint});
  final String text;
  final String? hint;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 22, bottom: 10),
        child: Row(children: [
          Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: VesperColors.textDim)),
          if (hint != null) ...[
            const SizedBox(width: 8),
            Flexible(child: Text(hint!, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: VesperColors.textFaint))),
          ],
        ]),
      );
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _TriChip(label: label, state: selected ? 1 : 0, onTap: onTap);
}

class _TriChip extends StatelessWidget {
  const _TriChip({required this.label, required this.state, required this.onTap, this.tooltip});
  final String label;
  final int state;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) => Pressable(
        tooltip: tooltip == null || tooltip!.isEmpty ? null : tooltip,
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
              color: switch (state) {
                1 => Colors.white,
                2 => const Color(0x33FF4D4F),
                _ => VesperColors.ink.withValues(alpha: hovered ? .12 : .05),
              },
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (state == 2) ...[const Icon(Icons.remove_circle_outline_rounded, size: 13, color: Color(0xFFFF8A8C)), const SizedBox(width: 4)],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  decoration: state == 2 ? TextDecoration.lineThrough : null,
                  decorationColor: const Color(0xFFFF8A8C),
                  color: switch (state) {
                    1 => Colors.black,
                    2 => const Color(0xFFFF8A8C),
                    _ => hovered ? VesperColors.text : VesperColors.textDim,
                  },
                ),
              ),
            ]),
          ),
        ),
      );
}

class _YearPick extends StatelessWidget {
  const _YearPick({required this.label, required this.active, required this.first, required this.onPicked});
  final String label;
  final bool active;
  final int first;
  final ValueChanged<int?> onPicked;

  @override
  Widget build(BuildContext context) => PopupMenuButton<int>(
        tooltip: '',
        color: VesperColors.surfaceHi,
        constraints: const BoxConstraints(maxHeight: 320, minWidth: 140),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        onSelected: (y) => onPicked(y == 0 ? null : y),
        itemBuilder: (_) => [
          const PopupMenuItem(value: 0, height: 34, child: Text('Any year', style: TextStyle(fontSize: 13))),
          for (var y = first; y >= 1940; y--) PopupMenuItem(value: y, height: 34, child: Text('$y', style: const TextStyle(fontSize: 13))),
        ],
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: active ? Look.fillStrong : Look.fill,
          ),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: 12.5, color: active ? VesperColors.text : VesperColors.textDim))),
            Icon(Icons.expand_more_rounded, size: 16, color: VesperColors.textFaint),
          ]),
        ),
      );
}

class _Percent extends StatefulWidget {
  const _Percent({required this.label, required this.value, required this.onChanged});
  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  State<_Percent> createState() => _PercentState();
}

class _PercentState extends State<_Percent> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final v = _dragging ?? widget.value.toDouble();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Row(children: [
          Text(widget.label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: VesperColors.textDim)),
          const Spacer(),
          Text(v == 0 ? 'Any' : '${v.round()}%+', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: v == 0 ? VesperColors.textFaint : VesperColors.text)),
        ]),
      ),
      SliderTheme(
        data: SliderTheme.of(context).copyWith(
          activeTrackColor: VesperColors.accent,
          inactiveTrackColor: VesperColors.ink.withValues(alpha: .1),
          thumbColor: Colors.white,
          overlayColor: VesperColors.accent.withValues(alpha: .15),
          trackHeight: 3,
        ),
        child: Slider(
          value: v,
          max: 100,
          divisions: 20,
          onChanged: (x) => setState(() => _dragging = x),
          onChangeEnd: (x) {
            setState(() => _dragging = null);
            widget.onChanged(x.round());
          },
        ),
      ),
    ]);
  }
}

class _Range extends StatefulWidget {
  const _Range({required this.label, required this.max, required this.lo, required this.hi, required this.unit, required this.onChanged});
  final String label;
  final int max;
  final int? lo;
  final int? hi;
  final String unit;
  final void Function(int? lo, int? hi) onChanged;

  @override
  State<_Range> createState() => _RangeState();
}

class _RangeState extends State<_Range> {
  RangeValues? _dragging;

  RangeValues get _values => _dragging ?? RangeValues((widget.lo ?? 0).toDouble(), (widget.hi ?? widget.max).toDouble());

  @override
  Widget build(BuildContext context) {
    final v = _values;
    final lo = v.start.round(), hi = v.end.round();
    final any = lo == 0 && hi == widget.max;
    final text = any ? 'Any' : '$lo–${hi == widget.max ? '${widget.max}+' : '$hi'}${widget.unit}';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(top: 22),
        child: Row(children: [
          Text(widget.label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: VesperColors.textDim)),
          const Spacer(),
          Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: any ? VesperColors.textFaint : VesperColors.text)),
        ]),
      ),
      SliderTheme(
        data: SliderTheme.of(context).copyWith(
          activeTrackColor: VesperColors.accent,
          inactiveTrackColor: VesperColors.ink.withValues(alpha: .1),
          thumbColor: Colors.white,
          overlayColor: VesperColors.accent.withValues(alpha: .15),
          trackHeight: 3,
        ),
        child: RangeSlider(
          values: v,
          max: widget.max.toDouble(),
          divisions: widget.max,
          onChanged: (r) => setState(() => _dragging = r),
          onChangeEnd: (r) {
            setState(() => _dragging = null);
            final a = r.start.round(), b = r.end.round();
            widget.onChanged(a == 0 ? null : a, b == widget.max ? null : b);
          },
        ),
      ),
    ]);
  }
}
