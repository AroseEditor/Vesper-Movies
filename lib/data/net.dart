import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../core/platform/platform_detector.dart' show PlatformDetector;
import 'app_settings.dart';

const defaultImageUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

final _learnedImageReferers = <String, String>{};

void learnHotlinkReferer(String host, String referer) {
  final key = host.trim().toLowerCase();
  if (key.isEmpty || referer.trim().isEmpty) return;
  _learnedImageReferers[key] = referer;
}

Map<String, String>? learnedHotlinkHeaders(String url) {
  final host = Uri.tryParse(url)?.host.toLowerCase();
  if (host == null || host.isEmpty) return null;
  final referer = _learnedImageReferers[host];
  if (referer == null) return null;
  return {'Referer': referer, 'User-Agent': defaultImageUserAgent};
}

final http.Client netClient = IOClient(
  HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 20)
    ..connectionFactory = _connect,
);

http.Client resilientClient() => IOClient(resilientHttpClient());

HttpClient resilientHttpClient() => HttpClient()
  ..connectionTimeout = const Duration(seconds: 12)
  ..connectionFactory = _connect;

Future<T> withResilientHttp<T>(Future<T> Function() body) => HttpOverrides.runWithHttpOverrides(body, _Resilient());

class _Resilient extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => super.createHttpClient(context)
    ..connectionTimeout = const Duration(seconds: 12)
    ..connectionFactory = _connect;
}

class _Plain extends HttpOverrides {}

class _Encrypted extends HttpOverrides {
  _Encrypted(this._before);

  final HttpOverrides? _before;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final c = _before?.createHttpClient(context) ?? super.createHttpClient(context);
    return c..connectionFactory = (uri, proxyHost, proxyPort) => _connectWith(uri, proxyHost, proxyPort, resilient: false, context: context);
  }

  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      _before?.findProxyFromEnvironment(url, environment) ?? super.findProxyFromEnvironment(url, environment);
}

typedef SystemLookup = Future<List<InternetAddress>> Function(String host, {InternetAddressType type});

abstract final class EncryptedDns {
  static const off = '';
  static const cloudflare = 'cloudflare';
  static const google = 'google';
  static const quad9 = 'quad9';
  static const custom = 'custom';
  static const choices = [off, cloudflare, google, quad9, custom];

  static String label(String choice) => switch (choice) {
    cloudflare => 'Cloudflare 1.1.1.1',
    google => 'Google 8.8.8.8',
    quad9 => 'Quad9 9.9.9.9',
    custom => 'Custom',
    _ => 'Off',
  };

  static final presets = <String, Uri>{
    cloudflare: Uri.parse('https://1.1.1.1/dns-query'),
    google: Uri.parse('https://8.8.8.8/dns-query'),
    quad9: Uri.parse('https://9.9.9.9/dns-query'),
  };

  static String get choice {
    final c = AppSettings.dns.value;
    return choices.contains(c) ? c : off;
  }

  static Uri? get server {
    if (_adopted) return _adoptedServer;
    final c = AppSettings.dns.value;
    if (c != custom) return presets[c];
    final raw = AppSettings.dnsUrl.value;
    if (raw != _parsedFrom) {
      _parsedFrom = raw;
      _parsed = parseAddress(raw);
    }
    return _parsed;
  }

  static String? _parsedFrom;
  static Uri? _parsed;

  static String? carry() => server?.toString();

  static void adopt(String? carried) {
    _adopted = true;
    _adoptedServer = carried == null ? null : Uri.parse(carried);
  }

  static bool _adopted = false;
  static Uri? _adoptedServer;

  static bool get on => server != null;

