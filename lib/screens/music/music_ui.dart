import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/accent.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/music/music_library.dart';
import '../../data/music/yt_music.dart';
import '../../data/music/music_player.dart';
import '../../models/music/music_track.dart';
import '../../widgets/common.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/music_widgets.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/track_selection.dart';
import '../../widgets/section_chrome.dart';
import 'music_detail_pages.dart' show playSongs, playTracks;
import 'music_pages.dart';
import '../../core/look.dart';
import '../../widgets/ambient.dart';


class MusicPageFrame extends StatefulWidget {
  const MusicPageFrame({super.key, required this.art, required this.slivers, this.back = true, this.controller});
  final String? art;
  final List<Widget> Function(BuildContext context, ScrollController scroll) slivers;
  final bool back;
  final ScrollController? controller;

  @override
  State<MusicPageFrame> createState() => _MusicPageFrameState();
}

class _MusicPageFrameState extends State<MusicPageFrame> {
  late final _scroll = widget.controller ?? ScrollController();

  @override
  void dispose() {
    if (widget.controller == null) _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final framed = LayoutFrame.of(context) != null;
    final top = framed ? 6.0 : Layout.topChrome(context) + (phone ? 12 : 30);
    return TrackSelectionHost(
      child: Builder(
        builder: (context) => Material(
          color: Ambient.base(context),
          child: Stack(children: [
            Positioned.fill(child: LitBy(art: widget.art, child: const SizedBox.expand())),
            PageScrollbar(
              controller: _scroll,
              child: CustomScrollView(controller: _scroll, slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset - 8, top, right, 12),
                  sliver: SliverToBoxAdapter(
                    child: widget.back && !framed ? Align(alignment: Alignment.centerLeft, child: BackLink(onTap: () => Navigator.of(context).maybePop())) : const SizedBox.shrink(),
                  ),
                ),
                ...widget.slivers(context, _scroll),
                Builder(
                  builder: (context) => SliverToBoxAdapter(
                    child: SizedBox(height: pageBottom(context) + 20 + ((TrackSelection.of(context)?.on ?? false) ? 64 : 0)),
                  ),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class MusicTitle extends StatelessWidget {
  const MusicTitle({super.key, required this.title, this.subtitle, this.trailing});
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
    Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: Look.display(Layout.isPhone(context) ? 34 : 44)),
        if (subtitle != null) ...[
          const SizedBox(height: 6),
          Text(subtitle!, style: TextStyle(fontSize: 13.5, color: VesperColors.textDim)),
        ],
      ]),
    ),
    ?trailing,
  ]);
}


class MusicHero extends StatelessWidget {
  const MusicHero({super.key, required this.art, required this.kind, required this.title, this.lines = const [], this.actions = const [], this.round = false});
  final Widget art;
  final String kind;
  final String title;
  final List<Widget> lines;
  final List<Widget> actions;
  final bool round;

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final size = phone ? 190.0 : 228.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(Layout.inset(context), 0, pageRight(context), 26),
      child: Flex(
        direction: phone ? Axis.vertical : Axis.horizontal,
        mainAxisSize: phone ? MainAxisSize.min : MainAxisSize.max,
        crossAxisAlignment: phone ? CrossAxisAlignment.center : CrossAxisAlignment.end,
        children: [
          FadeSlideIn(
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: round ? BoxShape.circle : BoxShape.rectangle,
                borderRadius: round ? null : BorderRadius.circular(16),
              ),
              clipBehavior: Clip.antiAlias,
              child: art,
            ),
          ),
          SizedBox(width: 28, height: phone ? 18 : 0),
          Flexible(
            fit: phone ? FlexFit.loose : FlexFit.tight,
            child: FadeSlideIn(
              delay: const Duration(milliseconds: 60),
              offset: 12,
              child: Column(
                crossAxisAlignment: phone ? CrossAxisAlignment.center : CrossAxisAlignment.start,
                children: [
                  Text(kind, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: accentOf(context))),
                  const SizedBox(height: 8),
                  Text(
                    title,
                    textAlign: phone ? TextAlign.center : TextAlign.start,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: phone ? 26 : (title.length > 28 ? 32 : 42), fontWeight: FontWeight.w800, letterSpacing: -1.2, height: 1.05),
                  ),
                  for (final l in lines) Padding(padding: const EdgeInsets.only(top: 8), child: l),
                  if (actions.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    Wrap(spacing: 10, runSpacing: 10, alignment: phone ? WrapAlignment.center : WrapAlignment.start, children: actions),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class MetaLine extends StatelessWidget {
  const MetaLine({super.key, required this.parts, this.center = false});
  final List<(String, VoidCallback?)> parts;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final shown = parts.where((p) => p.$1.trim().isNotEmpty).toList();
    return Wrap(
      alignment: center || Layout.isPhone(context) ? WrapAlignment.center : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < shown.length; i++) ...[
          if (i > 0) Text('  ·  ', style: TextStyle(fontSize: 13, color: VesperColors.textFaint)),
          shown[i].$2 == null
              ? Text(shown[i].$1, style: TextStyle(fontSize: 13, color: VesperColors.textSoft))
              : Pressable(
                  onTap: shown[i].$2,
                  builder: (context, hovered, _) => Text(
                    shown[i].$1,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: hovered ? accentOf(context) : VesperColors.text,
                      decoration: hovered ? TextDecoration.underline : null,
                      decorationColor: accentOf(context),
                    ),
                  ),
                ),
        ],
      ],
    );
  }
}

class RoundAction extends StatelessWidget {
  const RoundAction({super.key, required this.icon, required this.tooltip, required this.onTap, this.on = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool on;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    tooltip: tooltip,
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .92 : 1,
      duration: const Duration(milliseconds: 120),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: on ? accentOf(context).withValues(alpha: .16) : VesperColors.ink.withValues(alpha: hovered ? .14 : .08),
        ),
        child: Icon(icon, size: 20, color: on ? accentOf(context) : VesperColors.text),
      ),
    ),
  );
}

