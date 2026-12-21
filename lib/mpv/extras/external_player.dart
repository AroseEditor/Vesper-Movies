
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/platform/apple_tv.dart';

class ExternalPlayer {
  const ExternalPlayer(this.name, this.exe, this._args);
  final String name;
  final String? exe;
  final List<String> Function(String url, Duration start, String? title, Map<String, String> headers) _args;

  static const _android = MethodChannel('vyse/external_player');

  static List<String> _vlcArgs(String url, Duration start, String? title, Map<String, String> h) => [
    url,
    if (start > Duration.zero) '--start-time=${start.inSeconds}',
    if (title != null) '--meta-title=$title',
    if (h['User-Agent'] != null) '--http-user-agent=${h['User-Agent']}',
    if (h['Referer'] != null) '--http-referrer=${h['Referer']}',
  ];

  static Future<List<ExternalPlayer>> available() async {
    if (kIsWeb) return const [];
    if (Platform.isAndroid) return [ExternalPlayer('Another app', null, (_, _, _, _) => const [])];
    if (AppleTv.isTv) return [for (final name in await AppleTv.externalPlayers()) ExternalPlayer(name, null, (_, _, _, _) => const [])];
    String? first(List<String> paths) {
      for (final p in paths) {
        if (p.isNotEmpty && File(p).existsSync()) return p;
      }
      return null;
    }

    final env = Platform.environment;
    if (Platform.isMacOS) {
      final home = env['HOME'] ?? '';
      final vlc = first([
        '/Applications/VLC.app/Contents/MacOS/VLC',
        if (home.isNotEmpty) '$home/Applications/VLC.app/Contents/MacOS/VLC',
      ]);
      return [if (vlc != null) ExternalPlayer('VLC', vlc, _vlcArgs)];
    }
    if (Platform.isLinux) {
      final home = env['HOME'] ?? '';
      final vlc = first([
        '/usr/bin/vlc',
        '/usr/local/bin/vlc',
        '/snap/bin/vlc',
        '/var/lib/flatpak/exports/bin/org.videolan.VLC',
        if (home.isNotEmpty) '$home/.local/share/flatpak/exports/bin/org.videolan.VLC',
      ]);
      return [if (vlc != null) ExternalPlayer('VLC', vlc, _vlcArgs)];
    }
    if (!Platform.isWindows) return const [];
    final pf = env['ProgramFiles'] ?? r'C:\Program Files';
    final pf86 = env['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)';

    final found = <ExternalPlayer>[];
    final vlc = first(['$pf\\VideoLAN\\VLC\\vlc.exe', '$pf86\\VideoLAN\\VLC\\vlc.exe']);
    if (vlc != null) found.add(ExternalPlayer('VLC', vlc, _vlcArgs));
    final mpc = first(['$pf\\MPC-HC\\mpc-hc64.exe', '$pf86\\MPC-HC\\mpc-hc.exe', '$pf\\MPC-BE x64\\mpc-be64.exe', '$pf\\MPC-BE\\mpc-be64.exe']);
    if (mpc != null) {
      found.add(ExternalPlayer(mpc.contains('MPC-BE') ? 'MPC-BE' : 'MPC-HC', mpc, (url, start, _, _) => [
        url,
        if (start > Duration.zero) ...['/start', '${start.inMilliseconds}'],
      ]));
    }
    final pot = first(['$pf\\DAUM\\PotPlayer\\PotPlayerMini64.exe', '$pf86\\DAUM\\PotPlayer\\PotPlayerMini.exe']);
    if (pot != null) {
      found.add(ExternalPlayer('PotPlayer', pot, (url, start, _, _) {
        String two(int n) => n.toString().padLeft(2, '0');
        return [url, if (start > Duration.zero) '/seek=${two(start.inHours)}:${two(start.inMinutes % 60)}:${two(start.inSeconds % 60)}'];
      }));
    }
    return found;
  }

  Future<String?> open(String url, {Duration start = Duration.zero, String? title, Map<String, String> headers = const {}}) async {
    try {
      if (AppleTv.isTv) {
        return await AppleTv.openExternal(name, url) ? null : "Couldn't open $name";
      }
      if (exe == null) {
        final call = _android.invokeMethod('openVideo', {'filePath': url, 'title': title, 'startPositionMs': start.inMilliseconds});
        try {
          await call.timeout(const Duration(seconds: 2));
        } on TimeoutException {
          unawaited(call.catchError((Object _) => null));
        }
        return null;
      }
      await Process.start(exe!, _args(url, start, title, headers), mode: ProcessStartMode.detached);
      return null;
    } on PlatformException catch (e) {
      return e.code == 'APP_NOT_FOUND' ? 'No app on this device can play it' : "Couldn't open $name";
    } catch (_) {
      return "Couldn't open $name";
    }
  }
}
