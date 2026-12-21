import 'dart:async';
import 'dart:ui';

import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/manga/manga_library.dart';
import '../../core/nav_sections.dart' show NavLayout;
import '../../data/downloads/downloads.dart' show DownloadKind, DownloadState, Downloads;
import '../../data/manga/plugin_comics.dart';
import '../../data/manga/sites/site_comics.dart';
import '../../data/manga/sites/site_list.dart' show MangaSites;
import '../../data/merge/cross_source_merge.dart';
import '../../data/translation/translation_service.dart';
import '../../models/manga/manga.dart';
import '../../models/manga/manga_chapter.dart';
import '../../widgets/common.dart';
import 'manga_widgets.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'manga_page.dart';
import 'manga_download_page.dart';
import 'manga_reader_page.dart';
import '../../widgets/ambient.dart';
import '../../core/look.dart';

class MangaDetailsPage extends StatefulWidget {
  const MangaDetailsPage({
    super.key,
    required this.manga,
    this.heroTag,
    this.initialMirrors = const [],
  });
  final Manga manga;
  final String? heroTag;
  final List<Manga> initialMirrors;

  @override
  State<MangaDetailsPage> createState() => _MangaDetailsPageState();
}

class _MangaDetailsPageState extends State<MangaDetailsPage> {
  final _scroll = ScrollController();
  late Manga _activeManga = widget.manga;
  late Future<List<MangaChapter>> _chapters = chaptersOf(_activeManga);
  late Future<MangaProgress?> _progress = MangaHistory.forManga(widget.manga);
  bool _newestFirst = true;
  bool _synopsisOpen = false;
  String? _translatedSynopsis;
  bool _translatingSynopsis = false;

  Future<void> _toggleTranslateSynopsis() async {
    if (_translatedSynopsis != null) {
      setState(() => _translatedSynopsis = null);
      return;
    }
    final text = m.synopsis?.trim() ?? '';
    if (_translatingSynopsis || text.isEmpty) return;
    setState(() => _translatingSynopsis = true);
    try {
      final res = await AiTranslationService.instance.translateQuick(text);
      if (mounted) setState(() => _translatedSynopsis = res);
    } catch (e) {
      if (mounted) showToast(context, Text('Translation failed: $e'), icon: Icons.error_outline_rounded);
    } finally {
      if (mounted) setState(() => _translatingSynopsis = false);
    }
  }

  late Manga _m = widget.manga;
  Manga get m => _m;

  @override
  void initState() {
    super.initState();
    MangaHistory.revision.addListener(_refreshProgress);
    Downloads.instance.addListener(_onDownloads);
    Downloads.instance.initialize().then((_) => _onDownloads());
    if (widget.initialMirrors.isNotEmpty) {
      unawaited(MergedMangaLinks.mergeAutoMirrors(widget.manga.id, widget.initialMirrors));
    }
    _refreshMetadataFor(_activeManga);
  }

  void _refreshMetadataFor(Manga target) {
    if (PluginComics.isPlugin(target.id)) {
      PluginComics.series(target).then((x) {
        if (mounted && _activeManga.id == target.id) setState(() => _m = x.manga);
      }, onError: (Object _) {});
    } else if (MangaSites.isSite(target.id)) {
      SiteComics.series(target).then((x) {
        if (mounted && _activeManga.id == target.id) setState(() => _m = x.manga);
      }, onError: (Object _) {});
    }
  }

  void _switchMangaSource(Manga target) {
    if (target.id == _activeManga.id) return;
    setState(() {
      _activeManga = target;
      _m = target;
      _chapters = chaptersOf(target);
    });
    _refreshMetadataFor(target);
  }