class MusicChips<T> extends StatelessWidget {
  const MusicChips({super.key, required this.value, required this.options, required this.onChanged});
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final (v, label) in options)
        Pressable(
          onTap: () => onChanged(v),
          builder: (context, hovered, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(99),
              color: v == value ? accentOf(context) : VesperColors.ink.withValues(alpha: hovered ? .12 : .07),
            ),
            child: Text(
              label,
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: v == value ? onAccentOf(context) : VesperColors.text),
            ),
          ),
        ),
    ],
  );
}


class LikeButton extends StatelessWidget {
  const LikeButton({super.key, required this.track, this.size = 20, this.dim = false});
  final MusicTrack track;
  final double size;
  final bool dim;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: MusicLibrary.likesListenable,
    builder: (context, _, _) {
      final on = MusicLibrary.isLiked(track.id);
      return Pressable(
        tooltip: on ? 'Remove from Liked songs' : 'Like',
        onTap: () => MusicLibrary.toggleLike(track),
        builder: (context, hovered, pressed) => AnimatedScale(
          scale: pressed ? .8 : (hovered ? 1.12 : 1),
          duration: const Duration(milliseconds: 160),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              transitionBuilder: (c, a) => ScaleTransition(scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack), child: c),
              child: Icon(
                on ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                key: ValueKey(on),
                size: size,
                color: on ? const Color(0xFFFF4D6A) : (dim && !hovered ? VesperColors.textFaint : VesperColors.textDim),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class PlaylistArt extends StatelessWidget {
  const PlaylistArt({super.key, required this.covers, this.cover, this.size, this.radius = 10});
  final List<String> covers;
  final String? cover;
  final double? size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    Widget child;
    if (cover != null && cover!.isNotEmpty) {
      child = NetImage(url: cover, fallback: Icons.queue_music_rounded);
    } else if (covers.length >= 4) {
      child = GridView.count(
        crossAxisCount: 2,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        children: [for (final c in covers.take(4)) NetImage(url: c, fallback: Icons.music_note_rounded)],
      );
    } else if (covers.isNotEmpty) {
      child = NetImage(url: covers.first, fallback: Icons.queue_music_rounded);
    } else {
      child = DecoratedBox(
        decoration: BoxDecoration(color: Color(0xFF1D1D20)),
        child: Center(child: Icon(Icons.queue_music_rounded, size: 40, color: VesperColors.textDim)),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(radius), color: VesperColors.surface),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class LikedArt extends StatelessWidget {
  const LikedArt({super.key, this.size, this.radius = 10});
  final double? size;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      gradient: const LinearGradient(colors: [Color(0xFFFF4D6A), Color(0xFFFF8A3D), Color(0xFFFFC23A)], begin: Alignment.topLeft, end: Alignment.bottomRight),
    ),
    child: LayoutBuilder(builder: (context, c) => Icon(Icons.favorite_rounded, color: Colors.white, size: (c.maxWidth.isFinite ? c.maxWidth : 60) * .42)),
  );
}

Future<bool> showAddToPlaylist(BuildContext context, List<MusicTrack> tracks) async {
  if (tracks.isEmpty) return false;
  final picked = await showDialog<String>(
    context: context,
    builder: (ctx) => _PlaylistPicker(count: tracks.length),
  );
  if (picked == null || !context.mounted) return false;
  if (picked == '+') {
    final id = await showPlaylistEditor(context, tracks: tracks);
    if (id != null && context.mounted) {
      showToast(context, Text('Made a playlist with ${tracks.length == 1 ? tracks.first.title : '${tracks.length} songs'}', maxLines: 1, overflow: TextOverflow.ellipsis), icon: Icons.playlist_add_check_rounded);
    }
    return id != null;
  }
  final added = MusicLibrary.addToPlaylist(picked, tracks);
  final name = MusicLibrary.playlist(picked)?.name ?? 'playlist';
  showToast(
    context,
    Text(added == 0 ? 'Already in $name' : 'Added ${added == 1 ? '1 song' : '$added songs'} to $name', maxLines: 1, overflow: TextOverflow.ellipsis),
    icon: added == 0 ? Icons.info_outline_rounded : Icons.playlist_add_check_rounded,
  );
  return true;
}

class _PlaylistPicker extends StatelessWidget {
  const _PlaylistPicker({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) {
    final lists = MusicLibrary.playlists;
    return Dialog(
      backgroundColor: VesperColors.surfaceHi,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 4),
              child: Text(count == 1 ? 'Add to playlist' : 'Add $count songs to a playlist', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(22, 0, 22, 12),
              child: Text('Your playlists sync to your account', style: TextStyle(fontSize: 12.5, color: VesperColors.textDim)),
            ),
            _PickRow(
              leading: Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(13), color: accentOf(context).withValues(alpha: .15)),
                child: Icon(Icons.add_rounded, color: accentOf(context)),
              ),
              title: 'New playlist',
              subtitle: 'Name it, and these go in first',
              onTap: () => Navigator.pop(context, '+'),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 14),
                children: [
                  for (final p in lists)
                    _PickRow(
                      leading: PlaylistArt(covers: p.covers, cover: p.cover, size: 46, radius: 9),
                      title: p.name,
                      subtitle: '${p.tracks.length} ${p.tracks.length == 1 ? 'song' : 'songs'}${p.public ? '' : '  ·  Private'}',
                      onTap: () => Navigator.pop(context, p.id),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PickRow extends StatelessWidget {
  const _PickRow({required this.leading, required this.title, required this.subtitle, required this.onTap});
  final Widget leading;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), color: VesperColors.ink.withValues(alpha: hovered ? .07 : 0)),
      child: Row(children: [
        leading,
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: VesperColors.textDim)),
          ]),
        ),
      ]),
    ),
  );
}