  static Uri? parseAddress(String raw) {
    var t = raw.trim();
    if (t.isEmpty || t.length > 500 || t.contains(RegExp(r'\s'))) return null;
    final bare = t.startsWith('[') && t.endsWith(']') ? t.substring(1, t.length - 1) : t;
    final ip = InternetAddress.tryParse(bare);
    if (ip != null) return Uri(scheme: 'https', host: ip.address, path: '/dns-query');
    if (!t.contains('://')) t = 'https://$t';
    final u = Uri.tryParse(t);
    if (u == null || u.scheme != 'https' || u.host.isEmpty || u.userInfo.isNotEmpty) return null;
    final v = u.hasFragment ? u.removeFragment() : u;
    return v.path.isEmpty || v.path == '/' ? v.replace(path: '/dns-query') : v;
  }

  static Future<String?> problemWith(Uri server, {String name = 'example.com'}) async {
    try {
      final r = await _ask(server, name, _typeA);
      if (r.addresses.where((a) => !_unspecified(a)).isEmpty) return 'That server had no address for $name. Pick another server';
      return null;
    } on TlsException {
      return "That server's certificate isn't valid for its address";
    } on _NotDoh catch (e) {
      if (e.why == 'HTTP/2 only') return "That server takes DNS over HTTPS only over HTTP/2, which Vesper Movies can't use, and has no DNS over TLS. Pick another server";
      return "That address answered, but not as a DNS-over-HTTPS server. Check its path (often /dns-query)";
    } catch (_) {
      return "Couldn't reach that server. Check the address, or try again in a moment";
    }
  }

  static Future<String?> chooseCustom(String raw) async {
    final u = parseAddress(raw);
    if (u == null) return "That isn't a DNS-over-HTTPS address. It looks like https://dns.example.com/dns-query";
    final problem = await problemWith(u);
    if (problem != null) return problem;
    AppSettings.dnsUrl.set(u.toString());
    AppSettings.dns.set(custom);
    return null;
  }

  static Future<List<InternetAddress>> lookup(String host, {InternetAddressType type = InternetAddressType.any}) async {
    final s = server;
    if (s == null || _localName(host) || InternetAddress.tryParse(host) != null) return systemLookup(host, type: type);
    final a = await _answer(s, host);
    if (a == null || a.isEmpty) return systemLookup(host, type: type);
    return [for (final x in a) if (type == InternetAddressType.any || x.type == type) x];
  }

  static bool answered(String host) {
    final s = server;
    if (s == null) return false;
    final had = _answers['$s $host'];
    return had != null && had.addresses.isNotEmpty && had.until.isAfter(DateTime.now());
  }

  static String coverage({required bool media3, required bool tvPlayer}) {
    const own = "Vesper Movies's own requests (catalogues, addons, JS plugins, sources, subtitles, your account, Party, media servers)";
    const later = ' Changes apply from the next video, and fully after Vesper Movies restarts.';
    if (tvPlayer) {
      return 'Covers $own and the streams Vesper Movies relays to the TV. '
          "Not covered: videos the TV's own player fetches (they use the TV's DNS), torrents, Usenet downloads and voice chat audio.$later";
    }
    final device = Platform.isAndroid
        ? "use Private DNS in Android's settings"
        : Platform.isWindows
        ? "turn on DNS over HTTPS in Windows' network settings"
        : (Platform.isMacOS || Platform.isIOS)
        ? 'install an encrypted DNS profile'
        : "use your system's DNS settings";
    if (media3) {
      return 'Covers $own and the videos Media3 plays. '
          'Not covered: video files mpv plays straight from their host, torrents, Usenet downloads and voice chat audio. '
          'For the whole device, $device.$later';
    }
    return 'Covers $own and the streams Vesper Movies relays to its player. '
        'Not covered: video files the player opens straight from their host, torrents, Usenet downloads and voice chat audio. '
        'For the whole device, $device.$later';
  }

  static bool _started = false;
  static HttpOverrides? _before;
  static _Encrypted? _installed;

  static void start() {
    if (_started) return;
    _started = true;
    _before = HttpOverrides.current;
    _apply();
    AppSettings.dns.addListener(_apply);
    AppSettings.dnsUrl.addListener(_apply);
  }

