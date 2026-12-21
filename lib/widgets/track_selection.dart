import 'package:flutter/material.dart';

import '../core/accent.dart';
import '../core/layout.dart';
import '../core/lean.dart';
import '../core/theme.dart';
import '../data/music/music_library.dart';
import '../data/audiobooks/audiobook_player.dart';
import '../data/music/music_player.dart';
import '../data/radio/radio_player.dart';
import '../dpad/dpad_root.dart' show DpadBackScope;
import '../models/music/music_track.dart';
import '../screens/music/music_detail_pages.dart' show playTracks;
import '../core/platform/platform_detector.dart';
import '../screens/music/music_ui.dart' show RoundAction, showAddToPlaylist, songCount;
import 'common.dart';

class TrackSelection extends ChangeNotifier {
  final _picked = <String, MusicTrack>{};
  List<MusicTrack> _list = const [];
  int _anchor = -1;
  bool _on = false;

  bool get on => _on;
  int get count => _picked.length;
  bool has(MusicTrack t) => _picked.containsKey(t.id);

  bool get all => _list.isNotEmpty && _list.every((t) => _picked.containsKey(t.id));

  List<MusicTrack> get tracks {
    final seen = <String>{};
    return [
      for (final t in _list)
        if (_picked.containsKey(t.id) && seen.add(t.id)) t,
      for (final t in _picked.values)
        if (seen.add(t.id)) t,
    ];
  }

  void begin(List<MusicTrack> list) {
    _on = true;
    _list = list;
    notifyListeners();
  }

  void toggle(List<MusicTrack> list, int index) {
    if (index < 0 || index >= list.length) return;
    _on = true;
    _list = list;
    final t = list[index];
    if (_picked.remove(t.id) == null) _picked[t.id] = t;
    _anchor = index;
    notifyListeners();
  }

  void through(List<MusicTrack> list, int index) {
    if (index < 0 || index >= list.length) return;
    if (_anchor < 0 || _anchor >= list.length) return toggle(list, index);
    _on = true;
    _list = list;
    final from = _anchor < index ? _anchor : index, to = _anchor < index ? index : _anchor;
    for (var i = from; i <= to; i++) {
      _picked[list[i].id] = list[i];
    }
    _anchor = index;
    notifyListeners();
  }

  void tickAll() {
    for (final t in _list) {
      _picked[t.id] = t;
    }
    notifyListeners();
  }

  void untickAll() {
    _picked.clear();
    notifyListeners();
  }

  void done() {
    if (!_on && _picked.isEmpty) return;
    _on = false;
    _picked.clear();
    _anchor = -1;
    notifyListeners();
  }

  static TrackSelection? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_SelectionScope>()?.notifier;

  static TrackSelection? read(BuildContext context) => context.getInheritedWidgetOfExactType<_SelectionScope>()?.notifier;
}

class _SelectionScope extends InheritedNotifier<TrackSelection> {
  const _SelectionScope({required TrackSelection super.notifier, required super.child});
}

class TrackSelectionHost extends StatefulWidget {
  const TrackSelectionHost({super.key, required this.child});
  final Widget child;

  @override
  State<TrackSelectionHost> createState() => _TrackSelectionHostState();
}

class _TrackSelectionHostState extends State<TrackSelectionHost> {
  final _selection = TrackSelection();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  bool _back() {
    if (!_selection.on) return false;
    _selection.done();
    return true;
  }

  double _bottom(BuildContext context) {
    if (LayoutFrame.of(context) != null) return 14;
    final playing = MusicPlayer.instance.current != null || AudiobookPlayer.instance.book != null || RadioPlayer.instance.current != null;
    if (Layout.isPhone(context)) return MediaQuery.paddingOf(context).bottom + (playing ? 142 : 90);
    return playing ? 96 : 20;
  }

