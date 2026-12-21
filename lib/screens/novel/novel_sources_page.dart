import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/novel/novel_library.dart';
import '../../data/novel/novel_plugins.dart';
import '../../data/sources/plugins/js_plugins.dart' show PluginRepos;
import '../../dpad/dpad_traversal.dart' show DpadRail;
import '../../widgets/common.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'novels_page.dart';
import '../../widgets/ambient.dart';

void openNovelSources(BuildContext context) => Navigator.of(context).push(ShellRoute(child: const NovelSourcesPage()));

class NovelSourcesPage extends StatefulWidget {
  const NovelSourcesPage({super.key});

  @override
  State<NovelSourcesPage> createState() => _NovelSourcesPageState();
}

class _NovelSourcesPageState extends State<NovelSourcesPage> {
  final _scroll = ScrollController();
  final _find = TextEditingController();
  final _repo = TextEditingController();
  List<NovelSource> _sources = const [];
  bool _loading = true;
  bool _installing = false;
  String? _repoError;
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _find.addListener(() {
      final t = _find.text.trim().toLowerCase();
      if (t != _filter) setState(() => _filter = t);
    });
    _refresh();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _find.dispose();
    _repo.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final list = await NovelPlugins.sources();
    if (!mounted) return;
    setState(() {
      _sources = list;
      _loading = false;
    });
  }

  Future<void> _installRepo([String? link]) async {
    final url = (link ?? _repo.text).trim();
    if (url.isEmpty || _installing) return;
    setState(() {
      _installing = true;
      _repoError = null;
    });
    try {
      await NovelPlugins.addRepo(url);
      if (link == null) _repo.clear();
      await _refresh();
    } catch (e) {
      if (mounted) setState(() => _repoError = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final phone = Layout.isPhone(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);

    return ColoredBox(
      color: Ambient.base(context),
      child: Stack(children: [
        const Positioned(top: -220, right: -160, child: PageGlow()),
        ListenableBuilder(
          listenable: NovelSourcesPrefs.changes,
          builder: (context, _) {
            final pinned = NovelSourcesPrefs.pinned.value;
            final lang = NovelSourcesPrefs.selectedLang.value;
            final langs = <String>{for (final s in _sources) if (s.lang.trim().isNotEmpty) s.lang.trim()}.toList()..sort();
            final picked = langs.contains(lang) ? lang : 'All';
            final shown = [
              for (final s in _sources)
                if ((picked == 'All' || s.lang.trim() == picked) &&
                    (_filter.isEmpty || '${s.name} ${s.lang} ${s.site} ${s.pluginId}'.toLowerCase().contains(_filter)))
                  s,
            ]..sort((a, b) {
                final ap = pinned.contains(a.key), bp = pinned.contains(b.key);
                if (ap != bp) return ap ? -1 : 1;
                return a.name.toLowerCase().compareTo(b.name.toLowerCase());
              });
            return PageScrollbar(
              controller: _scroll,
              child: CustomScrollView(controller: _scroll, slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, top, right, 18),
                  sliver: SliverToBoxAdapter(
                    child: SectionHeader(
                      title: 'Sources',
                      subtitle: _loading
                          ? 'Novel plugins'
                          : '${_sources.length} novel ${_sources.length == 1 ? 'plugin' : 'plugins'}. Pin one to give it a slider on the Novels tab.',
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 0, right, 18),
                  sliver: SliverToBoxAdapter(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 820),
                        child: _RepoCard(
                          controller: _repo,
                          installing: _installing,
                          error: _repoError,
                          onAdd: _installRepo,
                          onLnReader: _loading || NovelPlugins.hasLnReader(_sources) ? null : () => _installRepo(NovelPlugins.lnReaderRepo),
                        ),
                      ),
                    ),
                  ),
                ),
                if (_sources.isNotEmpty) ...[
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(inset, 0, right, 14),
                    sliver: SliverToBoxAdapter(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 620),
                          child: VesperSearchField(controller: _find, hint: 'Find a source'),
                        ),
                      ),
                    ),
                  ),
                  if (langs.length > 1)
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 34,
                        child: DpadRail(
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            padding: EdgeInsets.only(left: inset, right: right),
                            children: [
                              for (final (i, l) in ['All', ...langs].indexed) ...[
                                if (i > 0) const SizedBox(width: 8),
                                FilterChipPill(
                                  label: l == 'All' ? 'All languages' : l,
                                  selected: picked == l,
                                  onTap: () => unawaited(NovelSourcesPrefs.setLang(l)),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 18)),
                ],
                if (_loading)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(36),
                      child: Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: VesperColors.accent))),
                    ),
                  )
                else if (_sources.isEmpty)
                  const SliverToBoxAdapter(
                    child: EmptyState(
                      icon: Icons.extension_rounded,
                      title: 'No novel plugins yet',
                      body: "Add LNReader's plugins above in one press, or paste the link of another novel plugin repository (an LNReader plugins.min.json or a repo.json) and press Add.",
                    ),
                  )
                else if (shown.isEmpty)
                  const SliverToBoxAdapter(
                    child: EmptyState(icon: Icons.search_off_rounded, title: 'No source by that name', body: 'Try another name or language.'),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
                    sliver: SliverList.separated(
                      itemCount: shown.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, i) => _SourceRow(source: shown[i], pinned: pinned.contains(shown[i].key)),
                    ),
                  ),
                SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
              ]),
            );
          },
        ),
      ]),
    );
  }
}