  static void _apply() {
    forget();
    if (on) {
      if (_installed == null) HttpOverrides.global = _installed = _Encrypted(_before);
    } else if (_installed != null) {
      HttpOverrides.global = _before;
      _installed = null;
    }
  }

  @visibleForTesting
  static SystemLookup systemLookup = InternetAddress.lookup;

  @visibleForTesting
  static SecurityContext? serverTrust;

  @visibleForTesting
  static int dotPort = 853;

  @visibleForTesting
  static List<Uri> fallbackServers = [Uri.parse('https://cloudflare-dns.com/dns-query'), Uri.parse('https://1.1.1.1/dns-query')];

  @visibleForTesting
  static void forget() {
    _answers.clear();
    _down.clear();
    _bootstraps.clear();
    _viaDoh.clear();
    _overTls.clear();
    for (final c in _dohClients.values) {
      c.close(force: true);
    }
    _dohClients.clear();
  }
}

final _viaDoh = <String>{};

InternetAddress? _spelledOut(String host) {
  final m = RegExp(r'^(?:.*[.-])?(\d{1,3})[.-](\d{1,3})[.-](\d{1,3})[.-](\d{1,3})\.(?:sslip|nip)\.io$').firstMatch(host);
  return m == null ? null : InternetAddress.tryParse('${m[1]}.${m[2]}.${m[3]}.${m[4]}');
}

bool _localName(String host) {
  final h = host.toLowerCase();
  if (!h.contains('.')) return true;
  for (final end in const ['.local', '.lan', '.home', '.internal', '.intranet', '.localdomain', '.localhost', '.home.arpa', '.corp', '.private']) {
    if (h.endsWith(end)) return true;
  }
  return false;
}

Future<ConnectionTask<Socket>> _connect(Uri uri, String? proxyHost, int? proxyPort) => _connectWith(uri, proxyHost, proxyPort, resilient: true);

Future<ConnectionTask<Socket>> _connectWith(Uri uri, String? proxyHost, int? proxyPort, {required bool resilient, SecurityContext? context}) {
  if (proxyHost != null) return Socket.startConnect(proxyHost, proxyPort ?? 80);
  final host = uri.host.replaceFirst('%25', '%');
  final secure = uri.scheme == 'https' || uri.scheme == 'wss';
  final port = uri.hasPort && uri.port != 0 ? uri.port : (secure ? 443 : 80);
  final server = EncryptedDns.server;
  if (server == null && !resilient) {
    return secure ? SecureSocket.startConnect(host, port, context: context) : Socket.startConnect(host, port);
  }
  final literal = InternetAddress.tryParse(host) ?? (host == 'localhost' ? InternetAddress.loopbackIPv4 : null);
  final Future<Socket> socket;
  if (literal != null) {
    socket = _dial(literal, host, port, secure, const Duration(seconds: 8), context);
  } else if (server != null) {
    socket = _openEncrypted(server, host, port, secure, context);
  } else {
    socket = _openSystemFirst(host, port, secure);
  }
  return Future.value(ConnectionTask.fromSocket(socket, () {}));
}

Future<Socket> _openSystemFirst(String host, int port, bool secure) async {
  Object? error;
  final tried = <InternetAddress>{};
  if (!_viaDoh.contains(host)) {
    for (final a in await _system(host)) {
      tried.add(a);
      try {
        return await _dial(a, host, port, secure, const Duration(seconds: 5));
      } catch (e) {
        error = e;
      }
    }
    _viaDoh.add(host);
  }
  final spelled = _spelledOut(host);
  if (spelled != null && tried.add(spelled)) {
    try {
      return await _dial(spelled, host, port, secure, const Duration(seconds: 8));
    } catch (e) {
      error = e;
    }
  }
  for (final a in await _fallbackAnswer(host)) {
    if (!tried.add(a)) continue;
    try {
      return await _dial(a, host, port, secure, const Duration(seconds: 8));
    } catch (e) {
      error = e;
    }
  }
  throw error ?? SocketException('Could not reach $host');
}

