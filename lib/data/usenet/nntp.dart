
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

enum NntpResult {
  success,

  unreachable,

  tls,

  auth,

  refused,

  privateNetwork,
}

String nntpResultText(NntpResult r, {bool anonymous = false}) => switch (r) {
  NntpResult.success => anonymous ? 'Connected. This provider needs no sign-in.' : 'Connected and signed in.',
  NntpResult.unreachable => "Couldn't connect. Check the host, the port and the TLS setting.",
  NntpResult.tls => 'The secure connection failed. Check the TLS setting and the port (usually 563 with TLS, 119 without).',
  NntpResult.auth => 'Sign-in failed. Check the username and the password.',
  NntpResult.refused => 'The provider refused the connection. It may be at its connection limit, or the account may not be active.',
  NntpResult.privateNetwork => 'This is an address on your local network. Turn on Allow self-hosted servers to use it.',
};

enum AddressKind { public, private, never }

AddressKind addressKind(InternetAddress a) {
  var raw = a.rawAddress;
  if (raw.length == 16) {
    final mapped = raw.sublist(0, 10).every((b) => b == 0) && raw[10] == 0xFF && raw[11] == 0xFF;
    if (mapped) raw = Uint8List.fromList(raw.sublist(12));
  }
  if (raw.length == 4) {
    final (b0, b1) = (raw[0], raw[1]);
    if (raw.every((b) => b == 0)) return AddressKind.never;
    if (b0 >= 224 && b0 <= 239) return AddressKind.never;
    if (b0 == 169 && b1 == 254) return AddressKind.never;
    if (b0 == 127) return AddressKind.private;
    if (b0 == 10) return AddressKind.private;
    if (b0 == 172 && b1 >= 16 && b1 <= 31) return AddressKind.private;
    if (b0 == 192 && b1 == 168) return AddressKind.private;
    if (b0 == 100 && b1 >= 64 && b1 <= 127) return AddressKind.private;
    return AddressKind.public;
  }
  if (raw.every((b) => b == 0)) return AddressKind.never;
  if (raw[0] == 0xFF) return AddressKind.never;
  if (raw[0] == 0xFE && (raw[1] & 0xC0) == 0x80) return AddressKind.never;
  if (raw.sublist(0, 15).every((b) => b == 0) && raw[15] == 1) return AddressKind.private;
  if (raw[0] == 0xFE && (raw[1] & 0xC0) == 0xC0) return AddressKind.private;
  if ((raw[0] & 0xFE) == 0xFC) return AddressKind.private;
  return AddressKind.public;
}

Future<List<InternetAddress>> dialableAddresses(String host, {required bool allowPrivate}) async {
  final h = host.trim().replaceAll(RegExp(r'^\[|\]$'), '');
  List<InternetAddress> all;
  try {
    final literal = InternetAddress.tryParse(h);
    all = literal != null ? [literal] : await InternetAddress.lookup(h);
  } catch (_) {
    throw const NntpFailure(NntpResult.unreachable);
  }
  final ok = [
    for (final a in all)
      if (addressKind(a) == AddressKind.public || (allowPrivate && addressKind(a) == AddressKind.private)) a,
  ];
  if (ok.isEmpty) throw NntpFailure(all.isEmpty ? NntpResult.unreachable : NntpResult.privateNetwork);
  return ok;
}

class NntpFailure implements Exception {
  const NntpFailure(this.result);
  final NntpResult result;
  @override
  String toString() => 'NNTP: ${result.name}';
}

class NntpAbort {
  bool _aborted = false;
  final _stops = <int, void Function()>{};
  int _next = 0;

  bool get aborted => _aborted;

  void abort() {
    if (_aborted) return;
    _aborted = true;
    final stops = [..._stops.values];
    _stops.clear();
    for (final stop in stops) {
      try {
        stop();
      } catch (_) {}
    }
  }

  void Function() _watch(void Function() stop) {
    if (_aborted) {
      stop();
      return () {};
    }
    final k = _next++;
    _stops[k] = stop;
    return () => _stops.remove(k);
  }
}

