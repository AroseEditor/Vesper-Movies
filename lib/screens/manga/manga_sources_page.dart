import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/manga/sites/manga_site.dart';
import '../../data/manga/sites/site_list.dart';
import '../../widgets/common.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'manga_page.dart';
import '../../widgets/ambient.dart';

String languageName(String code) => switch (code.split('-').first) {
      'en' => 'English',
      'es' => 'Spanish',
      'pt' => 'Portuguese',
      'fr' => 'French',
      'tr' => 'Turkish',
      'id' => 'Indonesian',
      'ar' => 'Arabic',
      'th' => 'Thai',
      'it' => 'Italian',
      'vi' => 'Vietnamese',
      'ru' => 'Russian',
      'ja' => 'Japanese',
      'de' => 'German',
      'pl' => 'Polish',
      'he' => 'Hebrew',
      'ko' => 'Korean',
      'zh' => 'Chinese',
      'el' => 'Greek',
      _ => code,
    };

class MangaSourcesPage extends StatefulWidget {
  const MangaSourcesPage({super.key});

  @override
  State<MangaSourcesPage> createState() => _MangaSourcesPageState();
}

class _MangaSourcesPageState extends State<MangaSourcesPage> {
  final _scroll = ScrollController();
  final _text = TextEditingController();
  String _find = '';
  String? _lang;

  @override
  void initState() {
    super.initState();
    MangaSites.load();
    _text.addListener(() {
      final t = _text.text.trim().toLowerCase();
      if (t != _find) setState(() => _find = t);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _text.dispose();
    super.dispose();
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
        ValueListenableBuilder<bool>(
          valueListenable: MangaSites.adult,
          builder: (context, adult, _) => ValueListenableBuilder<List<String>>(
            valueListenable: MangaSites.pinned,
            builder: (context, pinned, _) {
              final activeSites = MangaSites.active;
              final shown = [
                for (final s in activeSites)
                  if ((adult || !s.nsfw) && (_lang == null || s.lang.split('-').first == _lang) && (_find.isEmpty || s.name.toLowerCase().contains(_find) || s.id.contains(_find))) s,
              ];
              final at = {for (final (i, s) in shown.indexed) s.id: i};
              int rank(MangaSite s) => pinned.contains(s.id) ? pinned.indexOf(s.id) : (1 << 20) + at[s.id]!;
              shown.sort((a, b) => rank(a) - rank(b));
              final langs = <String>[];
              for (final l in activeSites.map((s) => s.lang)) {
                final short = l.split('-').first;
                if (!langs.contains(short) && activeSites.any((s) => s.lang.split('-').first == short && (adult || !s.nsfw))) langs.add(short);
              }
              return PageScrollbar(
                controller: _scroll,
                child: CustomScrollView(controller: _scroll, slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(inset, top, right, 18),
                    sliver: SliverToBoxAdapter(
                      child: SectionHeader(title: 'Sources', subtitle: '${activeSites.where((s) => adult || !s.nsfw).length} manga sites, each a slider on the Manga page. Pin one to put it first.'),
                    ),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(inset, 0, right, 14),
                    sliver: SliverToBoxAdapter(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 620),
                          child: VesperSearchField(controller: _text, hint: 'Find a site'),
                        ),
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: 34,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsets.only(left: inset, right: right),
                        children: [
                          for (final (i, l) in [null, ...langs].indexed) ...[
                            if (i > 0) const SizedBox(width: 8),
                            FilterChipPill(label: l == null ? 'All languages' : languageName(l), selected: _lang == l, onTap: () => setState(() => _lang = l)),
                          ],
                          const SizedBox(width: 16),
                          FilterChipPill(label: '18+', icon: adult ? Icons.check_rounded : null, selected: adult, onTap: () => MangaSites.setAdult(!adult)),
                        ],
                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 18)),
                  if (shown.isEmpty)
                    const SliverToBoxAdapter(child: EmptyState(icon: Icons.search_off_rounded, title: 'No site by that name', body: 'Try another name or language.'))
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
                      sliver: SliverList.separated(
                        itemCount: shown.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (context, i) => _SiteRow(site: shown[i], pinned: pinned.contains(shown[i].id)),
                      ),
                    ),
                  SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
                ]),
              );
            },
          ),
        ),
      ]),
    );
  }
}

class _SiteRow extends StatelessWidget {
  const _SiteRow({required this.site, required this.pinned});
  final MangaSite site;
  final bool pinned;

  @override
  Widget build(BuildContext context) {
    final about = [languageName(site.lang), site.lists.join(', '), if (!site.searchable) 'no search', if (site.nsfw) '18+'].join(' · ');
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 820),
      child: Row(children: [
        Expanded(
          child: Pressable(
            onTap: () => Navigator.of(context).push(ShellRoute(child: MangaPage(site: site))),
            focusRadius: 12,
            builder: (context, hovered, pressed) => AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: hovered ? VesperColors.surfaceHi : VesperColors.surface,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(children: [
                Icon(Icons.menu_book_rounded, size: 20, color: VesperColors.textDim),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(site.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text('${site.id} · $about', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VesperColors.textDim)),
                  ]),
                ),
                Icon(Icons.chevron_right_rounded, color: VesperColors.textFaint),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Pressable(
          onTap: () => MangaSites.togglePin(site),
          tooltip: pinned ? 'Unpin' : 'Put first on the Manga page',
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

void openMangaSources(BuildContext context) => Navigator.of(context).push(ShellRoute(child: const MangaSourcesPage()));
