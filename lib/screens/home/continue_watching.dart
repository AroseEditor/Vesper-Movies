import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/baked_gradient.dart';
import '../../core/layout.dart';
import '../../core/look.dart';
import '../../core/nav.dart' show openDetails;
import '../../core/theme.dart';
import '../../core/tv_theme.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/tmdb.dart';
import '../../data/playback/watch_progress.dart';
import '../player/player_page.dart';
import '../../dpad/dpad_reveal.dart';
import '../../dpad/dpad_traversal.dart';
import '../../widgets/ambient.dart';
import '../../widgets/common.dart';
import '../../widgets/media_rows.dart' show CardName, ShelfHeader, coverWidth, decodeWidth, tvRowGap, tvRowRoom;
import '../../widgets/section_chrome.dart' show NetImage;
import '../../widgets/tv.dart' show TvCard;
import '../../widgets/watched_marks.dart';
import 'up_next.dart';
import '../../core/interface_scale.dart' show InterfaceScale;

class ContinueWatchingRow extends StatefulWidget {
  const ContinueWatchingRow({super.key, this.posterWidth, this.scale = 1, this.logos = true, this.names = false});

  final double? posterWidth;

  final double scale;

  final bool logos;

  final bool names;

  @override
  State<ContinueWatchingRow> createState() => _ContinueWatchingRowState();
}

class _ContinueWatchingRowState extends State<ContinueWatchingRow> {
  final _scroll = ScrollController();

  final _shown = <String, PlayerEpisode>{};

  @override
  void initState() {
    super.initState();
    WatchProgress.entries.addListener(_lookUp);
    _lookUp();
  }

  void _lookUp() => UpNext.lookUp(WatchProgress.entries.value);

  @override
  void dispose() {
    WatchProgress.entries.removeListener(_lookUp);
    _scroll.dispose();
    super.dispose();
  }

  void _page(int dir) {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    final target = (p.pixels + dir * p.viewportDimension * .8).clamp(0.0, p.maxScrollExtent);
    _scroll.animateTo(target, duration: const Duration(milliseconds: 600), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<WatchEntry>>(
    valueListenable: WatchProgress.entries,
    builder: (context, all, _) => ValueListenableBuilder<int>(
      valueListenable: UpNext.answered,
      builder: (context, _, _) => _row(context, all),
    ),
  );

  Widget _row(BuildContext context, List<WatchEntry> all) {
    final entries = <({WatchEntry entry, PlayerEpisode? next})>[];
    final shown = <String, PlayerEpisode>{};
    for (final e in all) {
      if (e.inContinue) {
        entries.add((entry: e, next: null));
        continue;
      }
      final next = UpNext.of(e) ?? (UpNext.asking(e) ? _shown[e.media.key] : null);
      if (next == null) continue;
      entries.add((entry: e, next: next));
      shown[e.media.key] = next;
    }
    _shown
      ..clear()
      ..addAll(shown);
    if (entries.isEmpty) return const SizedBox.shrink();
    final phone = Layout.isPhone(context);
    final tv = tvLook;
    final poster = widget.posterWidth;
    final named = poster != null && widget.names && !tv;
    final w = poster ?? (phone ? 256.0 : (tv ? 260.0 : 336.0)) * widget.scale;
    final h = (poster != null ? poster * 1.5 + (named ? CardName.height : 0) : w * 9 / 16) + (tv ? TvCard.textHeight(context, subtitle: true) : 0);
    final room = tv ? tvRowRoom(h) : 6.0;
    return DpadRevealBlock(
      child: Padding(
      padding: EdgeInsets.only(bottom: phone ? 30 : (tv ? 30 : 42)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ShelfHeader(
          title: 'Continue watching',
          onPrev: phone || entries.length < 3 ? null : () => _page(-1),
          onNext: phone || entries.length < 3 ? null : () => _page(1),
        ),
        SizedBox(
          height: h + room * 2,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(
              dragDevices: {PointerDeviceKind.touch, PointerDeviceKind.mouse, PointerDeviceKind.trackpad, PointerDeviceKind.stylus},
            ),
            child: DpadRail(
              child: ListView.separated(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(Layout.inset(context), room, phone ? 16 : 40, room),
              itemCount: entries.length,
              separatorBuilder: (_, _) => SizedBox(width: tv ? tvRowGap : 14),
              itemBuilder: (context, i) => SizedBox(
                width: w,
                child: FadeSlideIn(
                  key: ValueKey(entries[i].entry.media.key),
                  delay: Duration(milliseconds: 35 * (i < 8 ? i : 8)),
                  offset: 10,
                  child: _ResumeCard(entry: entries[i].entry, next: entries[i].next, phone: phone, poster: poster != null, logo: widget.logos, named: named),
                ),
              ),
            ),
            ),
          ),
        ),
      ]),
      ),
    );
  }
}