Future<String?> showPlaylistEditor(BuildContext context, {MyPlaylist? existing, List<MusicTrack> tracks = const []}) => showDialog<String>(
  context: context,
  builder: (ctx) => _PlaylistEditor(existing: existing, tracks: tracks),
);

class _PlaylistEditor extends StatefulWidget {
  const _PlaylistEditor({this.existing, this.tracks = const []});
  final MyPlaylist? existing;
  final List<MusicTrack> tracks;

  @override
  State<_PlaylistEditor> createState() => _PlaylistEditorState();
}

class _PlaylistEditorState extends State<_PlaylistEditor> {
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _desc = TextEditingController(text: widget.existing?.description ?? '');
  late final _cover = TextEditingController(text: widget.existing?.cover ?? '');
  late bool _public = widget.existing?.public ?? true;

  @override
  void dispose() {
    _name.dispose();
    _desc.dispose();
    _cover.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final cover = _cover.text.trim();
    final e = widget.existing;
    if (e == null) {
      final id = MusicLibrary.createPlaylist(name, description: _desc.text.trim(), public: _public, tracks: widget.tracks);
      if (cover.startsWith('http')) MusicLibrary.savePlaylist(MusicLibrary.playlist(id)!.copyWith(cover: cover));
      Navigator.pop(context, id);
    } else {
      MusicLibrary.savePlaylist(e.copyWith(
        name: name.isEmpty ? e.name : name,
        description: _desc.text.trim(),
        public: _public,
        cover: cover.startsWith('http') ? cover : null,
        clearCover: !cover.startsWith('http'),
      ));
      Navigator.pop(context, e.id);
    }
  }

