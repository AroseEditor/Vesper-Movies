import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/downloads/downloads.dart';
import '../../data/manga/manga_downloads.dart';
import '../../data/manga/manga_library.dart';
import '../../models/manga/manga.dart';
import '../../models/manga/manga_chapter.dart';
import '../../widgets/common.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import '../../widgets/ambient.dart';

class MangaDownloadPage extends StatefulWidget {
  const MangaDownloadPage({super.key, required this.manga, required this.chapters});
  final Manga manga;

  final List<MangaChapter> chapters;

  @override
  State<MangaDownloadPage> createState() => _MangaDownloadPageState();
}

class _MangaDownloadPageState extends State<MangaDownloadPage> {
  final _scroll = ScrollController();
  final _picked = <String>{};
  bool _newestFirst = true;

  @override
  void initState() {
    super.initState();
    Downloads.instance.initialize();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Map<String, DownloadItem> get _there => {
        for (final d in Downloads.instance.items)
          if (d.kind == DownloadKind.manga) d.url: d,
      };

  Future<void> _download(List<MangaChapter> chapters) async {
    if (chapters.isEmpty) {
      showToast(context, const Text('Pick the chapters to download first'), icon: Icons.touch_app_rounded);
      return;
    }
    final added = await downloadChapters(widget.manga, chapters);
    if (!mounted) return;
    showToast(
      context,
      Text(added == 0 ? 'Those chapters are already in Downloads' : 'Downloading $added chapter${added == 1 ? '' : 's'}. They are in Downloads.'),
      icon: Icons.download_rounded,
    );
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);
    return ColoredBox(
      color: Ambient.base(context),
      child: ListenableBuilder(
        listenable: Downloads.instance,
        builder: (context, _) {
          final there = _there;
          final order = widget.chapters;
          final missing = [for (final c in order) if (!there.containsKey(c.id) || there[c.id]!.state == DownloadState.failed) c];
          final picked = [for (final c in order) if (_picked.contains(c.id) && missing.contains(c)) c];
          final saved = order.length - missing.length;
          int indexAt(int i) => _newestFirst ? order.length - 1 - i : i;
          return PageScrollbar(
            controller: _scroll,
            child: CustomScrollView(controller: _scroll, slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, top, right, 18),
                sliver: SliverToBoxAdapter(
                  child: SectionHeader(
                    title: 'Download',
                    subtitle: [widget.manga.title, '${order.length} chapters', if (saved > 0) '$saved already in Downloads'].join(' · '),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 0, right, 16),
                sliver: SliverToBoxAdapter(
                  child: Wrap(spacing: 10, runSpacing: 10, children: [
                    PillButton(
                      primary: true,
                      icon: Icons.download_rounded,
                      label: missing.isEmpty ? 'All downloaded' : (saved == 0 ? 'All ${missing.length} chapters' : 'The other ${missing.length}'),
                      onTap: () => _download(missing),
                    ),
                    PillButton(
                      icon: Icons.checklist_rounded,
                      label: picked.isEmpty ? 'Download picked' : 'Download ${picked.length} picked',
                      onTap: () => _download(picked),
                    ),
                  ]),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 0, right, 14),
                sliver: SliverToBoxAdapter(
                  child: Wrap(spacing: 6, runSpacing: 6, children: [
                    FilterChipPill(label: 'Pick all', selected: missing.isNotEmpty && picked.length == missing.length, onTap: () => setState(() => _picked.addAll([for (final c in missing) c.id]))),
                    FilterChipPill(label: 'Pick none', selected: false, onTap: () => setState(_picked.clear)),
                    const SizedBox(width: 10),
                    FilterChipPill(label: 'Newest first', selected: _newestFirst, onTap: () => setState(() => _newestFirst = true)),
                    FilterChipPill(label: 'Oldest first', selected: !_newestFirst, onTap: () => setState(() => _newestFirst = false)),
                  ]),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 240, mainAxisExtent: 60, mainAxisSpacing: 10, crossAxisSpacing: 10),
                  itemCount: order.length,
                  itemBuilder: (context, i) {
                    final c = order[indexAt(i)];
                    final d = there[c.id];
                    return _PickTile(
                      chapter: c,
                      picked: _picked.contains(c.id),
                      saved: d == null || d.state == DownloadState.failed ? null : d,
                      onTap: () => setState(() => _picked.contains(c.id) ? _picked.remove(c.id) : _picked.add(c.id)),
                    );
                  },
                ),
              ),
              SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
            ]),
          );
        },
      ),
    );
  }
}

class _PickTile extends StatelessWidget {
  const _PickTile({required this.chapter, required this.picked, required this.saved, required this.onTap});
  final MangaChapter chapter;
  final bool picked;

  final DownloadItem? saved;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final d = saved;
    final note = d == null
        ? chapter.subtitle
        : switch (d.state) {
            DownloadState.done => 'Downloaded',
            DownloadState.paused => 'Paused in Downloads',
            _ => 'Downloading',
          };
    return OutlineCard(
      label: '${chapter.label}${d != null ? ', $note' : picked ? ', picked' : ''}',
      radius: 10,
      onTap: d == null ? onTap : () {},
      builder: (hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        color: picked && d == null ? VesperColors.accent.withValues(alpha: .16) : (hovered ? VesperColors.surfaceHi : VesperColors.bg),
        padding: const EdgeInsets.only(left: 13, right: 12),
        child: Row(children: [
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(chapter.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: d != null ? VesperColors.textFaint : VesperColors.text)),
              if (note != null) ...[
                const SizedBox(height: 2),
                Text(note, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: d != null ? VesperColors.accent : VesperColors.textFaint)),
              ],
            ]),
          ),
          Icon(
            d != null
                ? (d.state == DownloadState.done ? Icons.download_done_rounded : Icons.downloading_rounded)
                : picked
                ? Icons.check_circle_rounded
                : Icons.radio_button_unchecked_rounded,
            size: 20,
            color: d != null || picked ? VesperColors.accent : VesperColors.textFaint,
          ),
        ]),
      ),
    );
  }
}
