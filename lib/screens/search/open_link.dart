import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../data/sources/debrid/debrid.dart';
import '../../data/playback/outside_play.dart';
import '../../data/sources/torrent_file_ask.dart';
import '../../data/sources/torrents.dart';
import '../../data/telegram/telegram_models.dart' show TgLink;
import '../../widgets/common.dart';
import '../../widgets/dialogs/p2p_consent.dart';
import '../../widgets/dialogs/torrent_file_dialog.dart';
import '../player/player_page.dart';
import '../telegram/telegram_play.dart' show openTelegramLink;

class PastedLink {
  const PastedLink.web(String this.url) : magnet = null;
  const PastedLink.torrent(MagnetLink this.magnet) : url = null;

  final String? url;
  final MagnetLink? magnet;

  bool get isMagnet => magnet != null;

  static PastedLink? parse(String text) {
    final t = text.trim();
    if (t.isEmpty || t.contains(RegExp(r'\s'))) return null;
    final m = MagnetLink.parse(t);
    if (m != null) return PastedLink.torrent(m);
    final uri = Uri.tryParse(t);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.contains('.') && uri.host.length > 3) {
      return PastedLink.web(t);
    }
    return null;
  }

  TgLink? get telegram => isMagnet ? null : TgLink.parse(url!);

  String get what {
    final tg = telegram;
    if (tg != null) return tg.isPrivate ? 'Telegram post ${tg.messageId}' : '@${tg.username} · post ${tg.messageId}';
    return isMagnet ? (magnet!.name ?? 'Torrent ${magnet!.hash.substring(0, 8)}…') : titleOfLink(url!);
  }

  String get how {
    if (telegram != null) return 'From Telegram';
    if (!isMagnet) return Uri.tryParse(url!)?.host ?? 'A link';
    if (Debrid.active) return 'Through ${Debrid.name}';
    return 'Peer to peer';
  }
}

Future<void> playDirect(BuildContext context, DirectPlayback playback) {
  return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
    transitionDuration: const Duration(milliseconds: 360),
    reverseTransitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (_, _, _) => PlayerPage(media: playback.media, server: playback),
    transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
  ));
}

Future<void> playPastedLink(BuildContext context, PastedLink link) async {
  final tg = link.telegram;
  if (tg != null) return openTelegramLink(context, tg);
  if (!link.isMagnet) {
    return playDirect(context, DirectPlayback(title: titleOfLink(link.url!), url: link.url!));
  }
  final m = link.magnet!;
  final root = Navigator.of(context, rootNavigator: true);
  var calledOff = false;
  Future<int?> ask(List<TorrentFileChoice> files, String via) =>
      root.mounted && !calledOff ? askTorrentFile(root.context, files, torrent: m.name, via: via) : Future.value(null);

  void failed(Object e) {
    if (!root.mounted) return;
    final text = switch (e) {
      TimeoutException() => 'No peers answered for this torrent.',
      StateError(:final message) => message,
      _ => e.toString().replaceFirst(RegExp(r'^(Exception|Error): ?'), ''),
    };
    showToast(root.context, Text(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
  }

  if (Debrid.active) {
    final name = Debrid.name;
    try {
      final file = await _busy(root, 'Asking $name for this torrent…', () => Debrid.resolveMagnet(m.uri, ask: (files) => ask(files, 'Through $name')), onCancel: () => calledOff = true);
      if (file == null || !root.mounted) return;
      await playDirect(
        root.context,
        DirectPlayback(title: _titleOf(file.filename, m), url: file.downloadUrl, hls: false, label: name, note: 'From your magnet link'),
      );
    } on TorrentFileNotChosen {
      return;
    } catch (e) {
      failed(e);
    }
    return;
  }

  if (!Torrents.supported) {
    showToast(context, const Text("This device can't stream torrents. Turn on a debrid service in Settings to play magnet links.", style: TextStyle(fontSize: 13)), icon: Icons.error_outline_rounded);
    return;
  }
  if (!await allowP2p(context)) return;
  if (!root.mounted) return;
  String? chosen;
  var opened = false;
  try {
    final url = await _busy(
      root,
      'Finding peers…',
      () => Torrents.open(
        m.hash,
        trackers: m.trackers,
        title: m.name,
        ask: (files) async {
          final i = await ask(files, 'Peer to peer');
          if (i != null) chosen = files[i].name;
          return i;
        },
      ),
      onCancel: () => calledOff = true,
    );
    if (url == null || !root.mounted) {
      unawaited(Torrents.release(m.hash));
      return;
    }
    opened = true;
    await playDirect(
      root.context,
      DirectPlayback(
        title: _titleOf(chosen ?? m.name ?? '', m),
        url: url,
        hls: false,
        label: 'Torrent',
        note: 'Peer to peer, from your magnet link',
        onClose: () => Torrents.release(m.hash),
      ),
    );
  } on TorrentFileNotChosen {
    unawaited(Torrents.release(m.hash));
  } catch (e) {
    if (!opened) unawaited(Torrents.release(m.hash));
    failed(e);
  }
}

String _titleOf(String file, MagnetLink m) {
  final base = file.replaceAll('\\', '/').split('/').where((s) => s.isNotEmpty).lastOrNull ?? '';
  final name = base.replaceFirst(RegExp(r'\.[A-Za-z0-9]{2,4}$'), '').replaceAll(RegExp(r'[._]+'), ' ').trim();
  return name.isNotEmpty ? name : (m.name ?? 'Torrent');
}

Future<T?> _busy<T>(NavigatorState root, String text, Future<T> Function() work, {VoidCallback? onCancel}) async {
  var open = true;
  Object? error;
  StackTrace? trace;
  final dialog = showDialog<T>(
    context: root.context,
    useRootNavigator: true,
    barrierDismissible: false,
    barrierColor: Colors.black.withValues(alpha: .5),
    builder: (ctx) => PopScope(
      canPop: false,
      child: Center(
        child: Material(
          color: VesperColors.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 10, 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: VesperColors.accent)),
                const SizedBox(width: 14),
                Flexible(child: Text(text, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600))),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () {
                    if (open) {
                      open = false;
                      onCancel?.call();
                      Navigator.of(ctx, rootNavigator: true).pop();
                    }
                  },
                  child: const Text('Cancel'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  unawaited(work().then<void>(
    (value) {
      if (open && root.mounted) {
        open = false;
        root.pop(value);
      }
    },
    onError: (Object e, StackTrace s) {
      error = e;
      trace = s;
      if (open && root.mounted) {
        open = false;
        root.pop();
      }
    },
  ));
  final result = await dialog;
  if (error != null) Error.throwWithStackTrace(error!, trace ?? StackTrace.current);
  return result;
}
