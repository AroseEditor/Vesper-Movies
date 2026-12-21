import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/layout.dart';
import '../../core/platform/tizen_tv.dart';
import '../../core/theme.dart';
import '../../core/nav.dart';
import '../../data/downloads/downloads.dart';
import '../../data/manga/manga_downloads.dart';
import '../../data/manga/manga_library.dart' show ChapterLabel;
import '../../data/music/music_downloads.dart';
import '../../data/music/music_player.dart';
import '../../data/playback/outside_play.dart';
import '../../data/playback/stream_proxy.dart';
import '../../data/subtitles/subtitles.dart' as sub;
import '../../widgets/common.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import '../../widgets/dialogs/torrent_file_dialog.dart' show bytesLabel;
import '../manga/manga_reader_page.dart' show openReader;
import '../music/music_detail_pages.dart' show openMusicPlayer;
import '../search/open_link.dart';
import '../../widgets/ambient.dart';

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  final _scroll = ScrollController();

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

  Future<void> _play(DownloadItem d) async {
    final exists = d.isFolder ? await File('${d.path}${Platform.pathSeparator}index.m3u8').exists() : await File(d.path).exists();
    if (!exists) {
      if (mounted) {
        showToast(context, const Text('Downloaded file is missing from this device', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      }
      return;
    }
    if (d.kind == DownloadKind.music) {
      final track = MusicDownloads.trackOf(d);
      await MusicPlayer.instance.playQueue([track]);
      if (mounted) await openMusicPlayer(context);
      return;
    }
    final String url;
    if (d.isFolder) {
      url = '${await StreamProxy.instance.serveFolder(d.path)}/index.m3u8';
    } else {
      url = d.path;
    }
    if (!mounted) return;
    final at = Duration(milliseconds: d.positionMs);
    final resume = d.positionMs > 5000 && (d.durationMs == 0 || d.positionMs < d.durationMs * .95) ? at : null;
    await playDirect(
      context,
      DirectPlayback(
        title: [d.title, if (d.detail.isNotEmpty) d.detail.split(' · ').first].join(' · '),
        url: url,
        hls: d.isFolder,
        label: 'Downloaded',
        note: 'On this device',
        resumeAt: resume,
        downloadable: false,
        subtitles: [
          for (final (i, s) in d.subtitles.indexed)
            if (s['path'] != null && File(s['path']!).existsSync())
              sub.subtitleTrack('download-$i', 'Downloaded', s['lang'] ?? 'en', Uri.file(s['path']!).toString(), format: s['path']!.split('.').last),
        ],
        lookup: d.subtitleLookup,
        poster: d.poster,
        onProgress: (p, dur) => Downloads.instance.remember(d, p, dur),
      ),
    );
  }

  Future<void> _reveal(String path, {required bool folder}) async {
    final dir = folder ? path : File(path).parent.path;
    var ok = false;
    try {
      if (Platform.isWindows) {
        await Process.start('explorer.exe', folder ? [path] : ['/select,', path]);
        ok = true;
      } else if (Platform.isMacOS || Platform.isLinux) {
        ok = await launchUrl(Uri.directory(dir));
      }
    } catch (_) {}
    if (ok || !mounted) return;
    await showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: VesperColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: const Text('Where it is', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: SizedBox(width: 380, child: SelectableText(path, style: TextStyle(color: VesperColors.textDim, height: 1.45, fontSize: 13))),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: path));
              Navigator.pop(ctx);
            },
            child: const Text('Copy'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Future<void> _removeSeries(List<DownloadItem> chapters) async {
    final title = seriesOf(chapters.first).title;
    final ok = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: VesperColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: const Text('Delete these chapters?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 380,
          child: Text('The ${chapters.length} chapter${chapters.length == 1 ? '' : 's'} of $title in Downloads ${chapters.length == 1 ? 'is' : 'are'} deleted from this device.', style: TextStyle(color: VesperColors.textDim, height: 1.45)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep them')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFFF4D4F), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    for (final d in chapters) {
      await Downloads.instance.remove(d);
    }
  }

  Future<void> _remove(DownloadItem d) async {
    final done = d.state == DownloadState.done;
    final ok = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: VesperColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        title: Text(done ? 'Delete this download?' : 'Stop and remove this download?', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 380,
          child: Text(
            done ? '${d.title} is deleted from this device.' : "What's been downloaded of ${d.title} so far is deleted.",
            style: TextStyle(color: VesperColors.textDim, height: 1.45),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep it')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFFF4D4F), foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(done ? 'Delete' : 'Remove', style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok == true) await Downloads.instance.remove(d);
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final side = phone ? 16.0 : Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.windowChrome(context) + (phone ? 12 : 24);
    final desktop = (Platform.isWindows || Platform.isMacOS || Platform.isLinux) && !LinuxTv.isTv;

    return ColoredBox(
      color: Ambient.base(context),
      child: ListenableBuilder(
        listenable: Downloads.instance,
        builder: (context, _) {
          final all = Downloads.instance.items;
          final coming = all.where((d) => d.state == DownloadState.running || d.state == DownloadState.queued).length;
          final done = all.where((d) => d.state == DownloadState.done).length;
          final series = savedSeries();
          final rows = <Object>[];
          final shown = <String>{};
          for (final d in all) {
            if (d.kind != DownloadKind.manga) {
              rows.add(d);
              continue;
            }
            final key = series.entries.firstWhere((e) => e.value.contains(d)).key;
            if (shown.add(key)) rows.add(series[key]!);
          }
          return PageScrollbar(
            controller: _scroll,
            child: CustomScrollView(
              controller: _scroll,
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(side, top, right, 0),
                  sliver: SliverToBoxAdapter(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1080),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Downloads', style: TextStyle(fontSize: phone ? 26 : 34, fontWeight: FontWeight.w900, letterSpacing: -.8)),
                                  const SizedBox(height: 6),
                                  Text(
                                    all.isEmpty
                                        ? 'What you download from the player shows up here'
                                        : [
                                            if (done > 0) '$done ready',
                                            if (coming > 0) '$coming downloading',
                                            if (all.length - done - coming > 0) '${all.length - done - coming} stopped',
                                          ].join('  ·  '),
                                    style: TextStyle(fontSize: phone ? 12.5 : 14, color: VesperColors.textDim, fontWeight: FontWeight.w500),
                                  ),
                                ],
                              ),
                            ),
                            if (desktop)
                              _Action(
                                icon: Icons.folder_open_rounded,
                                label: phone ? null : 'Open folder',
                                tooltip: 'Open the downloads folder',
                                onTap: () async => _reveal((await Downloads.instance.root()).path, folder: true),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (all.isEmpty)
                  const SliverToBoxAdapter(
                    child: EmptyState(
                      icon: Icons.download_outlined,
                      title: 'Nothing downloaded yet',
                      body: "While something plays, open the player's More menu and choose Download. For manga, Download is on a series' page.",
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(side, phone ? 18 : 26, right, 0),
                    sliver: SliverList.separated(
                      itemCount: rows.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, i) => Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1080),
                          child: switch (rows[i]) {
                            final DownloadItem d => _DownloadCard(
                              key: ValueKey(d.id),
                              item: d,
                              phone: phone,
                              first: i == 0,
                              onPlay: () => _play(d),
                              onReveal: () => _reveal(d.path, folder: d.isFolder),
                              onRemove: () => _remove(d),
                            ),
                            final List<DownloadItem> chapters => _MangaSeriesCard(
                              key: ValueKey('manga/${seriesOf(chapters.first).id}'),
                              chapters: chapters,
                              phone: phone,
                              first: i == 0,
                              onOpen: () => Navigator.of(context).push(ShellRoute(child: _MangaSavedPage(seriesId: seriesOf(chapters.first).id))),
                              onRemove: () => _removeSeries(chapters),
                            ),
                            _ => const SizedBox.shrink(),
                          },
                        ),
                      ),
                    ),
                  ),
                SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
              ],
            ),
          );
        },
      ),
    );
  }
}