  Future<void> _openMirrorPicker() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: VesperColors.surfaceHi,
      isScrollControlled: true,
      builder: (_) => _MangaMirrorSearchSheet(
        canonical: widget.manga,
        onToggleMirror: (candidate) async {
          final existing = MergedMangaLinks.linksFor(widget.manga.id);
          if (existing.any((e) => e.id == candidate.id)) {
            await MergedMangaLinks.removeLink(widget.manga.id, candidate.id);
          } else {
            await MergedMangaLinks.addLink(widget.manga.id, candidate);
          }
        },
      ),
    );
  }

  @override
  void dispose() {
    MangaHistory.revision.removeListener(_refreshProgress);
    Downloads.instance.removeListener(_onDownloads);
    _scroll.dispose();
    super.dispose();
  }

  void _refreshProgress() => setState(() {
        _progress = MangaHistory.forManga(widget.manga);
      });

  int _saved = -1;
  void _onDownloads() {
    final n = Downloads.instance.items.where((d) => d.kind == DownloadKind.manga && d.state == DownloadState.done).length;
    if (n == _saved || !mounted) return;
    _saved = n;
    setState(() {});
  }

  void _back() => Navigator.of(context).maybePop();

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.escape || e.logicalKey == LogicalKeyboardKey.backspace) {
      _back();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _read(List<MangaChapter> chapters, int index, {int page = 0}) =>
      openReader(context, manga: widget.manga, chapters: chapters, index: index, startPage: page);

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);

    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Listener(
        onPointerDown: (e) {
          if (e.buttons & kBackMouseButton != 0) _back();
        },
        child: ColoredBox(
          color: Ambient.base(context),
          child: Stack(children: [
            Positioned.fill(child: LitBy(art: m.cover, child: const SizedBox.expand())),
            PageScrollbar(
              controller: _scroll,
              child: CustomScrollView(controller: _scroll, slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset - 8, Layout.topChrome(context) + (phone ? 10 : 22), right, phone ? 8 : 14),
                  sliver: SliverToBoxAdapter(child: Align(alignment: Alignment.centerLeft, child: BackLink(onTap: _back))),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 0, right, phone ? 28 : 44),
                  sliver: SliverToBoxAdapter(child: phone ? _phoneHero() : _wideHero()),
                ),
                _chapterSlivers(inset, right),
                SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _cover(double w) => Container(
        width: w,
        height: w * 1.5,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: Hero(
          tag: widget.heroTag ?? 'manga/details/${m.id}',
          child: NetImage(url: m.cover, fallback: Icons.menu_book_rounded),
        ),
      );

  Widget _wideHero() => Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        _cover((MediaQuery.sizeOf(context).width * .14).clamp(200.0, 280.0)),
        const SizedBox(width: 36),
        Expanded(child: _info()),
      ]);

  Widget _phoneHero() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Center(child: _cover(180)),
        const SizedBox(height: 22),
        _info(),
      ]);

  Widget _info() {
    final phone = Layout.isPhone(context);
    final meta = [m.type, m.year, m.status].nonNulls.where((s) => s.isNotEmpty).toList();
    final synopsis = m.synopsis?.trim() ?? '';
    return FadeSlideIn(
      offset: 14,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(m.title, style: Look.display(phone ? 34 : 50)),
        const SizedBox(height: 10),
        Text.rich(
          TextSpan(children: [
            if (m.author != null && m.author!.isNotEmpty)
              TextSpan(text: m.author, style: TextStyle(color: VesperColors.text, fontWeight: FontWeight.w600)),
            for (final (i, x) in meta.indexed) TextSpan(text: i == 0 && (m.author ?? '').isEmpty ? x : '  ·  $x'),
          ]),
          style: TextStyle(color: VesperColors.textSoft, fontSize: 14),
        ),
        if (synopsis.isNotEmpty) ...[
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Pressable(
              onTap: () => setState(() => _synopsisOpen = !_synopsisOpen),
              builder: (context, _, _) => AnimatedSize(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topLeft,
                child: Text(_translatedSynopsis ?? synopsis,
                    maxLines: _synopsisOpen ? null : 4,
                    overflow: _synopsisOpen ? null : TextOverflow.ellipsis,
                    style: TextStyle(color: VesperColors.textSoft, fontSize: 14, height: 1.6)),
              ),
            ),
          ),
          const SizedBox(height: 4),
          TextButton.icon(
            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2)),
            onPressed: _translatingSynopsis ? null : _toggleTranslateSynopsis,
            icon: _translatingSynopsis
                ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.translate_rounded, size: 15),
            label: Text(
              _translatingSynopsis
                  ? 'Translating…'
                  : (_translatedSynopsis != null ? 'Show original synopsis' : 'Translate synopsis'),
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
        if (m.tags.isNotEmpty) ...[
          const SizedBox(height: 16),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final t in m.tags.take(12))
              TagPill(t, onTap: () => Navigator.of(context).push(ShellRoute(child: MangaPage(initialTag: t)))),
          ]),
        ],
        const SizedBox(height: 24),
        _actions(),
        ValueListenableBuilder<int>(
          valueListenable: MergedMangaLinks.revision,
          builder: (_, _, _) {
            final mirrors = MergedMangaLinks.linksFor(widget.manga.id);
            if (mirrors.isEmpty) return const SizedBox.shrink();
            final allSources = [widget.manga, ...mirrors];
            return Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Merged Sources (${allSources.length})', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: VesperColors.textSoft)),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final s in allSources)
                    InputChip(
                      label: Text(mangaSourceName(s)),
                      selected: s.id == _activeManga.id,
                      selectedColor: VesperColors.accent.withValues(alpha: .24),
                      onPressed: () => _switchMangaSource(s),
                      onDeleted: s.id == widget.manga.id ? null : () => MergedMangaLinks.removeLink(widget.manga.id, s.id),
                    ),
                ]),
              ]),
            );
          },
        ),
      ]),
    );
  }

  Widget _actions() => FutureBuilder<List<MangaChapter>>(
        future: _chapters,
        builder: (context, chaps) => FutureBuilder<MangaProgress?>(
          future: _progress,
          builder: (context, prog) {
            final order = readingOrder(chaps.data ?? const []);
            final p = prog.data;
            final rawAt = p?.indexIn(order) ?? -1;
            final alignedAt = p != null && rawAt < 0 && order.isNotEmpty
                ? bestMatchingMangaChapterIndex(
                    order,
                    previousLabel: p.chapterLabel,
                    fallbackIndex: p.chapterIndex,
                  )
                : rawAt;
            final resume = p != null && alignedAt >= 0 && alignedAt < order.length;
            return Wrap(spacing: 10, runSpacing: 10, children: [
              PillButton(
                primary: true,
                icon: Icons.auto_stories_rounded,
                label: order.isEmpty
                    ? (chaps.connectionState == ConnectionState.waiting ? 'Loading…' : 'No chapters')
                    : resume
                        ? 'Continue ${order[alignedAt].label}${p.page > 0 ? ' · p. ${p.page + 1}' : ''}'
                        : 'Start reading',
                onTap: order.isEmpty ? () {} : () => resume ? _read(order, alignedAt, page: p.page) : _read(order, 0),
              ),
              ValueListenableBuilder<List<Manga>>(
                valueListenable: MangaFavorites.items,
                builder: (context, _, _) {
                  final on = MangaFavorites.has(widget.manga);
                  return PillButton(
                    icon: on ? Icons.check_rounded : Icons.add_rounded,
                    label: on ? 'In Favorites' : 'Favorite',
                    onTap: () => MangaFavorites.toggle(widget.manga),
                  );
                },
              ),
              PillButton(
                icon: Icons.merge_type_rounded,
                label: 'Find Mirrors',
                onTap: _openMirrorPicker,
              ),
              if (NavLayout.downloadsHere && order.isNotEmpty)
                PillButton(
                  icon: Icons.download_rounded,
                  label: 'Download',
                  onTap: () => Navigator.of(context).push(ShellRoute(child: MangaDownloadPage(manga: _activeManga, chapters: order))),
                ),
            ]);
          },
        ),
      );

  Widget _chapterSlivers(double inset, double right) => FutureBuilder<List<MangaChapter>>(
        future: _chapters,
        builder: (context, snap) {
          if (snap.hasError) {
            return SliverToBoxAdapter(
              child: EmptyState(
                icon: Icons.wifi_off_rounded,
                title: "Couldn't load chapters",
                body: 'Check your connection or try another mirror source.',
                action: ('Retry', () => setState(() {
                      _chapters = chaptersOf(_activeManga);
                    })),
              ),
            );
          }
          if (!snap.hasData) {
            return SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
              sliver: SliverGrid.builder(
                gridDelegate: _grid,
                itemCount: 24,
                itemBuilder: (_, _) => const Shimmer(child: SkeletonBox(width: double.infinity, height: 60, radius: 10)),
              ),
            );
          }
          final order = readingOrder(snap.data!);
          if (order.isEmpty) {
            return const SliverToBoxAdapter(
              child: EmptyState(icon: Icons.menu_book_outlined, title: 'No chapters yet', body: 'Check back later.'),
            );
          }
          return FutureBuilder<MangaProgress?>(
            future: _progress,
            builder: (context, prog) {
              final current = prog.data?.indexIn(order);
              int indexAt(int i) => _newestFirst ? order.length - 1 - i : i;
              return SliverMainAxisGroup(slivers: [
                SliverToBoxAdapter(child: ShelfHeader(title: '${order.length} chapters')),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 0, right, 14),
                  sliver: SliverToBoxAdapter(
                    child: Wrap(spacing: 4, children: [
                      FilterChipPill(label: 'Newest first', selected: _newestFirst, onTap: () => setState(() => _newestFirst = true)),
                      FilterChipPill(label: 'Oldest first', selected: !_newestFirst, onTap: () => setState(() => _newestFirst = false)),
                    ]),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
                  sliver: SliverGrid.builder(
                    gridDelegate: _grid,
                    itemCount: order.length,
                    itemBuilder: (context, i) {
                      final index = indexAt(i);
                      return _ChapterTile(
                        chapter: order[index],
                        current: index == current,
                        read: current != null && index < current,
                        saved: Downloads.instance.savedChapter(order[index].id) != null,
                        onTap: () => index == current ? _read(order, index, page: prog.data!.page) : _read(order, index),
                      );
                    },
                  ),
                ),
              ]);
            },
          );
        },
      );

  static const _grid = SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 240,
    mainAxisExtent: 60,
    mainAxisSpacing: 10,
    crossAxisSpacing: 10,
  );
}


