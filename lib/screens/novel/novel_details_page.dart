import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/nav.dart' show ShellRoute;
import '../../core/theme.dart';
import '../../data/merge/cross_source_merge.dart';
import '../../data/novel/novel_library.dart';
import '../../data/novel/novel_plugins.dart';
import '../../data/translation/translation_service.dart';
import '../../dpad/dpad_traversal.dart' show DpadRail, DpadStart;
import '../../models/novel/novel.dart';
import '../../widgets/common.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'novel_reader_page.dart';
import '../../widgets/ambient.dart';
import '../../core/look.dart';

class NovelDetailsPage extends StatefulWidget {
  const NovelDetailsPage({
    super.key,
    required this.novel,
    this.heroTag,
    this.initialMirrors = const [],
  });

  final Novel novel;
  final String? heroTag;

  final List<Novel> initialMirrors;

  @override
  State<NovelDetailsPage> createState() => _NovelDetailsPageState();
}

class _NovelDetailsPageState extends State<NovelDetailsPage> {
  final _scroll = ScrollController();
  final _filter = TextEditingController();
  late Novel _canonical = widget.novel;
  late Novel _active = widget.novel;
  NovelSource? _source;
  List<NovelChapter> _chapters = const [];
  NovelProgress? _progress;
  int _loadedPage = 1;
  int? _totalPages;
  bool _loading = true;
  bool _loadingMore = false;
  bool _newestFirst = false;
  bool _synopsisOpen = false;
  String _chapterQuery = '';
  String? _error;
  String? _translatedSummary;
  bool _translating = false;