String _clock(int seconds) {
  final h = seconds ~/ 3600, m = (seconds % 3600) ~/ 60, s = seconds % 60;
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}' : '$m:${s.toString().padLeft(2, '0')}';
}

String _left(int seconds) {
  if (seconds < 60) return 'under a minute left';
  if (seconds < 3600) return '${(seconds / 60).round()} min left';
  final h = seconds ~/ 3600, m = ((seconds % 3600) / 60).round();
  return m == 0 ? '$h h left' : '$h h $m min left';
}

class _DownloadCard extends StatelessWidget {
  const _DownloadCard({super.key, required this.item, required this.phone, required this.onPlay, required this.onReveal, required this.onRemove, this.first = false});

  final bool first;
  final DownloadItem item;
  final bool phone;
  final VoidCallback onPlay;
  final VoidCallback onReveal;
  final VoidCallback onRemove;

  String get _status {
    final d = item;
    final got = bytesLabel(d.received), size = bytesLabel(d.expected);
    final pct = d.progress == null ? null : '${(d.progress! * 100).floor()}%';
    return switch (d.state) {
      DownloadState.queued => 'Waiting its turn',
      DownloadState.running => [
        if (got.isEmpty) (d.kind == DownloadKind.torrent ? 'Finding peers…' : 'Starting…') else size.isEmpty ? got : '$got of $size',
        ?pct,
        if (d.speed >= 1024) '${bytesLabel(d.speed.round())}/s' else if (d.kind == DownloadKind.torrent && got.isNotEmpty) 'waiting for peers',
        if (d.secondsLeft case final s?) _left(s),
      ].join('  ·  '),
      DownloadState.paused => ['Paused', ?pct, if (got.isNotEmpty) got].join('  ·  '),
      DownloadState.failed => d.error ?? "It couldn't be downloaded.",
      DownloadState.done => [
        if (bytesLabel(d.total).isNotEmpty) bytesLabel(d.total),
        if (d.positionMs > 5000 && (d.durationMs == 0 || d.positionMs < d.durationMs * .95))
          'stopped at ${_clock(d.positionMs ~/ 1000)}'
        else if (d.kind == DownloadKind.music)
          'Ready to play'
        else
          'Ready to watch',
      ].join('  ·  '),
    };
  }