class _ChapterTile extends StatelessWidget {
  const _ChapterTile({required this.chapter, required this.current, required this.read, required this.onTap, this.saved = false});
  final MangaChapter chapter;
  final bool current;
  final bool read;

  final bool saved;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OutlineCard(
        label: chapter.label,
        radius: 10,
        onTap: onTap,
        builder: (hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          color: hovered || current ? VesperColors.surfaceHi : VesperColors.bg,
          child: Row(children: [
            AnimatedContainer(duration: const Duration(milliseconds: 200), width: 3, color: current ? VesperColors.accent : Colors.transparent),
            const SizedBox(width: 13),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(chapter.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: read && !hovered ? VesperColors.textFaint : VesperColors.text,
                    )),
                if (chapter.subtitle != null || current) ...[
                  const SizedBox(height: 2),
                  Text(current ? 'Reading' : chapter.subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: current ? VesperColors.accent : VesperColors.textFaint)),
                ],
              ]),
            ),
            if (saved)
              Padding(padding: EdgeInsets.only(right: read ? 4 : 12), child: Icon(Icons.download_done_rounded, size: 16, color: VesperColors.accent)),
            if (read)
              Padding(padding: EdgeInsets.only(right: 12), child: Icon(Icons.check_rounded, size: 16, color: VesperColors.textFaint)),
          ]),
        ),
      );
}