Future<Socket> _openEncrypted(Uri server, String host, int port, bool secure, SecurityContext? context) async {
  Object? error;
  final tried = <InternetAddress>{};
  Future<Socket?> attempt(Iterable<InternetAddress> list, Duration timeout) async {
    for (final a in list) {
      if (!tried.add(a)) continue;
      try {
        return await _dial(a, host, port, secure, timeout, context);
      } catch (e) {
        error = e;
      }
    }
    return null;
  }

  if (!_localName(host)) {
    final s = await attempt(await _answer(server, host) ?? const [], const Duration(seconds: 5));
    if (s != null) return s;
  }
  final s = await attempt(await _system(host, onThisMachine: true), const Duration(seconds: 5));
  if (s != null) return s;
  final spelled = _spelledOut(host);
  if (spelled != null) {
    final s = await attempt([spelled], const Duration(seconds: 8));
    if (s != null) return s;
  }
  throw error ?? SocketException('Could not reach $host');
}

Future<Socket> _dial(InternetAddress a, String host, int port, bool secure, Duration timeout, [SecurityContext? context]) async {
  final s = await Socket.connect(a, port, timeout: timeout);
  if (!secure) return s;
  try {
    return await SecureSocket.secure(s, host: host, context: context).timeout(timeout);
  } catch (_) {
    s.destroy();
    rethrow;
  }
}

bool _sinkhole(InternetAddress a) => a.isLoopback || a.address == '0.0.0.0' || a.address == '::';

bool _unspecified(InternetAddress a) => a.address == '0.0.0.0' || a.address == '::';

Future<List<InternetAddress>> _system(String host, {bool onThisMachine = false}) async {
  bool no(InternetAddress a) => onThisMachine ? _unspecified(a) : _sinkhole(a);
  try {
    final all = await EncryptedDns.systemLookup(host).timeout(const Duration(seconds: 5));
    return [
      ...all.where((a) => a.type == InternetAddressType.IPv4 && !no(a)),
      ...all.where((a) => a.type == InternetAddressType.IPv6 && !no(a)),
    ];
  } catch (_) {
    return const [];
  }
}

Future<List<InternetAddress>> _fallbackAnswer(String host) async {
  for (final s in EncryptedDns.fallbackServers) {
    final a = await _answer(s, host);
    if (a != null && a.isNotEmpty) return a;
  }
  return const [];
}


const _typeA = 1;
const _typeAAAA = 28;

class _Kept {
  _Kept(this.addresses, this.until);

  final List<InternetAddress> addresses;
  final DateTime until;
}

final _answers = <String, _Kept>{};
final _asking = <String, Future<List<InternetAddress>?>>{};
final _down = <String, DateTime>{};

Future<List<InternetAddress>?> _answer(Uri server, String host) {
  final key = '$server $host';
  final now = DateTime.now();
  final had = _answers[key];
  if (had != null && had.until.isAfter(now)) return Future.value(had.addresses);
  final down = _down['$server'];
  if (down != null && down.isAfter(now)) return Future.value(null);
  final asking = _asking[key];
  if (asking != null) return asking;
  final next = _fetch(server, host, key);
  _asking[key] = next;
  return next.whenComplete(() => _asking.remove(key));
}