class _RepoCard extends StatelessWidget {
  const _RepoCard({required this.controller, required this.installing, required this.error, required this.onAdd, this.onLnReader});
  final TextEditingController controller;
  final bool installing;
  final String? error;
  final VoidCallback onAdd;

  final VoidCallback? onLnReader;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
    decoration: BoxDecoration(
      color: VesperColors.surface,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Add a plugin repository', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
      const SizedBox(height: 3),
      Text('Its plugins become sources here. Each one is fetched when you first open it.', style: TextStyle(fontSize: 12.5, color: VesperColors.textDim)),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: TextField(
            controller: controller,
            enabled: !installing,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            cursorColor: VesperColors.accent,
            style: const TextStyle(fontSize: 13.5),
            onSubmitted: (_) => onAdd(),
            decoration: InputDecoration(
              hintText: 'https://…/plugins.min.json',
              hintStyle: TextStyle(color: VesperColors.textFaint, fontSize: 13.5),
              isDense: true,
              filled: true,
              fillColor: VesperColors.ink.withValues(alpha: .05),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
            ),
          ),
        ),
        const SizedBox(width: 10),
        PillButton(label: installing ? 'Adding…' : 'Add', icon: Icons.add_rounded, primary: true, onTap: installing ? () {} : onAdd),
      ]),
      if (onLnReader != null && !installing) ...[
        const SizedBox(height: 12),
        Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          PillButton(label: "Add LNReader's plugins", icon: Icons.auto_stories_rounded, onTap: onLnReader),
          Text('About 390 novel sites, in many languages', style: TextStyle(fontSize: 12.5, color: VesperColors.textDim)),
        ]),
      ],
      if (installing)
        ValueListenableBuilder(
          valueListenable: PluginRepos.installing,
          builder: (_, prog, _) => Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              prog == null || prog.total == 0 ? 'Fetching the repository…' : 'Fetching plugins (${prog.done} of ${prog.total})…',
              style: TextStyle(fontSize: 12.5, color: VesperColors.textDim),
            ),
          ),
        ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(error!, style: TextStyle(fontSize: 12.5, color: VesperColors.alert)),
        ),
    ]),
  );
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({required this.source, required this.pinned});
  final NovelSource source;
  final bool pinned;

  @override
  Widget build(BuildContext context) {
    final host = Uri.tryParse(source.site)?.host ?? '';
    final about = [
      if (source.lang.trim().isNotEmpty) source.lang.trim(),
      if (host.isNotEmpty) host,
      if (source.version.isNotEmpty) 'v${source.version}',
    ].join(' · ');
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 820),
      child: Row(children: [
        Expanded(
          child: Pressable(
            onTap: () => Navigator.of(context).push(ShellRoute(child: NovelsPage(source: source))),
            focusRadius: 12,
            builder: (context, hovered, pressed) => AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: hovered ? VesperColors.surfaceHi : VesperColors.surface,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox.square(
                    dimension: 34,
                    child: source.iconUrl.isEmpty
                        ? ColoredBox(color: VesperColors.ink.withValues(alpha: .06), child: Icon(Icons.auto_stories_rounded, size: 18, color: VesperColors.textDim))
                        : NetImage(url: source.iconUrl, fallback: Icons.auto_stories_rounded, decodeWidth: 96),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(source.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    if (about.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(about, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VesperColors.textDim)),
                    ],
                  ]),
                ),
                Icon(Icons.chevron_right_rounded, color: VesperColors.textFaint),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Pressable(
          onTap: () => NovelSourcesPrefs.togglePin(source.key),
          tooltip: pinned ? 'Unpin' : 'Give it a slider on the Novels tab',
          focusRadius: 22,
          builder: (context, hovered, pressed) => Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(shape: BoxShape.circle, color: hovered ? VesperColors.surfaceHi : Colors.transparent),
            child: Icon(pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined, size: 20, color: pinned ? VesperColors.accent : VesperColors.textDim),
          ),
        ),
      ]),
    );
  }
}