  @override
  void initState() {
    super.initState();
    NovelHistory.revision.addListener(_onHistoryChanged);
    _filter.addListener(() {
      final q = _filter.text.trim().toLowerCase();
      if (q != _chapterQuery && mounted) setState(() => _chapterQuery = q);
    });
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 700) _loadNextChaptersPage();
    });
    if (widget.initialMirrors.isNotEmpty) {
      unawaited(MergedNovelLinks.mergeAutoMirrors(_canonical.id, widget.initialMirrors));
    }
    _load();
  }

  @override
  void dispose() {
    NovelHistory.revision.removeListener(_onHistoryChanged);
    _scroll.dispose();
    _filter.dispose();
    super.dispose();
  }

  void _onHistoryChanged() {
    unawaited(NovelHistory.forNovel(_canonical).then((p) {
      if (mounted) setState(() => _progress = p);
    }));
  }

  Future<void> _toggleTranslate() async {
    if (_translatedSummary != null) {
      setState(() => _translatedSummary = null);
      return;
    }
    if (_translating || _active.summary.isEmpty) return;
    setState(() => _translating = true);
    try {
      final res = await AiTranslationService.instance.translateQuick(_active.summary);
      if (mounted) setState(() => _translatedSummary = res);
    } catch (e) {
      if (mounted) showToast(context, Text('Translation failed: $e'), icon: Icons.error_outline_rounded);
    } finally {
      if (mounted) setState(() => _translating = false);
    }
  }

  Future<void> _load({bool allowAutoFallback = true}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final src = await NovelPlugins.sourceFor(_active);
      if (src == null) throw StateError('The plugin for ${_active.sourceName.isEmpty ? 'this novel' : _active.sourceName} is not installed.');
      final results = await Future.wait([NovelPlugins.details(src, _active), NovelHistory.forNovel(_canonical)]);
      if (!mounted) return;
      _apply(src, results[0] as NovelDetails, results[1] as NovelProgress?);
    } catch (e) {
      if (!mounted) return;
      if (allowAutoFallback && _active.id == _canonical.id) {
        for (final m in MergedNovelLinks.linksFor(_canonical.id)) {
          try {
            final src = await NovelPlugins.sourceFor(m);
            if (src == null) continue;
            final details = await NovelPlugins.details(src, m);
            final prog = await NovelHistory.forNovel(_canonical);
            if (!mounted) return;
            _apply(src, details, prog);
            return;
          } catch (_) {}
        }
      }
      if (!mounted) return;
      setState(() {
        _error = '$e'.replaceFirst('Bad state: ', '').replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  void _apply(NovelSource src, NovelDetails details, NovelProgress? prog) {
    if (details.novel.id == _canonical.id) {
      _canonical = details.novel;
      unawaited(NovelFavorites.updateMetadata(details.novel));
    }
    setState(() {
      _source = src;
      _active = details.novel;
      _chapters = details.chapters;
      _totalPages = details.totalPages;
      _progress = prog;
      _loadedPage = 1;
      _loading = false;
      _error = null;
    });
  }

  void _switchSource(Novel target) {
    if (target.id == _active.id && !_loading && _error == null) return;
    setState(() {
      _active = target;
      _translatedSummary = null;
    });
    _load(allowAutoFallback: false);
  }

  Future<void> _loadNextChaptersPage() async {
    final src = _source;
    if (src == null || _loadingMore || _loading) return;
    if (_totalPages == null || _loadedPage >= _totalPages!) return;
    setState(() => _loadingMore = true);
    try {
      final next = _loadedPage + 1;
      final more = await NovelPlugins.chaptersPage(src, _active, next);
      if (!mounted) return;
      final seen = {for (final c in _chapters) c.path};
      setState(() {
        _chapters = [..._chapters, ...more.where((c) => seen.add(c.path))];
        _loadedPage = next;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _openReader(int index, {double fraction = 0.0, double? offset}) async {
    final src = _source;
    if (src == null || _chapters.isEmpty) return;
    await Navigator.of(context, rootNavigator: true).push(
      ShellRoute(
        child: NovelReaderPage(
          novel: _canonical,
          source: src,
          chapters: _chapters,
          initialChapterIndex: index,
          initialScrollFraction: fraction,
          initialScrollOffset: offset,
        ),
      ),
    );
    final prog = await NovelHistory.forNovel(_canonical);
    if (mounted) setState(() => _progress = prog);
  }

  Future<void> _openMirrors() => showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: VesperColors.surfaceHi,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => _MirrorSheet(canonical: _canonical),
  );

  int get _resumeAt => _progress == null || _chapters.isEmpty
      ? 0
      : bestMatchingNovelChapterIndex(_chapters, previousName: _progress!.chapterName, fallbackIndex: _progress!.chapterIndex);

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final cover = _active.cover.isNotEmpty ? _active.cover : _canonical.cover;

    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        Positioned.fill(child: LitBy(art: cover.isEmpty ? null : cover, child: const SizedBox.expand())),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(controller: _scroll, slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset - 8, Layout.topChrome(context) + (phone ? 10 : 22), right, phone ? 8 : 14),
              sliver: SliverToBoxAdapter(child: Align(alignment: Alignment.centerLeft, child: BackLink(onTap: () => Navigator.of(context).maybePop()))),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, 0, right, phone ? 28 : 40),
              sliver: SliverToBoxAdapter(child: phone ? _phoneHero(cover) : _wideHero(cover)),
            ),
            ..._chapterSlivers(inset, right),
            SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
          ]),
        ),
      ]),
    );
  }

  Widget _cover(String url, double w) => Container(
    width: w,
    height: w * 1.5,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(14),
      color: VesperColors.surface,
    ),
    clipBehavior: Clip.antiAlias,
    child: Hero(
      tag: widget.heroTag ?? 'novel/details/${_canonical.id}',
      child: NetImage(url: url, fallback: Icons.auto_stories_rounded),
    ),
  );

  Widget _wideHero(String cover) => Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
    _cover(cover, (MediaQuery.sizeOf(context).width * .13).clamp(180.0, 250.0)),
    const SizedBox(width: 36),
    Expanded(child: _info()),
  ]);

  Widget _phoneHero(String cover) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Center(child: _cover(cover, 160)),
    const SizedBox(height: 22),
    _info(),
  ]);

  Widget _info() {
    final phone = Layout.isPhone(context);
    final n = _active;
    final meta = [n.sourceName, n.status].where((s) => s.trim().isNotEmpty).toList();
    final synopsis = (_translatedSummary ?? n.summary).trim();
    return FadeSlideIn(
      offset: 14,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          n.title,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: Look.display(phone ? 34 : 50),
        ),
        const SizedBox(height: 10),
        Text.rich(
          TextSpan(children: [
            if (n.author.isNotEmpty) TextSpan(text: n.author, style: TextStyle(color: VesperColors.text, fontWeight: FontWeight.w600)),
            for (final (i, x) in meta.indexed) TextSpan(text: i == 0 && n.author.isEmpty ? x : '  ·  $x'),
          ]),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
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
                child: Text(
                  synopsis,
                  maxLines: _synopsisOpen ? null : 4,
                  overflow: _synopsisOpen ? null : TextOverflow.ellipsis,
                  style: TextStyle(color: VesperColors.textSoft, fontSize: 14, height: 1.6),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          _TextLink(
            icon: Icons.translate_rounded,
            label: _translating ? 'Translating…' : (_translatedSummary != null ? 'Show the original' : 'Translate the synopsis'),
            busy: _translating,
            onTap: _toggleTranslate,
          ),
        ],
        if (n.genres.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final g in n.genres.take(12))
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), color: VesperColors.ink.withValues(alpha: .06)),
                child: Text(g, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: VesperColors.textSoft)),
              ),
          ]),
        ],
        const SizedBox(height: 24),
        _actions(),
        _mirrors(),
      ]),
    );
  }

  Widget _actions() {
    final resume = _progress != null && _chapters.isNotEmpty;
    final at = _resumeAt;
    final p = _progress;
    return Wrap(spacing: 10, runSpacing: 10, children: [
      DpadStart(
        child: PillButton(
        primary: true,
        icon: Icons.auto_stories_rounded,
        label: _chapters.isEmpty
            ? (_loading ? 'Loading…' : 'No chapters')
            : resume
            ? 'Continue chapter ${at + 1}'
            : 'Start reading',
        onTap: _chapters.isEmpty ? () {} : () => _openReader(at, fraction: resume ? p!.scrollFraction : 0, offset: resume ? p!.scrollOffset : null),
        ),
      ),
      ValueListenableBuilder<List<Novel>>(
        valueListenable: NovelFavorites.items,
        builder: (context, _, _) {
          final on = NovelFavorites.contains(_canonical);
          return PillButton(
            icon: on ? Icons.check_rounded : Icons.add_rounded,
            label: on ? 'In Favorites' : 'Favorite',
            onTap: () => NovelFavorites.toggle(_canonical),
          );
        },
      ),
      PillButton(icon: Icons.merge_type_rounded, label: 'Find mirrors', onTap: _openMirrors),
    ]);
  }

  Widget _mirrors() => ValueListenableBuilder<int>(
    valueListenable: MergedNovelLinks.revision,
    builder: (context, _, _) {
      final mirrors = MergedNovelLinks.linksFor(_canonical.id);
      if (mirrors.isEmpty) return const SizedBox.shrink();
      final all = [_canonical, ...mirrors];
      return Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Read from', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VesperColors.textSoft)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final s in all)
              FilterChipPill(
                label: s.sourceName.isEmpty ? 'Source' : s.sourceName,
                icon: s.id == _active.id ? Icons.check_rounded : null,
                selected: s.id == _active.id,
                onTap: () => _switchSource(s),
              ),
          ]),
        ]),
      );
    },
  );

  List<Widget> _chapterSlivers(double inset, double right) {
    if (_loading) {
      return [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
          sliver: SliverGrid.builder(
            gridDelegate: _grid,
            itemCount: 18,
            itemBuilder: (_, _) => const Shimmer(child: SkeletonBox(width: double.infinity, height: 60, radius: 10)),
          ),
        ),
      ];
    }
    if (_error != null) {
      return [
        SliverToBoxAdapter(
          child: Column(children: [
            EmptyState(icon: Icons.wifi_off_rounded, title: "Couldn't load the chapters", body: '$_error\nTry again, or read it from another source.'),
            Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
              PillButton(label: 'Try again', icon: Icons.refresh_rounded, onTap: () => _load(allowAutoFallback: false)),
              PillButton(label: 'Find mirrors', icon: Icons.merge_type_rounded, onTap: _openMirrors),
            ]),
          ]),
        ),
      ];
    }
    if (_chapters.isEmpty) {
      return const [SliverToBoxAdapter(child: EmptyState(icon: Icons.menu_book_outlined, title: 'No chapters yet', body: 'Check back later, or read it from another source.'))];
    }
    final current = _progress == null ? null : _resumeAt;
    final order = [for (var i = 0; i < _chapters.length; i++) _newestFirst ? _chapters.length - 1 - i : i];
    final shown = _chapterQuery.isEmpty ? order : [for (final i in order) if (_chapters[i].name.toLowerCase().contains(_chapterQuery)) i];
    final more = _totalPages != null && _loadedPage < _totalPages!;
    return [
      SliverToBoxAdapter(child: ShelfHeader(title: more ? '${_chapters.length}+ chapters' : '${_chapters.length} chapters')),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(inset, 0, right, 14),
        sliver: SliverToBoxAdapter(
          child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            DpadRail(
              child: Wrap(spacing: 6, runSpacing: 6, children: [
                FilterChipPill(label: 'Oldest first', selected: !_newestFirst, onTap: () => setState(() => _newestFirst = false)),
                FilterChipPill(label: 'Newest first', selected: _newestFirst, onTap: () => setState(() => _newestFirst = true)),
              ]),
            ),
            if (_chapters.length > 30)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: VesperSearchField(controller: _filter, hint: 'Find a chapter', height: 40),
              ),
          ]),
        ),
      ),
      if (shown.isEmpty)
        SliverToBoxAdapter(child: EmptyState(icon: Icons.search_off_rounded, title: 'No chapter called "$_chapterQuery"', body: 'Try a number or another word.'))
      else
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
          sliver: SliverGrid.builder(
            gridDelegate: _grid,
            itemCount: shown.length,
            itemBuilder: (context, i) {
              final index = shown[i];
              final here = index == current;
              final p = _progress;
              return _ChapterTile(
                chapter: _chapters[index],
                current: here,
                read: current != null && index < current,
                onTap: () => _openReader(index, fraction: here ? p!.scrollFraction : 0, offset: here ? p!.scrollOffset : null),
              );
            },
          ),
        ),
      if (_loadingMore)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.accent))),
          ),
        ),
    ];
  }

  static const _grid = SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 320,
    mainAxisExtent: 60,
    mainAxisSpacing: 10,
    crossAxisSpacing: 10,
  );
}