Future<List<InternetAddress>?> _fetch(Uri server, String host, String key) async {
  try {
    dnsQuery(host, _typeA);
  } on FormatException {
    return const [];
  }
  Future<DnsReply?> one(int type) => _ask(server, host, type).then<DnsReply?>((r) => r, onError: (Object _) => null);
  final replies = await Future.wait([one(_typeA), one(_typeAAAA)]);
  final v4 = replies[0], v6 = replies[1];
  if (v4 == null && v6 == null) {
    _down['$server'] = DateTime.now().add(const Duration(seconds: 30));
    return null;
  }
  final addresses = [
    for (final r in [v4, v6])
      if (r != null && r.rcode == 0) ...r.addresses.where((a) => !_unspecified(a)),
  ];
  final ttls = [for (final r in [v4, v6]) if (r != null && r.addresses.isNotEmpty) r.ttl];
  final seconds = addresses.isEmpty || ttls.isEmpty ? 60 : math.max(30, math.min(3600, ttls.reduce(math.min)));
  _answers[key] = _Kept(addresses, DateTime.now().add(Duration(seconds: seconds)));
  return addresses;
}

class _NotDoh implements Exception {
  const _NotDoh(this.why);
  final String why;
  @override
  String toString() => why;
}

Future<DnsReply> _ask(Uri server, String host, int type) async {
  final body = dnsQuery(host, type);
  if (_overTls.contains('$server')) return _askOverTls(server, body);
  final rq = await _dohClient(server).postUrl(server).timeout(const Duration(seconds: 6));
  rq.headers
    ..set(HttpHeaders.contentTypeHeader, 'application/dns-message')
    ..set(HttpHeaders.acceptHeader, 'application/dns-message');
  rq.contentLength = body.length;
  rq.add(body);
  final res = await rq.close().timeout(const Duration(seconds: 6));
  if (res.statusCode != HttpStatus.ok) {
    unawaited(res.drain<void>().catchError((Object _) {}));
    if (res.statusCode == HttpStatus.httpVersionNotSupported) {
      try {
        final r = await _askOverTls(server, body);
        _overTls.add('$server');
        return r;
      } catch (_) {
        throw const _NotDoh('HTTP/2 only');
      }
    }
    throw _NotDoh('HTTP ${res.statusCode}');
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in res.timeout(const Duration(seconds: 6))) {
    bytes.add(chunk);
    if (bytes.length > 65535) throw const _NotDoh('too long for a DNS message');
  }
  return parseDnsReply(bytes.takeBytes()) ?? (throw const _NotDoh('not a DNS message'));
}

final _overTls = <String>{};

Future<DnsReply> _askOverTls(Uri server, Uint8List query) async {
  final host = server.host;
  Object? error;
  Socket? s;
  for (final a in await _serverAddresses(host)) {
    try {
      s = await _dial(a, host, EncryptedDns.dotPort, true, const Duration(seconds: 5), EncryptedDns.serverTrust);
      break;
    } catch (e) {
      error = e;
    }
  }
  if (s == null) throw error ?? SocketException('No address for $host');
  try {
    s.add([query.length >> 8, query.length & 0xFF, ...query]);
    await s.flush();
    final got = BytesBuilder(copy: false);
    int? need;
    await for (final chunk in s.timeout(const Duration(seconds: 6))) {
      got.add(chunk);
      if (need == null && got.length >= 2) {
        final b = got.toBytes();
        need = (b[0] << 8) | b[1];
      }
      if (need != null && got.length >= need + 2) break;
    }
    final b = got.takeBytes();
    if (need == null || b.length < need + 2) throw const _NotDoh('cut short');
    return parseDnsReply(Uint8List.sublistView(b, 2, need + 2)) ?? (throw const _NotDoh('not a DNS message'));
  } finally {
    s.destroy();
  }
}

final _dohClients = <String, HttpClient>{};
final _bootstraps = <String, Future<List<InternetAddress>>>{};

Future<List<InternetAddress>> _serverAddresses(String host) async {
  final literal = InternetAddress.tryParse(host);
  if (literal != null) return [literal];
  final known = _bootstraps[host] ??= EncryptedDns.systemLookup(host).timeout(const Duration(seconds: 5));
  try {
    final at = [...(await known).where((a) => !_unspecified(a))];
    if (at.isEmpty) _bootstraps.remove(host);
    return at;
  } catch (_) {
    _bootstraps.remove(host);
    rethrow;
  }
}

