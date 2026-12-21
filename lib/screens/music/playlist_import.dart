import 'package:flutter/material.dart';

import '../../core/accent.dart';
import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../data/music/music_library.dart';
import '../../data/music/yt_music.dart';
import '../../models/music/music_track.dart';
import '../../widgets/common.dart';
import '../../widgets/music_widgets.dart';
import '../../widgets/section_chrome.dart';
import 'music_detail_pages.dart' show playTracks;
import 'music_pages.dart';
import 'music_ui.dart';

class PlaylistImportView extends StatefulWidget {
  const PlaylistImportView({super.key, required this.link, required this.orSearch});
  final YtListLink link;

  final WidgetBuilder orSearch;

  @override
  State<PlaylistImportView> createState() => _PlaylistImportViewState();
}

class _PlaylistImportViewState extends State<PlaylistImportView> {
  YtPlaylist? _list;
  List<MusicTrack> _tracks = const [];
  bool _done = false;
  Object? _error;
  int _run = 0;
  int _shown = 100;

  String get _source => widget.link.id;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _retry() => setState(_load);

  void _load() {
    final run = ++_run;
    _error = null;
    _done = false;
    YtMusic.instance
        .wholePlaylist(_source, onPage: (p) {
          if (mounted && run == _run) setState(() => _take(p));
        })
        .then(
          (p) {
            if (mounted && run == _run) {
              setState(() {
                _take(p);
                _done = true;
              });
            }
          },
          onError: (Object e) {
            if (mounted && run == _run) setState(() => _error = e);
          },
        );
  }

  void _take(YtPlaylist p) {
    final fresh = p.tracks.length < _tracks.length ? const <MusicTrack>[] : _tracks;
    _tracks = [...fresh, ...ytTracks(p.tracks.skip(fresh.length))];
    _list = p;
  }

  void _play({bool shuffled = false}) {
    if (_tracks.isNotEmpty) playTracks(_tracks, shuffled: shuffled);
  }

  Future<void> _save(YtPlaylist p, List<MyPlaylist> mine) async {
    if (!_done) {
      final left = _error != null ? "Some songs didn't load. Try again first." : 'Still loading songs: ${_got(p)}';
      showToast(context, Text(left), icon: Icons.hourglass_top_rounded);
      return;
    }
    final seen = <String>{};
    final tracks = [for (final t in _tracks) if (seen.add(t.id)) t];
    final answer = await showDialog<(String, bool)>(
      context: context,
      builder: (_) => _SaveDialog(name: mine.firstOrNull?.name ?? (p.title.isEmpty ? 'Playlist' : p.title), songs: tracks.length, parts: MusicLibrary.fitRows(tracks).length, before: mine),
    );
    if (answer == null || !mounted) return;
    final ids = MusicLibrary.saveFromYouTube(
      source: _source,
      name: answer.$1,
      tracks: tracks,
      description: p.description,
      cover: p.thumb == null ? null : sizedArt(p.thumb, 600),
      public: answer.$2,
    );
    final name = MusicLibrary.playlist(ids.first)?.name ?? answer.$1;
    showToast(
      context,
      Text(mine.isEmpty ? 'Saved to your playlists: $name' : 'Updated $name: ${_songs(tracks.length)}', maxLines: 1, overflow: TextOverflow.ellipsis),
      icon: Icons.playlist_add_check_rounded,
      onTap: () {
        if (mounted) openMyPlaylist(context, ids.first);
      },
    );
  }

  String _got(YtPlaylist p) => p.count != null && p.count! > _tracks.length ? '${_num(_tracks.length)} of ${_num(p.count!)}' : _num(_tracks.length);