  InputDecoration _field(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: TextStyle(color: VesperColors.textFaint),
    filled: true,
    fillColor: VesperColors.ink.withValues(alpha: .05),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: VesperColors.stroke)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: VesperColors.stroke)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: accentOf(context))),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: VesperColors.surfaceHi,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
    title: Text(widget.existing == null ? 'New playlist' : 'Edit playlist', style: const TextStyle(fontWeight: FontWeight.w800)),
    content: SizedBox(
      width: 400,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(controller: _name, autofocus: true, maxLength: 80, decoration: _field('Name'), onSubmitted: (_) => _save()),
        const SizedBox(height: 4),
        TextField(controller: _desc, maxLines: 3, minLines: 2, maxLength: 300, decoration: _field('Description (optional)')),
        const SizedBox(height: 4),
        TextField(controller: _cover, decoration: _field('Cover picture link (optional)')),
        const SizedBox(height: 14),
        Pressable(
          onTap: () => setState(() => _public = !_public),
          builder: (context, hovered, _) => Row(children: [
            Icon(_public ? Icons.public_rounded : Icons.lock_outline_rounded, size: 20, color: VesperColors.textDim),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_public ? 'Public' : 'Private', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(
                  _public ? 'Shows on your Party profile' : 'Only you see it',
                  style: TextStyle(fontSize: 12, color: VesperColors.textDim),
                ),
              ]),
            ),
            Switch(value: _public, activeThumbColor: accentOf(context), onChanged: (v) => setState(() => _public = v)),
          ]),
        ),
      ]),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancel', style: TextStyle(color: VesperColors.text))),
      FilledButton(
        style: FilledButton.styleFrom(backgroundColor: accentOf(context), foregroundColor: onAccentOf(context)),
        onPressed: _save,
        child: Text(widget.existing == null ? 'Create' : 'Save', style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
    ],
  );
}


double musicTileW(BuildContext context) => switch (Layout.of(context)) {
  FormFactor.phone => 140.0,
  FormFactor.tablet => 160.0,
  FormFactor.desktop => (MediaQuery.sizeOf(context).width * .11).clamp(170.0, 210.0),
};

Future<void> playYtItem(BuildContext context, YtItem i, {bool shuffled = false}) async {
  final p = MusicPlayer.instance;
  try {
    await playSongs(() async {
      switch (i.kind) {
        case YtKind.song || YtKind.video:
          await p.playQueue([ytTrack(i)]);
        case YtKind.album:
          final a = await YtMusic.instance.album(i.id);
          await p.playQueue(ytTracks(a.tracks), shuffled: shuffled);
        case YtKind.playlist:
          if (i.id.startsWith('RD')) {
            await p.playWatchPlaylist(i.id);
          } else {
            final pl = await YtMusic.instance.playlist(i.id, limit: 200);
            await p.playQueue(ytTracks(pl.tracks), shuffled: shuffled);
          }
        case YtKind.artist:
          final a = await YtMusic.instance.artist(i.id);
          await p.playQueue(ytTracks(a.songs), shuffled: shuffled);
        case YtKind.unknown:
          break;
      }
    });
  } catch (_) {
    if (context.mounted) showToast(context, const Text("Couldn't load that right now"), icon: Icons.wifi_off_rounded);
  }
}

void openYtItem(BuildContext context, YtItem i, {List<YtItem>? queue}) {
  switch (i.kind) {
    case YtKind.song || YtKind.video:
      final list = queue?.where((x) => x.playable).toList() ?? [i];
      final at = list.indexWhere((x) => x.id == i.id);
      playTracks(ytTracks(list), start: at < 0 ? 0 : at);
    case YtKind.album:
      openYtAlbum(context, i.id, title: i.title, art: i.thumb);
    case YtKind.playlist:
      openYtPlaylist(context, i.id, title: i.title, art: i.thumb);
    case YtKind.artist:
      openYtArtist(context, i.id, name: i.title, art: i.thumb);
    case YtKind.unknown:
      break;
  }
}

class YtCard extends StatelessWidget {
  const YtCard({super.key, required this.item, this.queue});
  final YtItem item;
  final List<YtItem>? queue;