class _MangaMirrorSearchSheet extends StatefulWidget {
  const _MangaMirrorSearchSheet({
    required this.canonical,
    required this.onToggleMirror,
  });

  final Manga canonical;
  final Future<void> Function(Manga candidate) onToggleMirror;

  @override
  State<_MangaMirrorSearchSheet> createState() => _MangaMirrorSearchSheetState();
}

class _MangaMirrorSearchSheetState extends State<_MangaMirrorSearchSheet> {
  late final TextEditingController _queryCtrl = TextEditingController(text: widget.canonical.title);
  Future<List<Manga>>? _searchFuture;

  @override
  void initState() {
    super.initState();
    _runSearch();
  }

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  void _runSearch() {
    setState(() {
      _searchFuture = MergedMangaLinks.searchCandidates(widget.canonical, query: _queryCtrl.text);
    });
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      builder: (ctx, sc) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(children: [
            const Expanded(child: Text('Find & Link Mirror Sources', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
            IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _queryCtrl,
                decoration: const InputDecoration(hintText: 'Search alternate title across manga sites…', isDense: true),
                onSubmitted: (_) => _runSearch(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _runSearch, child: const Text('Search')),
          ]),
        ),
        const Divider(height: 1),
        Expanded(
          child: ValueListenableBuilder<int>(
            valueListenable: MergedMangaLinks.revision,
            builder: (_, _, _) {
              final linkedIds = {for (final l in MergedMangaLinks.linksFor(widget.canonical.id)) l.id};
              return FutureBuilder<List<Manga>>(
                future: _searchFuture,
                builder: (_, snap) {
                  if (snap.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator(strokeWidth: 2));
                  }
                  final items = snap.data ?? const [];
                  if (items.isEmpty) {
                    return Center(child: Text('No mirror matches found across active sites.', style: TextStyle(color: VesperColors.textDim)));
                  }
                  return ListView.builder(
                    controller: sc,
                    itemCount: items.length,
                    itemBuilder: (_, i) {
                      final m = items[i];
                      final linked = linkedIds.contains(m.id);
                      final exact = titlesMatch(m.title, widget.canonical.title);
                      return ListTile(
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: SizedBox(
                            width: 40,
                            height: 56,
                            child: NetImage(url: m.coverNormal ?? m.coverSmall ?? '', fallback: Icons.menu_book_rounded),
                          ),
                        ),
                        title: Text(m.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${mangaSourceName(m)}${exact ? ' · Exact match' : ''}'),
                        trailing: FilledButton.tonalIcon(
                          icon: Icon(linked ? Icons.link_off_rounded : Icons.add_link_rounded, size: 18),
                          label: Text(linked ? 'Unlink' : 'Link'),
                          onPressed: () => widget.onToggleMirror(m),
                        ),
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}