  @override
  Widget build(BuildContext context) {
    final p = _list;
    final error = _error;
    if (p == null) {
      if (error == null) return const RowsSkeleton(rows: 6);
      if (widget.link.bare) return widget.orSearch(context);
      final gone = error is YtPlaylistUnavailable;
      final mix = gone && widget.link.mix;
      return EmptyState(
        icon: gone ? Icons.lock_outline_rounded : Icons.wifi_off_rounded,
        title: mix ? "That's a YouTube mix, not a playlist" : (gone ? "This playlist is private or doesn't exist" : "Couldn't load this playlist"),
        body: mix
            ? 'YouTube makes a mix up as you listen, so there is no list to save. Paste the link of a playlist instead.'
            : gone
            ? 'Only public and unlisted playlists can be saved. Check the link, or make the playlist public on YouTube and paste it again.'
            : 'Check your connection and try again.',
        action: ('Try again', _retry),
      );
    }
    return ValueListenableBuilder(
      valueListenable: MusicLibrary.playlistsListenable,
      builder: (context, _, _) => _page(context, p, MusicLibrary.importedFrom(_source)),
    );
  }

  Widget _page(BuildContext context, YtPlaylist p, List<MyPlaylist> mine) {
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final n = _tracks.length;
    final saved = mine.isNotEmpty;
    final missing = _done && p.count != null && p.count! > n ? p.count! - n : 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      MusicHero(
        art: NetImage(url: sizedArt(p.thumb, 600), fallback: Icons.queue_music_rounded),
        kind: 'YouTube playlist',
        title: p.title.isEmpty ? 'Playlist' : p.title,
        lines: [
          MetaLine(parts: [(p.author, null), (_songs(p.count ?? n), null)]),
          if (p.description.isNotEmpty)
            Text(p.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: VesperColors.textDim)),
          if (_error != null)
            _Note(
              icon: Icons.error_outline_rounded,
              text: "Couldn't load every song (${_got(p)})",
              action: ('Try again', _retry),
            )
          else if (!_done)
            _Note(icon: Icons.downloading_rounded, text: 'Loading songs: ${_got(p)}')
          else if (saved)
            _Note(
              icon: Icons.library_add_check_rounded,
              text: mine.length == 1 ? 'In your playlists as ${mine.first.name}' : 'In your playlists as ${mine.first.name} and ${mine.length - 1} more ${mine.length == 2 ? 'part' : 'parts'}',
              accent: true,
            )
          else if (missing > 0)
            _Note(icon: Icons.info_outline_rounded, text: '${_songs(missing)} on it ${missing == 1 ? 'is' : 'are'} no longer on YouTube and ${missing == 1 ? 'is' : 'are'} left out'),
        ],
        actions: [
          PillButton(
            primary: true,
            icon: saved ? Icons.sync_rounded : Icons.playlist_add_rounded,
            label: saved ? 'Update my copy' : 'Save to my playlists',
            onTap: () => _save(p, mine),
          ),
          PillButton(icon: Icons.play_arrow_rounded, label: 'Play', onTap: _play),
          PillButton(icon: Icons.shuffle_rounded, label: 'Shuffle', onTap: () => _play(shuffled: true)),
          if (saved) RoundAction(icon: Icons.queue_music_rounded, tooltip: 'Open my copy', onTap: () => openMyPlaylist(context, mine.first.id)),
        ],
      ),
      if (n == 0 && _done)
        const EmptyState(icon: Icons.playlist_remove_rounded, title: 'No songs to play', body: 'It is empty, or every song on it has been taken off YouTube.')
      else
        Padding(
          padding: EdgeInsets.fromLTRB(inset - 10, 0, right - 10, 0),
          child: Column(children: [
            for (var i = 0; i < n && i < _shown; i++) TrackRow(track: _tracks[i], queue: _tracks, index: i),
          ]),
        ),
      if (n > _shown)
        Padding(
          padding: EdgeInsets.fromLTRB(inset, 14, right, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: PillButton(
              icon: Icons.expand_more_rounded,
              label: 'Show ${_num(n - _shown > 200 ? 200 : n - _shown)} more',
              onTap: () => setState(() => _shown += 200),
            ),
          ),
        ),
    ]);
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text, this.action, this.accent = false});
  final IconData icon;
  final String text;
  final (String, VoidCallback)? action;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final color = accent ? accentOf(context) : VesperColors.textDim;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: Layout.isPhone(context) ? WrapAlignment.center : WrapAlignment.start,
      spacing: 8,
      runSpacing: 4,
      children: [
        Icon(icon, size: 16, color: color),
        Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color)),
        if (action != null)
          Pressable(
            onTap: action!.$2,
            builder: (context, hovered, _) => Text(
              action!.$1,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: hovered ? accentOf(context) : VesperColors.text,
                decoration: TextDecoration.underline,
                decorationColor: hovered ? accentOf(context) : VesperColors.textDim,
              ),
            ),
          ),
      ],
    );
  }
}

