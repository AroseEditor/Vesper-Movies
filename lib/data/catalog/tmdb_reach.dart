import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../app_settings.dart';
import '../net.dart';

enum TmdbTrouble {
  dnsOn,

  unreachable,

  keyRefused,
}

abstract final class TmdbReach {
  static Future<void> Function(TmdbTrouble trouble)? handler;

  static final retry = ValueNotifier<int>(0);

  static final offline = ValueNotifier<bool>(false);

  @visibleForTesting
  static Future<bool> Function() isOnline = _reachesAnything;

  static bool _busy = false;
  static bool _dnsSwitched = false;
  static DateTime? _switchedAt;
  static bool _prompted = false;

  static bool get switchedDns => _dnsSwitched;

  static bool looksBlocked(Object error) =>
      error is SocketException || error is TimeoutException || error is HandshakeException || error is TlsException || error is http.ClientException;

  static void failed(Object error, DateTime started) {
    if (!looksBlocked(error) || _busy) return;
    final at = _switchedAt;
    if (at != null && started.isBefore(at)) return;
    if (_prompted && (_dnsSwitched || EncryptedDns.choice != EncryptedDns.off)) return;
    unawaited(_handle(TmdbTrouble.unreachable));
  }

  static void keyRefused() {
    if (_busy || _prompted) return;
    unawaited(_handle(TmdbTrouble.keyRefused));
  }

  static Future<T> again<T>(Future<T> Function() load) {
    final asked = retry.value;
    return load().catchError((Object e, StackTrace s) => retry.value != asked ? load() : Future<T>.error(e, s));
  }

  static void answered() {
    if (offline.value) offline.value = false;
  }

  static Future<void> _handle(TmdbTrouble trouble) async {
    _busy = true;
    try {
      if (trouble == TmdbTrouble.unreachable) {
        if (!await isOnline()) {
          offline.value = true;
          return;
        }
        offline.value = false;
        if (!_dnsSwitched && EncryptedDns.choice == EncryptedDns.off) {
          _dnsSwitched = true;
          _switchedAt = DateTime.now();
          AppSettings.dns.set(EncryptedDns.cloudflare);
          await handler?.call(TmdbTrouble.dnsOn);
          retry.value++;
          return;
        }
      }
      final h = handler;
      if (_prompted || h == null) return;
      _prompted = true;
      await h(trouble);
    } catch (_) {
    } finally {
      _busy = false;
    }
  }

  static Future<bool> _reachesAnything() async {
    Future<bool> answers(String url) => netClient
        .head(Uri.parse(url))
        .timeout(const Duration(seconds: 4))
        .then((_) => true, onError: (Object _) => false);
    final all = await Future.wait([answers('https://1.1.1.1/'), answers('https://8.8.8.8/'), answers('https://www.google.com/generate_204')]);
    return all.contains(true);
  }

  @visibleForTesting
  static void debugReset() {
    _busy = false;
    _dnsSwitched = false;
    _switchedAt = null;
    _prompted = false;
    offline.value = false;
    handler = null;
    isOnline = _reachesAnything;
  }
}