class _TextLink extends StatelessWidget {
  const _TextLink({required this.icon, required this.label, required this.onTap, this.busy = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), color: VesperColors.ink.withValues(alpha: hovered ? .1 : 0)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (busy)
          SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.accent))
        else
          Icon(icon, size: 15, color: hovered ? VesperColors.text : VesperColors.textDim),
        const SizedBox(width: 7),
        Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: hovered ? VesperColors.text : VesperColors.textDim)),
      ]),
    ),
  );
}

class _ChapterTile extends StatelessWidget {
  const _ChapterTile({required this.chapter, required this.current, required this.read, required this.onTap});
  final NovelChapter chapter;
  final bool current;
  final bool read;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OutlineCard(
    label: chapter.name,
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
            Text(
              chapter.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: read && !hovered ? VesperColors.textFaint : VesperColors.text),
            ),
            if (current || chapter.releaseTime.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                current ? 'Reading' : chapter.releaseTime,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: current ? VesperColors.accent : VesperColors.textFaint),
              ),
            ],
          ]),
        ),
        if (read) Padding(padding: const EdgeInsets.only(right: 12), child: Icon(Icons.check_rounded, size: 16, color: VesperColors.textFaint)),
      ]),
    ),
  );
}

class _MirrorSheet extends StatefulWidget {
  const _MirrorSheet({required this.canonical});
  final Novel canonical;