String _left(Duration d) {
  final m = (d.inSeconds / 60).ceil();
  if (m <= 1) return 'Almost done';
  if (m < 60) return '$m min left';
  final rest = m % 60;
  return rest == 0 ? '${m ~/ 60} h left' : '${m ~/ 60} h $rest min left';
}

class _ResumeCard extends StatefulWidget {
  const _ResumeCard({required this.entry, required this.phone, this.next, this.poster = false, this.logo = true, this.named = false});
  final WatchEntry entry;
  final bool phone;

  final bool poster;

  final bool logo;

  final bool named;

  final PlayerEpisode? next;

  @override
  State<_ResumeCard> createState() => _ResumeCardState();
}

class _ResumeCardState extends State<_ResumeCard> {
  static final _artRefreshed = <String>{};
  late final Future<String?> _logo = HomeFeed.instance.logo(widget.entry.media);

  @override
  void initState() {
    super.initState();
    _repairAddonArt();
  }

  @override
  void didUpdateWidget(_ResumeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.media.key != widget.entry.media.key) _repairAddonArt();
  }

  void _repairAddonArt() {
    final m = widget.entry.media;
    if (!m.isAddon) return;
    if (m.backdropPath != null &&
        m.posterPath != null &&
        !MetaAddons.isPlaceholderArt(m.backdropPath) &&
        !MetaAddons.isPlaceholderArt(m.posterPath)) {
      return;
    }
    if (!_artRefreshed.add(m.key)) return;
    MetaAddons.meta(m).then((meta) {
      if (meta.media.backdropPath != null || meta.media.posterPath != null) {
        WatchProgress.refreshMedia(meta.media);
      }
    }, onError: (Object _) {
      _artRefreshed.remove(m.key);
    });
  }

  Widget _artImage(BuildContext context, String url, {int? memWidth, String? fallbackUrl}) => CachedNetworkImage(
    imageUrl: url,
    httpHeaders: NetImage.effectiveHeaders(url),
    fit: BoxFit.cover,
    memCacheWidth: memWidth,
    fadeInDuration: const Duration(milliseconds: 300),
    placeholder: (_, _) => ColoredBox(color: VesperColors.surface),
    errorWidget: (_, _, _) => fallbackUrl != null && fallbackUrl != url
        ? CachedNetworkImage(
            imageUrl: fallbackUrl,
            httpHeaders: NetImage.effectiveHeaders(fallbackUrl),
            fit: BoxFit.cover,
            memCacheWidth: memWidth,
            fadeInDuration: const Duration(milliseconds: 220),
            placeholder: (_, _) => ColoredBox(color: VesperColors.surface),
            errorWidget: (_, _, _) => ColoredBox(color: VesperColors.surface),
          )
        : ColoredBox(color: VesperColors.surface),
  );

  static final Future<String?> _noLogo = Future.value();

  void _play() {
    final e = widget.entry;
    openPlayer(
      context,
      e.media,
      again: true,
      episode: widget.next ?? (e.season != null && e.episode != null ? PlayerEpisode(season: e.season!, number: e.episode!, name: e.episodeName) : null),
    );
  }

  void _remove() => WatchProgress.dismiss(widget.entry.media);

  void _watched() {
    final e = widget.entry;
    final next = widget.next;
    if (next != null) {
      setEpisodesWatched(context, e.media, [(season: next.season, number: next.number, name: next.name, runtime: next.runtime)], watched: true);
    } else if (e.season != null && e.episode != null) {
      setEpisodesWatched(context, e.media, [(season: e.season!, number: e.episode!, name: e.episodeName, runtime: null)], watched: true);
    } else {
      setFilmWatched(context, e.media, watched: true);
    }
  }

  Future<void> _menu([Offset? at]) async {
    final box = context.findRenderObject() as RenderBox?;
    final p = at ?? (box == null ? Offset.zero : box.localToGlobal(box.size.center(Offset.zero)));
    PopupMenuItem<String> item(String value, IconData icon, String label) => PopupMenuItem(
      value: value,
      height: 40,
      child: Row(
        children: [
          Icon(icon, size: 18, color: VesperColors.textDim),
          const SizedBox(width: 10),
          Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ),
    );
    final choice = await showMenu<String>(
      context: context,
      useRootNavigator: true,
      color: VesperColors.surfaceHi,
      position: RelativeRect.fromLTRB(InterfaceScale.inApp(p).dx, InterfaceScale.inApp(p).dy, InterfaceScale.inApp(p).dx, InterfaceScale.inApp(p).dy),
      items: [
        item('watched', Icons.check_circle_outline_rounded, 'Mark as watched'),
        item('remove', Icons.close_rounded, 'Remove from Continue watching'),
        item('details', Icons.info_outline_rounded, widget.entry.media.isTv ? 'Go to show' : 'Go to film'),
      ],
    );
    if (!mounted) return;
    switch (choice) {
      case 'details':
        unawaited(openDetails(context, widget.entry.media));
      case 'watched':
        _watched();
      case 'remove':
        _remove();
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final next = widget.next;
    final (season, episode, name) = next != null ? (next.season, next.number, next.name) : (e.season, e.episode, e.episodeName);
    final sub = season != null && episode != null
        ? '${episodeLabel(season, episode)}${name == null ? '' : '  $name'}'
        : (e.media.year ?? e.media.kind);
    final fraction = next != null ? 0.0 : e.fraction;
    final left = next != null ? 'Up next' : _left(e.left);
    final art = widget.poster
        ? (e.media.poster() ?? e.media.backdrop('w780'))
        : (e.media.backdrop('w780') ?? (e.media.anime || e.media.isAddon ? e.media.poster() : null));
    final fallbackArt = widget.poster ? e.media.backdrop('w780') : e.media.poster();
    final wideArt = widget.poster && e.media.poster() == null;
    return _card(context, e, sub: sub, left: left, art: art, fallbackArt: fallbackArt, wideArt: wideArt, fraction: fraction);
  }

  Widget _card(BuildContext context, WatchEntry e, {required String sub, required String left, required String? art, String? fallbackArt, required double fraction, bool wideArt = false}) {
    final phone = widget.phone;
    final poster = widget.poster;
    if (tvLook) return _tvCard(context, sub: sub, left: left, art: art, fallbackArt: fallbackArt, wideArt: wideArt, fraction: fraction);
    final below = widget.named ? CardName(title: e.media.title, detail: sub) : null;
    return GestureDetector(
      onLongPressStart: (d) => _menu(d.globalPosition),
      onSecondaryTapUp: (d) => _menu(d.globalPosition),
      child: MouseRegion(
       onEnter: (_) => Ambient.lend(context, e.media.backdrop('w780') ?? art),
       onExit: (_) => Ambient.lend(context, null),
       child: Pressable(
        onTap: _play,
        onLongPress: _menu,
        focusInset: below == null ? EdgeInsets.zero : const EdgeInsets.only(bottom: CardName.height),
        builder: (context, hovered, pressed) => _withBelow(below, AnimatedScale(
          scale: pressed ? .98 : (hovered ? 1.02 : 1),
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: VesperColors.surface,
              borderRadius: BorderRadius.circular(poster ? Look.card : 22),
            ),
            child: Stack(fit: StackFit.expand, children: [
              AnimatedScale(
                scale: hovered ? 1.06 : 1,
                duration: const Duration(milliseconds: 600),
                curve: Curves.easeOutCubic,
                child: art == null
                    ? ColoredBox(color: VesperColors.surface)
                    : LayoutBuilder(
                        builder: (context, c) => _artImage(
                          context,
                          art,
                          memWidth: decodeWidth(context, coverWidth(c, wideArt ? 16 / 9 : 0)),
                          fallbackUrl: fallbackArt,
                        ),
                      ),
              ),
              const GradientBox(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Color(0xF2000000), Color(0x99000000), Color(0x00000000)],
                  stops: [0, .38, .75],
                ),
              ),
              if (poster)
                Positioned(
                  left: 10,
                  right: 10,
                  bottom: 22,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    if (!widget.named)
                      Text(
                        sub,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, height: 1.2, fontWeight: FontWeight.w600, color: Color(0xFFD2D2D8)),
                      ),
                    Text(left, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, height: 1.25, fontWeight: FontWeight.w700, color: Colors.white)),
                  ]),
                )
              else
              Positioned(
                left: 16,
                right: phone ? 62 : 16,
                bottom: 26,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  FutureBuilder<String?>(
                    future: widget.logo ? _logo : _noLogo,
                    builder: (context, snap) => snap.data == null
                        ? Text(
                            e.media.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: phone ? 16 : 18, fontWeight: FontWeight.w700, letterSpacing: -.3, color: Colors.white),
                          )
                        : ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: phone ? 130 : 170, maxHeight: phone ? 30 : 38),
                            child: CachedNetworkImage(
                              imageUrl: snap.data!,
                              fit: BoxFit.contain,
                              alignment: Alignment.bottomLeft,
                              memCacheWidth: decodeWidth(context, phone ? 130 : 170),
                              fadeInDuration: const Duration(milliseconds: 250),
                              errorWidget: (_, _, _) => Text(e.media.title, style: const TextStyle(fontWeight: FontWeight.w700, color: Colors.white)),
                            ),
                          ),
                  ),
                  const SizedBox(height: 7),
                  Row(children: [
                    Flexible(
                      child: Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFFD2D2D8)),
                      ),
                    ),
                    Container(
                      width: 3,
                      height: 3,
                      margin: const EdgeInsets.symmetric(horizontal: 7),
                      decoration: BoxDecoration(color: VesperColors.textFaint, shape: BoxShape.circle),
                    ),
                    Text(left, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white)),
                  ]),
                ]),
              ),
              if (phone && poster)
                Positioned(right: 8, top: 8, child: _Ring(fraction: fraction, size: 32))
              else if (phone)
                Positioned(right: 14, bottom: 24, child: _Ring(fraction: fraction, size: 38))
              else
                Center(
                  child: AnimatedOpacity(
                    opacity: hovered ? 1 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: AnimatedScale(
                      scale: hovered ? 1 : .8,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutBack,
                      child: _Ring(fraction: fraction, size: poster ? 46 : 58),
                    ),
                  ),
                ),
              if (!phone)
                Positioned(
                  top: 8,
                  right: 8,
                  child: AnimatedOpacity(
                    opacity: hovered ? 1 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: IgnorePointer(
                      ignoring: !hovered,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        _HoverButton(icon: Icons.check_rounded, tooltip: 'Mark as watched', onTap: _watched),
                        const SizedBox(width: 6),
                        _HoverButton(icon: Icons.close_rounded, tooltip: 'Remove from Continue watching', onTap: _remove),
                      ]),
                    ),
                  ),
                ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 14,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: Stack(children: [
                    Container(height: 4, color: Colors.white.withValues(alpha: .24)),
                    if (fraction > 0) FractionallySizedBox(widthFactor: fraction, child: Container(height: 4, color: VesperColors.accent)),
                  ]),
                ),
              ),
            ]),
          ),
        )),
      ),
      ),
    );
  }

  static Widget _withBelow(Widget? below, Widget card) =>
      below == null ? card : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: card), below]);
}