  @override
  Widget build(BuildContext context) {
    final d = item;
    final done = d.state == DownloadState.done;
    final failed = d.state == DownloadState.failed;
    final live = d.state == DownloadState.running || d.state == DownloadState.queued;
    final mobile = Platform.isAndroid || Platform.isIOS;

    final poster = ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: phone ? 52 : 60,
        height: phone ? 78 : 90,
        child: d.poster == null
            ? ColoredBox(
                color: VesperColors.surfaceHi,
                child: Icon(d.kind == DownloadKind.music ? Icons.music_note_rounded : Icons.movie_outlined, color: VesperColors.textFaint, size: 22),
              )
            : NetImage(url: d.poster!),
      ),
    );

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(d.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: phone ? 14.5 : 16, fontWeight: FontWeight.w800, height: 1.2)),
        if (d.detail.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(d.detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VesperColors.textDim)),
        ],
        const SizedBox(height: 8),
        if (!done) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: d.state == DownloadState.running && d.progress == null ? null : (d.progress ?? 0),
              minHeight: 5,
              backgroundColor: VesperColors.ink.withValues(alpha: .08),
              color: failed ? const Color(0xFFFF6B6B) : (d.state == DownloadState.paused ? VesperColors.textFaint : VesperColors.accent),
            ),
          ),
          const SizedBox(height: 7),
        ],
        Text(
          _status,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            height: 1.35,
            color: failed ? const Color(0xFFFF9C9C) : VesperColors.textDim,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );

    final actions = <Widget>[
      if (done) _Action(icon: Icons.play_arrow_rounded, label: 'Play', primary: true, start: first, onTap: onPlay),
      if (live) _Action(icon: Icons.pause_rounded, label: phone ? null : 'Pause', tooltip: 'Pause', start: first, onTap: () => Downloads.instance.pause(d)),
      if (d.state == DownloadState.paused) _Action(icon: Icons.play_arrow_rounded, label: 'Resume', start: first, onTap: () => Downloads.instance.resume(d)),
      if (failed) _Action(icon: Icons.refresh_rounded, label: 'Try again', start: first, onTap: () => Downloads.instance.resume(d)),
      if (done)
        _Action(
          icon: mobile ? Icons.info_outline_rounded : Icons.folder_open_rounded,
          label: phone ? null : (mobile ? 'Where it is' : 'Open folder'),
          tooltip: mobile ? 'Where it is' : 'Open folder',
          onTap: onReveal,
        ),
      _Action(icon: Icons.delete_outline_rounded, tooltip: done ? 'Delete' : 'Remove', danger: true, onTap: onRemove),
    ];

    return Container(
      padding: EdgeInsets.all(phone ? 12 : 14),
      decoration: BoxDecoration(
        color: VesperColors.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: phone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [poster, const SizedBox(width: 12), Expanded(child: text)]),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.end, children: actions),
              ],
            )
          : Row(
              children: [
                poster,
                const SizedBox(width: 16),
                Expanded(child: text),
                const SizedBox(width: 16),
                Wrap(spacing: 8, children: actions),
              ],
            ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, this.label, this.tooltip, required this.onTap, this.primary = false, this.danger = false, this.start = false});
  final IconData icon;
  final String? label;
  final String? tooltip;
  final VoidCallback onTap;
  final bool primary;
  final bool danger;

  final bool start;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tooltip ?? label,
    onTap: onTap,
    autofocus: start,
    builder: (context, hovered, pressed) {
      final fg = primary ? Colors.black : (danger && hovered ? const Color(0xFFFF8A8C) : VesperColors.text);
      return AnimatedScale(
        scale: pressed ? .96 : 1,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          height: 38,
          padding: EdgeInsets.symmetric(horizontal: label == null ? 10 : 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            color: primary
                ? (hovered ? Colors.white : const Color(0xFFF1F1F5))
                : danger && hovered
                ? const Color(0xFFFF4D4F).withValues(alpha: .16)
                : VesperColors.ink.withValues(alpha: hovered ? .14 : .07),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: fg),
              if (label != null) ...[
                const SizedBox(width: 7),
                Text(label!, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: fg)),
              ],
            ],
          ),
        ),
      );
    },
  );
}