  @override
  State<_MirrorSheet> createState() => _MirrorSheetState();
}

class _MirrorSheetState extends State<_MirrorSheet> {
  late final _query = TextEditingController(text: widget.canonical.title);
  late Future<List<Novel>> _search = MergedNovelLinks.searchCandidates(widget.canonical, query: _query.text);

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _run([String? _]) => setState(() => _search = MergedNovelLinks.searchCandidates(widget.canonical, query: _query.text));

  Future<void> _toggle(Novel n) async {
    final id = widget.canonical.id;
    if (MergedNovelLinks.linksFor(id).any((e) => e.id == n.id)) {
      await MergedNovelLinks.removeLink(id, n.id);
    } else {
      await MergedNovelLinks.addLink(id, n);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pad = Layout.isPhone(context) ? 18.0 : 26.0;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .82),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 18, pad, 4),
            child: const Text('Find mirrors', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, 12),
            child: Text(
              'The same novel on your other sources. A linked one is offered under "Read from", and tried when this one fails.',
              style: TextStyle(fontSize: 12.5, color: VesperColors.textDim),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, 12),
            child: VesperSearchField(controller: _query, hint: 'Another title to look for', onSubmit: _run, height: 44),
          ),
          Divider(height: 1, color: VesperColors.stroke),
          Flexible(
            child: ValueListenableBuilder<int>(
              valueListenable: MergedNovelLinks.revision,
              builder: (context, _, _) {
                final linked = {for (final l in MergedNovelLinks.linksFor(widget.canonical.id)) l.id};
                return FutureBuilder<List<Novel>>(
                  future: _search,
                  builder: (context, snap) {
                    if (snap.connectionState != ConnectionState.done) {
                      return Padding(
                        padding: const EdgeInsets.all(36),
                        child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.accent))),
                      );
                    }
                    final items = [for (final n in snap.data ?? const <Novel>[]) if (n.id != widget.canonical.id) n];
                    if (items.isEmpty) {
                      return const EmptyState(icon: Icons.search_off_rounded, title: 'No match on your other sources', body: 'Try the title as another site writes it.');
                    }
                    return ListView.separated(
                      shrinkWrap: true,
                      padding: EdgeInsets.fromLTRB(pad, 12, pad, 18),
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, i) => _MirrorRow(
                        novel: items[i],
                        linked: linked.contains(items[i].id),
                        exact: titlesMatch(items[i].title, widget.canonical.title),
                        onTap: () => _toggle(items[i]),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}

class _MirrorRow extends StatelessWidget {
  const _MirrorRow({required this.novel, required this.linked, required this.exact, required this.onTap});
  final Novel novel;
  final bool linked, exact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    focusRadius: 12,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: hovered ? VesperColors.surfaceHi : VesperColors.ink.withValues(alpha: .03),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(width: 38, height: 54, child: NetImage(url: novel.cover, fallback: Icons.auto_stories_rounded, decodeWidth: 114)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(novel.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(
              exact ? '${novel.sourceName} · same title' : novel.sourceName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: VesperColors.textDim),
            ),
          ]),
        ),
        const SizedBox(width: 10),
        Icon(linked ? Icons.link_rounded : Icons.add_link_rounded, size: 18, color: linked ? VesperColors.accent : VesperColors.textDim),
        const SizedBox(width: 6),
        Text(
          linked ? 'Linked' : 'Link',
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: linked ? VesperColors.accent : VesperColors.textDim),
        ),
        const SizedBox(width: 6),
      ]),
    ),
  );
}