HttpClient _dohClient(Uri server) => _dohClients['$server'] ??= HttpOverrides.runWithHttpOverrides(HttpClient.new, _Plain())
  ..connectionTimeout = const Duration(seconds: 5)
  ..idleTimeout = const Duration(seconds: 30)
  ..findProxy = ((_) => 'DIRECT')
  ..connectionFactory = (uri, _, _) async {
    final host = uri.host;
    final secure = uri.scheme == 'https';
    final port = uri.hasPort ? uri.port : (secure ? 443 : 80);
    final at = await _serverAddresses(host);
    Future<Socket> open() async {
      Object? error;
      for (final a in at) {
        try {
          return await _dial(a, host, port, secure, const Duration(seconds: 5), EncryptedDns.serverTrust);
        } catch (e) {
          error = e;
        }
      }
      throw error ?? SocketException('No address for $host');
    }

    return ConnectionTask.fromSocket(open(), () {});
  };

typedef DnsReply = ({int rcode, List<InternetAddress> addresses, int ttl});

@visibleForTesting
Uint8List dnsQuery(String host, int type) {
  final b = BytesBuilder();
  b.add(const [0, 0, 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0]);
  var length = 0;
  for (final label in host.split('.')) {
    if (label.isEmpty) continue;
    if (label.codeUnits.any((c) => c > 0x7E || c <= 0x20)) throw FormatException('Not a host name', host);
    final bytes = ascii.encode(label);
    if (bytes.length > 63) throw FormatException('A label longer than 63 letters', host);
    length += bytes.length + 1;
    b.addByte(bytes.length);
    b.add(bytes);
  }
  if (length == 0 || length > 254) throw FormatException('Not a host name', host);
  b.addByte(0);
  b.add([type >> 8, type & 0xFF, 0, 1]);
  return b.takeBytes();
}

@visibleForTesting
DnsReply? parseDnsReply(Uint8List m) {
  if (m.length < 12) return null;
  final d = ByteData.sublistView(m);
  final flags = d.getUint16(2);
  if ((flags & 0x8000) == 0) return null;
  final questions = d.getUint16(4), answers = d.getUint16(6);
  int skipName(int o) {
    for (;;) {
      if (o >= m.length) throw const FormatException('cut short');
      final len = m[o];
      if (len == 0) return o + 1;
      if ((len & 0xC0) == 0xC0) return o + 2;
      if ((len & 0xC0) != 0) throw const FormatException('not a label');
      o += len + 1;
    }
  }

  try {
    var o = 12;
    for (var i = 0; i < questions; i++) {
      o = skipName(o) + 4;
    }
    final v4 = <InternetAddress>[], v6 = <InternetAddress>[];
    int? ttl;
    for (var i = 0; i < answers; i++) {
      o = skipName(o);
      if (o + 10 > m.length) return null;
      final type = d.getUint16(o), klass = d.getUint16(o + 2), t = d.getUint32(o + 4), len = d.getUint16(o + 8);
      o += 10;
      if (o + len > m.length) return null;
      if (klass == 1 && ((type == _typeA && len == 4) || (type == _typeAAAA && len == 16))) {
        (len == 4 ? v4 : v6).add(InternetAddress.fromRawAddress(Uint8List.fromList(m.sublist(o, o + len))));
        ttl = ttl == null ? t : math.min(ttl, t);
      }
      o += len;
    }
    return (rcode: flags & 0x000F, addresses: [...v4, ...v6], ttl: ttl ?? 0);
  } on FormatException {
    return null;
  } on RangeError {
    return null;
  }
}

Future<Object?> decodeJsonBytes(Uint8List bytes) {
  if (bytes.length < (PlatformDetector.isTV() ? 32 : 96) * 1024) return Future.value(_utf8Json.convert(bytes));
  return Isolate.run(() => _utf8Json.convert(bytes));
}

final _utf8Json = utf8.decoder.fuse(json.decoder);