class _MangaSeriesCard extends StatelessWidget {
  const _MangaSeriesCard({super.key, required this.chapters, required this.phone, required this.onOpen, required this.onRemove, this.first = false});
  final List<DownloadItem> chapters;
  final bool phone;
  final bool first;
  final VoidCallback onOpen;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final m = seriesOf(chapters.first);
    final done = chapters.where((d) => d.state == DownloadState.done).length;
    final coming = chapters.where((d) => d.state == DownloadState.running || d.state == DownloadState.queued).toList();
    final stopped = chapters.where((d) => d.state == DownloadState.paused || d.state == DownloadState.failed).toList();
    final pages = chapters.fold<int>(0, (n, d) => n + d.parts), pagesDone = chapters.fold<int>(0, (n, d) => n + (d.state == DownloadState.done ? d.parts : d.partsDone));
    final status = [
      '${chapters.length} chapter${chapters.length == 1 ? '' : 's'}',
      if (done > 0 && done < chapters.length) '$done ready to read' else if (done == chapters.length) 'ready to read',
      if (coming.isNotEmpty) '${coming.length} downloading',
      if (stopped.isNotEmpty) '${stopped.length} stopped',
    ].join('  ·  ');

    final poster = ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: phone ? 52 : 60,
        height: phone ? 78 : 90,
        child: m.coverNormal == null ? ColoredBox(color: VesperColors.surfaceHi, child: Icon(Icons.menu_book_rounded, color: VesperColors.textFaint, size: 22)) : NetImage(url: m.coverNormal!),
      ),
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(m.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: phone ? 14.5 : 16, fontWeight: FontWeight.w800, height: 1.2)),
        const SizedBox(height: 3),
        Text(['Manga', ?m.type].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VesperColors.textDim)),
        const SizedBox(height: 8),
        if (done < chapters.length) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: pages == 0 ? (coming.isEmpty ? 0 : null) : pagesDone / pages,
              minHeight: 5,
              backgroundColor: VesperColors.ink.withValues(alpha: .08),
              color: coming.isEmpty ? VesperColors.textFaint : VesperColors.accent,
            ),
          ),
          const SizedBox(height: 7),
        ],
        Text(status, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, height: 1.35, color: VesperColors.textDim, fontWeight: FontWeight.w500)),
      ],
    );
    final actions = <Widget>[
      _Action(icon: Icons.auto_stories_rounded, label: 'Chapters', primary: true, start: first, onTap: onOpen),
      if (coming.isNotEmpty)
        _Action(icon: Icons.pause_rounded, label: phone ? null : 'Pause', tooltip: 'Pause them', onTap: () => [for (final d in coming) Downloads.instance.pause(d)])
      else if (stopped.isNotEmpty)
        _Action(icon: Icons.play_arrow_rounded, label: 'Resume', onTap: () => [for (final d in stopped) Downloads.instance.resume(d)]),
      _Action(icon: Icons.delete_outline_rounded, tooltip: 'Delete', danger: true, onTap: onRemove),
    ];
    return Container(
      padding: EdgeInsets.all(phone ? 12 : 14),
      decoration: BoxDecoration(color: VesperColors.surface, borderRadius: BorderRadius.circular(18)),
      child: phone
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [poster, const SizedBox(width: 12), Expanded(child: text)]),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.end, children: actions),
            ])
          : Row(children: [poster, const SizedBox(width: 16), Expanded(child: text), const SizedBox(width: 16), Wrap(spacing: 8, children: actions)]),
    );
  }
}