  @override
  Widget build(BuildContext context) => _SelectionScope(
    notifier: _selection,
    child: ListenableBuilder(
      listenable: Listenable.merge([_selection, MusicPlayer.instance, AudiobookPlayer.instance, RadioPlayer.instance]),
      child: widget.child,
      builder: (context, page) => PopScope(
        canPop: !_selection.on,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _selection.done();
        },
        child: DpadBackScope(
          onBack: _back,
          child: Stack(
            fit: StackFit.expand,
            children: [
              page!,
              AnimatedPositioned(
                duration: Lean.on ? Duration.zero : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                left: 0,
                right: 0,
                bottom: _bottom(context),
                child: _SelectionBar(selection: _selection),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _SelectionBar extends StatelessWidget {
  const _SelectionBar({required this.selection});
  final TrackSelection selection;

  void _like(BuildContext context, bool allLiked) {
    final n = MusicLibrary.setLikedAll(selection.tracks, !allLiked);
    selection.done();
    showToast(
      context,
      Text(
        allLiked ? 'Removed ${songCount(n)} from Liked songs' : (n == 0 ? 'Already in Liked songs' : 'Added ${songCount(n)} to Liked songs'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      icon: allLiked ? Icons.heart_broken_rounded : Icons.favorite_rounded,
    );
  }

  Future<void> _toPlaylist(BuildContext context) async {
    if (await showAddToPlaylist(context, selection.tracks)) selection.done();
  }

  void _queue(BuildContext context, {required bool next}) {
    final ts = selection.tracks;
    final player = MusicPlayer.instance;
    selection.done();
    if (player.queue.isEmpty) {
      playTracks(ts);
      return;
    }
    if (next) {
      for (final t in ts.reversed) {
        player.addNext(t);
      }
    } else {
      for (final t in ts) {
        player.addToQueue(t);
      }
    }
    showToast(
      context,
      Text(next ? 'Playing next: ${songCount(ts.length)}' : 'Added ${songCount(ts.length)} to the queue', maxLines: 1, overflow: TextOverflow.ellipsis),
      icon: next ? Icons.playlist_play_rounded : Icons.queue_music_rounded,
    );
  }

  @override
  Widget build(BuildContext context) {
    final on = selection.on;
    final n = selection.count;
    final phone = Layout.isPhone(context);
    final some = n > 0;
    final quick = Lean.on ? Duration.zero : const Duration(milliseconds: 240);
    return IgnorePointer(
      ignoring: !on,
      child: ExcludeFocus(
        excluding: !on,
        child: AnimatedSlide(
          offset: on ? Offset.zero : const Offset(0, .5),
          duration: quick,
          curve: Curves.easeOutCubic,
          child: AnimatedOpacity(
            opacity: on ? 1 : 0,
            duration: quick,
            curve: Curves.easeOut,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 12),
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: VesperColors.surfaceHi,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: ValueListenableBuilder(
                    valueListenable: MusicLibrary.likesListenable,
                    builder: (context, _, _) {
                      final allLiked = some && selection.tracks.every((t) => MusicLibrary.isLiked(t.id));
                      return Row(
                        children: [
                          _BarButton(icon: Icons.close_rounded, tooltip: 'Done', onTap: selection.done),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              some ? '$n selected' : (phone ? 'Tap songs' : 'Click the songs you want'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: some ? VesperColors.text : VesperColors.textDim),
                            ),
                          ),
                          _BarButton(
                            icon: selection.all ? Icons.deselect_rounded : Icons.select_all_rounded,
                            tooltip: selection.all ? 'Select none' : 'Select all',
                            onTap: selection.all ? selection.untickAll : selection.tickAll,
                          ),
                          if (!phone) _BarButton(icon: Icons.playlist_play_rounded, tooltip: 'Play next', onTap: some ? () => _queue(context, next: true) : null),
                          _BarButton(icon: Icons.queue_music_rounded, tooltip: 'Add to queue', onTap: some ? () => _queue(context, next: false) : null),
                          _BarButton(
                            icon: Icons.playlist_add_rounded,
                            tooltip: 'Add to playlist',
                            label: phone ? null : 'Playlist',
                            onTap: some ? () => _toPlaylist(context) : null,
                          ),
                          const SizedBox(width: 4),
                          _BarButton(
                            primary: true,
                            icon: allLiked ? Icons.heart_broken_rounded : Icons.favorite_rounded,
                            tooltip: allLiked ? 'Remove from Liked songs' : 'Like them all',
                            label: phone ? null : (allLiked ? 'Unlike' : 'Like'),
                            onTap: some ? () => _like(context, allLiked) : null,
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({required this.icon, required this.tooltip, required this.onTap, this.label, this.primary = false});
  final IconData icon;
  final String tooltip;
  final String? label;
  final bool primary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final off = onTap == null;
    final accent = accentOf(context);
    final fg = primary ? onAccentOf(context) : VesperColors.text;
    return Pressable(
      onTap: onTap,
      tooltip: tooltip,
      focusRadius: 12,
      builder: (context, hovered, pressed) => AnimatedOpacity(
        opacity: off ? .38 : 1,
        duration: const Duration(milliseconds: 160),
        child: AnimatedScale(
          scale: pressed && !off ? .94 : 1,
          duration: const Duration(milliseconds: 110),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            height: 40,
            constraints: const BoxConstraints(minWidth: 40),
            padding: EdgeInsets.symmetric(horizontal: label == null ? 0 : 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: primary ? accent.withValues(alpha: hovered && !off ? .88 : 1) : VesperColors.ink.withValues(alpha: hovered && !off ? .1 : 0),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 20, color: fg),
                if (label != null) ...[
                  const SizedBox(width: 8),
                  Text(label!, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: fg)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SelectSongsAction extends StatelessWidget {
  const SelectSongsAction({super.key, required this.tracks});
  final List<MusicTrack> tracks;

  @override
  Widget build(BuildContext context) {
    final selection = PlatformDetector.isTV() ? null : TrackSelection.of(context);
    if (selection == null || tracks.isEmpty) return const SizedBox.shrink();
    final on = selection.on;
    return RoundAction(
      icon: Icons.checklist_rounded,
      tooltip: on ? 'Done selecting' : 'Select songs',
      on: on,
      onTap: () => on ? selection.done() : selection.begin(tracks),
    );
  }
}

class SelectionTick extends StatelessWidget {
  const SelectionTick({super.key, required this.on, this.size = 22});
  final bool on;
  final double size;

  @override
  Widget build(BuildContext context) {
    final accent = accentOf(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: on ? accent : Colors.black.withValues(alpha: .25),
      ),
      child: AnimatedOpacity(
        opacity: on ? 1 : 0,
        duration: const Duration(milliseconds: 120),
        child: Icon(Icons.check_rounded, size: size * .68, color: onAccentOf(context)),
      ),
    );
  }
}