class NntpTarget {
  const NntpTarget({required this.host, required this.port, required this.tls, this.username = '', this.password = ''});
  final String host;
  final int port;
  final bool tls;
  final String username;
  final String password;
  bool get anonymous => username.isEmpty && password.isEmpty;
}

class NntpSession {
  NntpSession._(this._socket) {
    _sub = _socket.listen(
      (chunk) {
        _buf.add(chunk);
        _wake();
      },
      onError: (Object _) {
        _closed = true;
        _wake();
      },
      onDone: () {
        _closed = true;
        _wake();
      },
      cancelOnError: true,
    );
    unawaited(_socket.done.catchError((Object _) {}));
  }

  final Socket _socket;
  late final StreamSubscription<Uint8List> _sub;
  final _buf = BytesBuilder(copy: false);
  Uint8List _pending = Uint8List(0);
  bool _closed = false;
  Completer<void>? _waiting;

  Duration readTimeout = const Duration(seconds: 10);

  void _wake() {
    final w = _waiting;
    _waiting = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  Future<void> _more() async {
    if (_buf.isNotEmpty) {
      final add = _buf.takeBytes();
      _pending = _pending.isEmpty ? add : (BytesBuilder(copy: false)..add(_pending)..add(add)).takeBytes();
      return;
    }
    if (_closed) throw const NntpFailure(NntpResult.unreachable);
    final w = _waiting = Completer<void>();
    await w.future.timeout(readTimeout, onTimeout: () => throw const NntpFailure(NntpResult.unreachable));
    if (_buf.isNotEmpty) {
      final add = _buf.takeBytes();
      _pending = _pending.isEmpty ? add : (BytesBuilder(copy: false)..add(_pending)..add(add)).takeBytes();
    } else if (_closed) {
      throw const NntpFailure(NntpResult.unreachable);
    }
  }

  Future<String> line() async {
    while (true) {
      final nl = _pending.indexOf(10);
      if (nl >= 0) {
        var end = nl;
        if (end > 0 && _pending[end - 1] == 13) end--;
        final text = latin1.decode(_pending.sublist(0, end > 1024 ? 1024 : end));
        _pending = _pending.sublist(nl + 1);
        return text;
      }
      await _more();
    }
  }

  Future<int> code() async {
    final l = await line();
    final c = l.length >= 3 ? int.tryParse(l.substring(0, 3)) : null;
    if (c == null) throw const NntpFailure(NntpResult.unreachable);
    return c;
  }

  void send(String command) => _socket.add(utf8.encode('$command\r\n'));

  void sendAll(List<String> commands) => _socket.add(utf8.encode([for (final c in commands) '$c\r\n'].join()));

  void trySend(String command) {
    try {
      send(command);
    } catch (_) {}
  }

  Future<int> drainBody({void Function(int bytes)? onBytes}) async {
    var state = 2;
    var total = 0;
    while (true) {
      if (_pending.isEmpty) await _more();
      final p = _pending;
      final n = p.length;
      var i = 0;
      var end = -1;
      while (i < n) {
        if (state == 0) {
          final cr = p.indexOf(13, i);
          if (cr < 0) {
            i = n;
            break;
          }
          i = cr + 1;
          state = 1;
          continue;
        }
        final b = p[i];
        i++;
        switch (state) {
          case 1:
            state = b == 10 ? 2 : (b == 13 ? 1 : 0);
          case 2:
            state = b == 0x2E ? 3 : (b == 13 ? 1 : 0);
          case 3:
            state = b == 13 ? 4 : 0;
          case 4:
            if (b == 10) {
              end = i;
            } else {
              state = b == 13 ? 1 : 0;
            }
        }
        if (end >= 0) break;
      }
      if (end >= 0) {
        total += end;
        onBytes?.call(end);
        _pending = end == n ? Uint8List(0) : Uint8List.sublistView(p, end);
        return total;
      }
      total += n;
      onBytes?.call(n);
      _pending = Uint8List(0);
    }
  }

  void quit() {
    trySend('QUIT');
    close();
  }

  void close() {
    _closed = true;
    unawaited(_sub.cancel().catchError((Object _) {}));
    _socket.destroy();
    _wake();
  }

  static Future<NntpSession> open(
    NntpTarget t,
    List<InternetAddress> addresses, {
    Duration budget = const Duration(seconds: 10),
    Duration readTimeout = const Duration(seconds: 10),
    NntpAbort? abort,
  }) async {
    final clock = Stopwatch()..start();
    Socket? raw;
    for (var i = 0; i < addresses.length && raw == null; i++) {
      if (abort?.aborted ?? false) break;
      final left = budget - clock.elapsed;
      if (left <= Duration.zero) break;
      final share = Duration(microseconds: left.inMicroseconds ~/ (addresses.length - i));
      final each = share > const Duration(seconds: 2) ? share : (left < const Duration(seconds: 2) ? left : const Duration(seconds: 2));
      ConnectionTask<Socket>? task;
      void Function()? stopWatching;
      try {
        final pending = task = await Socket.startConnect(addresses[i], t.port);
        stopWatching = abort?._watch(() => _give(pending));
        raw = await pending.socket.timeout(each);
      } catch (_) {
        if (task != null) _give(task);
      } finally {
        stopWatching?.call();
      }
    }
    if (raw == null) throw const NntpFailure(NntpResult.unreachable);
    if (abort?.aborted ?? false) {
      raw.destroy();
      throw const NntpFailure(NntpResult.unreachable);
    }
    final opened = raw;
    final unwatchSocket = abort?._watch(opened.destroy);
    Socket s = raw;
    if (!t.tls) unwatchSocket?.call();
    if (t.tls) {
      try {
        s = await SecureSocket.secure(raw, host: t.host.replaceAll(RegExp(r'^\[|\]$'), '')).timeout(readTimeout);
      } on TimeoutException {
        raw.destroy();
        throw const NntpFailure(NntpResult.unreachable);
      } on HandshakeException {
        raw.destroy();
        throw (abort?.aborted ?? false) ? const NntpFailure(NntpResult.unreachable) : const NntpFailure(NntpResult.tls);
      } on TlsException {
        raw.destroy();
        throw (abort?.aborted ?? false) ? const NntpFailure(NntpResult.unreachable) : const NntpFailure(NntpResult.tls);
      } catch (_) {
        raw.destroy();
        throw const NntpFailure(NntpResult.unreachable);
      } finally {
        unwatchSocket?.call();
      }
    }
    final session = NntpSession._(s)..readTimeout = readTimeout;
    final unwatch = abort?._watch(session.close);
    try {
      final greeting = await session.code();
      if (greeting != 200 && greeting != 201) throw const NntpFailure(NntpResult.refused);
      if (!t.anonymous) {
        session.send('AUTHINFO USER ${t.username}');
        var c = await session.code();
        if (c == 381) {
          session.send('AUTHINFO PASS ${t.password}');
          c = await session.code();
        }
        if (c == 502) throw const NntpFailure(NntpResult.refused);
        if (c != 281) throw const NntpFailure(NntpResult.auth);
      }
      return session;
    } catch (e) {
      session.close();
      if (e is NntpFailure) rethrow;
      if (e is TlsException || e is HandshakeException) throw const NntpFailure(NntpResult.tls);
      throw const NntpFailure(NntpResult.unreachable);
    } finally {
      unwatch?.call();
    }
  }

  static void _give(ConnectionTask<Socket> task) {
    task.cancel();
    unawaited(task.socket.then((s) => s.destroy(), onError: (Object _) {}));
  }
}

Future<NntpResult> testProvider(NntpTarget t, {required bool allowPrivate}) async {
  try {
    final addresses = await dialableAddresses(t.host, allowPrivate: allowPrivate);
    final s = await NntpSession.open(t, addresses);
    s.quit();
    return NntpResult.success;
  } on NntpFailure catch (f) {
    return f.result;
  } catch (_) {
    return NntpResult.unreachable;
  }
}