class _HoverButton extends StatelessWidget {
  const _HoverButton({required this.icon, required this.tooltip, required this.onTap});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tooltip,
    onTap: onTap,
    focusable: false,
    builder: (context, h, _) => Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.black.withValues(alpha: h ? .85 : .55),
      ),
      child: Icon(icon, size: 16),
    ),
  );
}

extension on _ResumeCardState {
  Widget _tvCard(BuildContext context, {required String sub, required String left, required String? art, String? fallbackArt, required double fraction, bool wideArt = false}) {
    final scheme = Theme.of(context).colorScheme;
    return TvCard(
      title: widget.entry.media.title,
      subtitle: '$sub  ·  $left',
      onTap: _play,
      onLongPress: _menu,
      image: Stack(fit: StackFit.expand, children: [
        if (art != null)
          LayoutBuilder(
            builder: (context, c) => _artImage(
              context,
              art,
              memWidth: decodeWidth(context, coverWidth(c, wideArt ? 16 / 9 : 0)),
              fallbackUrl: fallbackArt,
            ),
          ),
        if (fraction > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              height: 4,
              color: Colors.black.withValues(alpha: .5),
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(widthFactor: fraction.clamp(0.0, 1.0), child: ColoredBox(color: scheme.primary, child: const SizedBox.expand())),
            ),
          ),
      ]),
    );
  }
}

class _Ring extends StatelessWidget {
  const _Ring({required this.fraction, required this.size});
  final double fraction;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Stack(alignment: Alignment.center, children: [
      Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.black.withValues(alpha: .6),
        ),
      ),
      SizedBox.square(
        dimension: size,
        child: CircularProgressIndicator(
          value: fraction,
          strokeWidth: size > 50 ? 3 : 2.5,
          strokeCap: StrokeCap.round,
          color: VesperColors.accent,
          backgroundColor: VesperColors.ink.withValues(alpha: .18),
        ),
      ),
      Icon(Icons.play_arrow_rounded, size: size * .5, color: Colors.white),
    ]),
  );
}