class _MangaSavedPage extends StatefulWidget {
  const _MangaSavedPage({required this.seriesId});
  final String seriesId;

  @override
  State<_MangaSavedPage> createState() => _MangaSavedPageState();
}

class _MangaSavedPageState extends State<_MangaSavedPage> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _read(List<DownloadItem> chapters, DownloadItem d) {
    final ready = [for (final c in chapters) if (c.state == DownloadState.done) c];
    openReader(context, manga: seriesOf(d), chapters: [for (final c in ready) chapterOf(c)], index: ready.indexOf(d));
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final side = phone ? 16.0 : Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);
    return ColoredBox(
      color: Ambient.base(context),
      child: ListenableBuilder(
        listenable: Downloads.instance,
        builder: (context, _) {
          final chapters = savedSeries()[widget.seriesId] ?? const <DownloadItem>[];
          if (chapters.isEmpty) {
            return Padding(
              padding: EdgeInsets.fromLTRB(side, top, right, 0),
              child: const Align(alignment: Alignment.topLeft, child: SectionHeader(title: 'Downloads', subtitle: 'None of its chapters are here now')),
            );
          }
          final m = seriesOf(chapters.first);
          final ready = chapters.where((d) => d.state == DownloadState.done).length;
          return PageScrollbar(
            controller: _scroll,
            child: CustomScrollView(controller: _scroll, slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(side, top, right, 18),
                sliver: SliverToBoxAdapter(child: SectionHeader(title: m.title, subtitle: '${chapters.length} chapters in Downloads · $ready ready to read')),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(side, 0, right, 0),
                sliver: SliverList.separated(
                  itemCount: chapters.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final d = chapters[i];
                    final c = chapterOf(d);
                    final status = switch (d.state) {
                      DownloadState.done => '${d.parts} pages · ${bytesLabel(d.total)}'.replaceAll(RegExp(r' · $'), ''),
                      DownloadState.queued => 'Waiting its turn',
                      DownloadState.running => d.parts == 0 ? 'Starting…' : '${d.partsDone} of ${d.parts} pages',
                      DownloadState.paused => d.parts == 0 ? 'Paused' : 'Paused · ${d.partsDone} of ${d.parts} pages',
                      DownloadState.failed => d.error ?? "It couldn't be downloaded.",
                    };
                    return Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 900),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          decoration: BoxDecoration(color: VesperColors.surface, borderRadius: BorderRadius.circular(16)),
                          child: Row(children: [
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                                Text([c.label, ?c.subtitle].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                                const SizedBox(height: 3),
                                Text(status, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: d.state == DownloadState.failed ? const Color(0xFFFF9C9C) : VesperColors.textDim)),
                              ]),
                            ),
                            const SizedBox(width: 12),
                            Wrap(spacing: 8, children: [
                              if (d.state == DownloadState.done) _Action(icon: Icons.auto_stories_rounded, label: phone ? null : 'Read', tooltip: 'Read', primary: true, start: i == 0, onTap: () => _read(chapters, d)),
                              if (d.state == DownloadState.running || d.state == DownloadState.queued) _Action(icon: Icons.pause_rounded, tooltip: 'Pause', start: i == 0, onTap: () => Downloads.instance.pause(d)),
                              if (d.state == DownloadState.paused) _Action(icon: Icons.play_arrow_rounded, tooltip: 'Resume', start: i == 0, onTap: () => Downloads.instance.resume(d)),
                              if (d.state == DownloadState.failed) _Action(icon: Icons.refresh_rounded, tooltip: 'Try again', start: i == 0, onTap: () => Downloads.instance.resume(d)),
                              _Action(icon: Icons.delete_outline_rounded, tooltip: 'Delete', danger: true, onTap: () => Downloads.instance.remove(d)),
                            ]),
                          ]),
                        ),
                      ),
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