class _SaveDialog extends StatefulWidget {
  const _SaveDialog({required this.name, required this.songs, required this.parts, required this.before});
  final String name;
  final int songs;
  final int parts;
  final List<MyPlaylist> before;

  @override
  State<_SaveDialog> createState() => _SaveDialogState();
}

class _SaveDialogState extends State<_SaveDialog> {
  late final _name = TextEditingController(text: widget.name);
  late bool _public = widget.before.firstOrNull?.public ?? true;

  bool get _update => widget.before.isNotEmpty;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _ok() {
    final name = _name.text.trim();
    Navigator.pop(context, (name.isEmpty ? widget.name : name, _public));
  }

  @override
  Widget build(BuildContext context) {
    final had = widget.before.fold<int>(0, (s, p) => s + p.tracks.length);
    final name = _name.text.trim().isEmpty ? widget.name : _name.text.trim();
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: VesperColors.stroke));
    return AlertDialog(
      backgroundColor: const Color(0xFF101118),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      title: Text(_update ? 'Update your copy' : 'Save to my playlists', style: const TextStyle(fontWeight: FontWeight.w800)),
      content: SizedBox(
        width: 400,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: _name,
            maxLength: 80,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _ok(),
            decoration: InputDecoration(
              labelText: 'Name',
              labelStyle: TextStyle(color: VesperColors.textDim),
              filled: true,
              fillColor: Colors.white.withValues(alpha: .05),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              border: border,
              enabledBorder: border,
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide(color: accentOf(context))),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            [
              if (_update)
                'Your copy has ${_songs(had)}. Its songs become the ${_songs(widget.songs)} this playlist has now.'
              else
                '${_songs(widget.songs)}, synced to your account like your other playlists.',
              if (widget.parts > 1)
                'That is more than one playlist holds, so it is kept as ${widget.parts} playlists: $name, $name (part 2)${widget.parts > 2 ? '…' : ''}',
            ].join(' '),
            style: TextStyle(fontSize: 12.5, color: VesperColors.textDim, height: 1.4),
          ),
          if (!_update) ...[
            const SizedBox(height: 14),
            Pressable(
              onTap: () => setState(() => _public = !_public),
              builder: (context, hovered, _) => Row(children: [
                Icon(_public ? Icons.public_rounded : Icons.lock_outline_rounded, size: 20, color: VesperColors.textDim),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_public ? 'Public' : 'Private', style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(_public ? 'Shows on your Party profile' : 'Only you see it', style: TextStyle(fontSize: 12, color: VesperColors.textDim)),
                  ]),
                ),
                Switch(value: _public, activeThumbColor: accentOf(context), onChanged: (v) => setState(() => _public = v)),
              ]),
            ),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text('Cancel', style: TextStyle(color: VesperColors.text))),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: accentOf(context), foregroundColor: onAccentOf(context)),
          onPressed: _ok,
          child: Text(_update ? 'Update' : 'Save', style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
      ],
    );
  }
}

String _num(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

String _songs(int n) => '${_num(n)} ${n == 1 ? 'song' : 'songs'}';