  @override
  Widget build(BuildContext context) {
    final i = item;
    if (i.kind == YtKind.artist) return YtArtistCard(item: i);
    if (i.playable) {
      final list = queue?.where((x) => x.playable).toList() ?? [i];
      final tracks = ytTracks(list);
      final at = list.indexWhere((x) => x.id == i.id);
      return TrackCard(track: ytTrack(i), queue: tracks, index: at < 0 ? 0 : at);
    }
    final sub = i.kind == YtKind.album
        ? [i.albumType ?? 'Album', if (i.artistNames.isNotEmpty) i.artistNames, ?i.year].join(' · ')
        : (i.subtitle.isNotEmpty ? i.subtitle : (i.artistNames.isNotEmpty ? i.artistNames : 'Playlist'));
    return CoverTile(
      title: i.title,
      subtitle: sub,
      cover: sizedArt(i.thumb, 400),
      onTap: () => openYtItem(context, i),
      onPlay: () => playYtItem(context, i),
    );
  }
}

class YtArtistCard extends StatelessWidget {
  const YtArtistCard({super.key, required this.item});
  final YtItem item;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: () => openYtArtist(context, item.id, name: item.title, art: item.thumb),
    builder: (context, hovered, pressed) => Column(children: [
      Flexible(
        child: AnimatedScale(
          scale: pressed ? .95 : (hovered ? 1.05 : 1),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: AspectRatio(
            aspectRatio: 1,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Look.fill,
              ),
              child: Artwork(url: sizedArt(item.thumb, 400), circle: true),
            ),
          ),
        ),
      ),
      const SizedBox(height: 9),
      Text(
        item.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: hovered ? VesperColors.text : VesperColors.textSoft),
      ),
      Text(
        item.subtitle.replaceFirst(RegExp(r'^Artist · '), '').isEmpty ? 'Artist' : item.subtitle.replaceFirst(RegExp(r'^Artist · '), ''),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 10.5, color: VesperColors.textFaint),
      ),
    ]),
  );
}

class YtShelfView extends StatelessWidget {
  const YtShelfView({super.key, required this.shelf});
  final YtShelf shelf;

  @override
  Widget build(BuildContext context) {
    final items = shelf.items;
    final allSongs = items.every((i) => i.playable) && items.any((i) => i.thumb != null && !i.thumb!.contains('ytimg.com/vi/'));
    if (allSongs && items.length >= 6) return SongColumns(title: shelf.title, items: items);
    final w = musicTileW(context);
    final artists = items.every((i) => i.kind == YtKind.artist);
    final aw = Layout.isPhone(context) ? 120.0 : 150.0;
    return Shelf<YtItem>(
      title: shelf.title,
      load: () async => items,
      maxItems: 40,
      itemWidth: artists ? aw : w,
      itemHeight: (artists ? aw : w) + 46,
      itemBuilder: (context, i, _) => YtCard(item: i, queue: items),
    );
  }
}

class SongColumns extends StatelessWidget {
  const SongColumns({super.key, required this.title, required this.items, this.perColumn = 4});
  final String title;
  final List<YtItem> items;
  final int perColumn;

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final colW = phone ? MediaQuery.sizeOf(context).width * .82 : 360.0;
    final cols = (items.length / perColumn).ceil();
    final tracks = ytTracks(items);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ShelfHeader(title: title),
      SizedBox(
        height: perColumn * 60.0,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.fromLTRB(Layout.inset(context) - 10, 0, pageRight(context), 0),
          itemCount: cols,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (context, c) => SizedBox(
            width: colW,
            child: Column(children: [
              for (var r = 0; r < perColumn && c * perColumn + r < tracks.length; r++)
                TrackRow(track: tracks[c * perColumn + r], queue: tracks, index: c * perColumn + r),
            ]),
          ),
        ),
      ),
      const SizedBox(height: 26),
    ]);
  }
}

class RowsSkeleton extends StatelessWidget {
  const RowsSkeleton({super.key, this.rows = 8});
  final int rows;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(Layout.inset(context), 0, pageRight(context), 0),
    child: Shimmer(
      child: Column(children: [
        for (var i = 0; i < rows; i++) const Padding(padding: EdgeInsets.only(bottom: 8), child: SkeletonBox(width: double.infinity, height: 50, radius: 10)),
      ]),
    ),
  );
}

String songCount(int n) => '$n ${n == 1 ? 'song' : 'songs'}';

String totalTime(int seconds) {
  final m = (seconds / 60).round();
  if (m < 60) return '$m min';
  return '${m ~/ 60} hr ${m % 60} min';
}
