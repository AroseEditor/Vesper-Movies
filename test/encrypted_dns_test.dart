import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:vyse_tv/data/app_settings.dart';
import 'package:vyse_tv/data/net.dart';
import 'package:vyse_tv/data/phone_edit/phone_settings.dart';
import 'package:vyse_tv/data/subtitles/subtitle_style.dart' show SubtitleStyle;
import 'package:vyse_tv/media_servers/utils/happy_eyeballs.dart';

const _caPem = '''
-----BEGIN CERTIFICATE-----
MIIDJTCCAg2gAwIBAgIUE5ngBIMs0FPkzRRdzC/g6FHBDQkwDQYJKoZIhvcNAQEL
BQAwGTEXMBUGA1UEAwwOVnlzZVRWIHRlc3QgQ0EwIBcNMjYxMTI5MTcxODE0WhgP
MjEyNjExMDUxNzE4MTRaMBkxFzAVBgNVBAMMDlZ5c2VUViB0ZXN0IENBMIIBIjAN
BgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAqAr98vmS2ZxB2Iz3HsinDnVZtdCP
YAiCmywdZWBfWr+VGSdgobPv2XK0TgleXDpjVhw2e1NPJWQngrflvhNefjT+pVQh
JpfavhlKE+TQhWubsOHhGPSCXehaRxX/bjhlOQb3RV8NeHroNpe5uhK8HSKHAS/F
Q42VN2df3UmebGnC0/JPB2DPSvRKVl0UXQXH/WpoYMehQ614ylHXa150W/opSVsa
eqLqgCqAzxg2/XMTOC0N/iq1sywdfjpydkFm/vnJiIcJjEyN440ODTcFtsyyP97m
smCQnzeNzJxb5CA9nPKvn1njXKnd4unDuvhZWbFlSgDkL5OV2x1g9I/csQIDAQAB
o2MwYTAdBgNVHQ4EFgQUVSz4QSrIb0uGzVwMlVbA+EvjxVMwHwYDVR0jBBgwFoAU
VSz4QSrIb0uGzVwMlVbA+EvjxVMwDwYDVR0TAQH/BAUwAwEB/zAOBgNVHQ8BAf8E
BAMCAQYwDQYJKoZIhvcNAQELBQADggEBAIeLqcyKL4gFctL30sir39i1u+fnjo4I
pzldlNtg26iremHi5+qKUFx8CJ8tCg8H36mU6L4YqhWMCw5lOsygpO1Ho9NDl0bE
yOsNdTnIiUXtP0YJy+SOTxkKkzZWZjIzcEa5ygUZKl/GDjh54/EFIIYj6qze61D3
JLEvrXk7h3TUQmdnq68Wkxuhr5/IN0+t5IqwEhBzj8W1ComKSgJZqbjNV1oe+01d
6964WXfTBxKnzXSKEr3ihGK3i1FgcyXuqJwBt/7i3YYEG+mWlQvDe/WVeGFd3hkU
0dq5UBJbSLsYJDAl0tCHmSjN3N5I/oP4idfM459kZ8XEAzcRQzIWycQ=
-----END CERTIFICATE-----
''';

const _serverPem = '''
-----BEGIN CERTIFICATE-----
MIIDVzCCAj+gAwIBAgIUZ345uJsxnVasx0ilM9dEVvn7tQgwDQYJKoZIhvcNAQEL
BQAwGTEXMBUGA1UEAwwOVnlzZVRWIHRlc3QgQ0EwIBcNMjYxMTI5MTcxODE0WhgP
MjEyNjExMDUxNzE4MTRaMBQxEjAQBgNVBAMMCWdvb2QudGVzdDCCASIwDQYJKoZI
hvcNAQEBBQADggEPADCCAQoCggEBAJ6tEWi9V4/mnT4n2CEUguSfnuYpzvLcp+kU
mm/FhMDXGuuogO/1O/mhfoR/fPN+qGge5QnxhYX14w4XS67Ya7kXsdkXZEqHAwhm
xvgwxmpcHItb3wiBM2TwSHj/ZxUuuyuLY0MNlTB8T5J5Okjd1lIOt/jGuxC/luUn
0lfIOKODpc8faFotBdcn27xmyzSU6yndS+ASzD9G2/bbo9c3yDs3i4vdTWVzuMyN
PAe/LWei6QT+McNhAsatJF4aFXY4FCAsXqq5ju5n2VlFzNAK8X4CEvXuOm0yi0kq
jzLSzJ/QA321OTXz9gxe+aM3ebb3JYnsbUtnrxUM8N7mJtCeNG0CAwEAAaOBmTCB
ljAJBgNVHRMEAjAAMA4GA1UdDwEB/wQEAwIFoDATBgNVHSUEDDAKBggrBgEFBQcD
ATAkBgNVHREEHTAbgglnb29kLnRlc3SCCGRvaC50ZXN0hwR/AAABMB0GA1UdDgQW
BBT3/PeGLuLnTlEzAM+BSh8Pp3DXuTAfBgNVHSMEGDAWgBRVLPhBKshvS4bNXAyV
VsD4S+PFUzANBgkqhkiG9w0BAQsFAAOCAQEAQNPhVB3YcanhzFh3S8ISCmHdOGzA
CWmOGXsWQpolDMJcsiljElqsvy3M95/DFLLVAjKurUf07zmRL3EdnY8J3inNoIhc
smi+Lh5yFcwFuSslJwK0ny8rA40I8DvyrcVxEoAAfmLm10iBe4v91gmsmEiZY/31
c5+pgAvr3dQm8yIxSAOtFgb+V10yd5Xrnjbnydz96gPSEAXBX1f1IQ01qeeGZJY7
UpHsMQGijWzKbtxfuoHAPR50ZZHkztMb2gyZWbOQlS6TZdVCzFcikN11AeWGOM8+
yk5AktpNmbPUInfjrVUm8N9ILiywJcgHok26cOkOLvuAPX5NrQum5XYQnw==
-----END CERTIFICATE-----
''';

const _keyKind = 'PRIVATE KEY';
const _serverKey = '''
-----BEGIN $_keyKind-----
MIIEvAIBADANBgkqhkiG9w0BAQEFAASCBKYwggSiAgEAAoIBAQCerRFovVeP5p0+
J9ghFILkn57mKc7y3KfpFJpvxYTA1xrrqIDv9Tv5oX6Ef3zzfqhoHuUJ8YWF9eMO
F0uu2Gu5F7HZF2RKhwMIZsb4MMZqXByLW98IgTNk8Eh4/2cVLrsri2NDDZUwfE+S
eTpI3dZSDrf4xrsQv5blJ9JXyDijg6XPH2haLQXXJ9u8Zss0lOsp3UvgEsw/Rtv2
26PXN8g7N4uL3U1lc7jMjTwHvy1noukE/jHDYQLGrSReGhV2OBQgLF6quY7uZ9lZ
RczQCvF+AhL17jptMotJKo8y0syf0AN9tTk18/YMXvmjN3m29yWJ7G1LZ68VDPDe
5ibQnjRtAgMBAAECggEAA5CUd+DrwFeIUtF8VonqbY50eGvvXUoTGku/MyGh24nk
Q0UULc/kRWBubOBHA1q7bSi8hoj+3JqV5kbPCXeNO/70nObx9tv/onGvU1DCibiA
tP90YZwyy7gQ42msJtqs6SExiAZxwpbDBuG4VdNosYvpGtVZddqICPqTDCvQXJlb
KEVgOBAN3rmLbmoc+H1pLYiLy3Rl3AejLH6X1iztVdvLVIHSIRUdOInmjvOBs4jT
eYOPlKTmppi33Xj2yQaVGgZgBH74iPWhu2TdmKtXdM7QJNLXNRN//rkOoCphx8yF
MdOGJsDE3G47RVhPAWcy6rTDWOp1fvPk0I8ZVNPVtQKBgQDKNduYa7JhI4m6e3yv
wYfehrr32yB91QRyxpJ7hqPDNAYnGY0LJQSASufnP+fPmRPjRoAM/T95YOs+Ndsf
wX9rVZjKnGhAc03enYPQPk6qlAX2Y6M2qCtaQGOnrZAjJpRFiDWaFBtA7rjVHvA3
WfHXN7hulI5zz+zkfPWkYgMZIwKBgQDI4prWdmaaBJIbAFALz9VLLvn9i8fxQqVP
Qi1lYnhmm8ZA3a7oyBJRx0pDL+weKXX7qIVBixqleoAJXMkWKgWpyXNJ1ZQvQPDT
M6BuP2NZB2FuLm8s0XtifdfEearhMpafAdWij7+e8PKGbFteHgr89vmfQWbPG2K9
igDfaMf9LwKBgCa+bQXmVLZSBdiqQni2fx7+96H35WDWyNRpAbYTVRtYw3kIZ0Lk
Y9llAMwJLZRUQ0A/yNc0Ss4p6MjxrruF6rEZJH5lu3/l19y4l4H1/kKmvAG6k5Is
ZKoVPkLpeX2SrcQo1gRgp9woIVgMZoBkhnbzIS5m3miIRV5+Jt7JPMi7AoGAUN0O
8ReWM5d1bNMSZb7SoEIXtZ1n7dEjFCWSeoZJ6xv3kTLrbp7i6PJtDWCkDnwoFxZ+
FaU2I7iNA7fK5lYiE3eZJfaIgQEGMC5O/TIc/sB+0sh0TjlBDqOTkG5df+tKQFWP
trFgtE1PgxbpLJixWaTdVOMRzHq8o4mC0muuXVcCgYBl74XkUGaeeRQtKg3Bv9/r
P44oZt7nPS7b+L+h5R1UKH26W9FeEH0PfsWyalfXD9DUCjzsLvGFpzFQ/NJXONL4
LAMYzR7SGSy2qEvrlG4+V1V1M/gbtgtR/PIxQORYSMhy1HdMrifNT7xynyn9Lmko
lx8H+2yrTyLsQDsc1Jv3FQ==
-----END $_keyKind-----
''';

final _local4 = InternetAddress.loopbackIPv4;
final _local6 = InternetAddress.loopbackIPv6;

Uint8List _u32(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v);

Uint8List _reply(Uint8List query, Map<String, List<InternetAddress>> records, {int ttl = 300}) {
  final (name, type, end) = _question(query);
  final question = query.sublist(12, end);
  final all = records[name];
  final match = [for (final a in all ?? const <InternetAddress>[]) if ((type == 1) == (a.type == InternetAddressType.IPv4)) a];
  final count = match.isEmpty ? 0 : match.length + 1;
  final b = BytesBuilder()
    ..add([query[0], query[1], 0x81, 0x80 | (all == null ? 3 : 0), 0, 1, 0, count, 0, 0, 0, 0])
    ..add(question);
  if (match.isNotEmpty) {
    final target = [4, ...'edge'.codeUnits, 3, ...'cdn'.codeUnits, 4, ...'test'.codeUnits, 0];
    b
      ..add([0xC0, 12, 0, 5, 0, 1])
      ..add(_u32(ttl * 2))
      ..add([0, target.length, ...target]);
    final at = 12 + question.length + 12;
    for (final a in match) {
      b
        ..add([0xC0 | (at >> 8), at & 0xFF, 0, type, 0, 1])
        ..add(_u32(ttl))
        ..add([0, a.rawAddress.length, ...a.rawAddress]);
    }
  }
  return b.takeBytes();
}

(String, int, int) _question(Uint8List m) {
  var o = 12;
  final labels = <String>[];
  while (m[o] != 0) {
    labels.add(String.fromCharCodes(m.sublist(o + 1, o + 1 + m[o])));
    o += m[o] + 1;
  }
  return (labels.join('.'), (m[o + 1] << 8) | m[o + 2], o + 5);
}

void main() {
  late HttpServer doh, app, tls;
  late SecureServerSocket dot;
  var h2Refused = 0;
  final dotAsked = <String>[];
  final dohAsked = <String>[];
  final systemAsked = <String>[];
  final dohRecords = <String, List<InternetAddress>>{
    'app.test': [_local4],
    'good.test': [_local4, _local6],
    'bad.test': [_local4],
    'blocked.test': [_local4],
    'example.com': [_local4],
  };
  final systemRecords = <String, List<InternetAddress>>{
    'app.test': [_local4],
    'nas.local': [_local4],
    'nas': [_local4],
    'printer.example.net': [_local4],
    'doh.test': [_local4],
    'blocked.test': [InternetAddress.anyIPv4],
  };
  final trust = SecurityContext(withTrustedRoots: false)..setTrustedCertificatesBytes(utf8.encode(_caPem));

  Future<List<InternetAddress>> fakeSystem(String host, {InternetAddressType type = InternetAddressType.any}) async {
    systemAsked.add(host);
    final r = systemRecords[host];
    if (r == null) throw SocketException("Failed host lookup: '$host'");
    return [for (final a in r) if (type == InternetAddressType.any || a.type == type) a];
  }

  Future<String> get(HttpClient c, String url) async {
    final rq = await c.getUrl(Uri.parse(url));
    final rs = await rq.close();
    return utf8.decodeStream(rs);
  }

  void useDoh() {
    AppSettings.dns.value = EncryptedDns.custom;
    AppSettings.dnsUrl.value = 'https://127.0.0.1:${doh.port}/dns-query';
  }

  setUpAll(() async {
    final serverContext = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(_serverPem))
      ..usePrivateKeyBytes(utf8.encode(_serverKey));
    doh = await HttpServer.bindSecure(_local4, 0, serverContext);
    doh.listen((req) async {
      final bytes = await req.fold<BytesBuilder>(BytesBuilder(), (b, d) => b..add(d)).then((b) => b.takeBytes());
      final res = req.response;
      if (req.uri.path == '/h2-only') {
        h2Refused++;
        res.statusCode = HttpStatus.httpVersionNotSupported;
        return res.close();
      }
      if (req.uri.path != '/dns-query') {
        res.statusCode = HttpStatus.notFound;
        return res.close();
      }
      if (req.method != 'POST' || req.headers.contentType?.mimeType != 'application/dns-message') {
        res.statusCode = HttpStatus.badRequest;
        return res.close();
      }
      final (name, type, _) = _question(bytes);
      dohAsked.add('$name ${type == 1 ? 'A' : 'AAAA'}');
      res.headers.contentType = ContentType('application', 'dns-message');
      res.add(_reply(bytes, dohRecords));
      await res.close();
    });
    app = await HttpServer.bind(_local4, 0);
    app.listen((req) => req.response
      ..write('app')
      ..close());
    tls = await HttpServer.bindSecure(_local4, 0, serverContext);
    tls.listen((req) => req.response
      ..write('tls')
      ..close());
    dot = await SecureServerSocket.bind(_local4, 0, serverContext);
    dot.listen((s) {
      var held = <int>[];
      s.listen((chunk) {
        held = [...held, ...chunk];
        while (held.length >= 2 && held.length >= ((held[0] << 8) | held[1]) + 2) {
          final n = (held[0] << 8) | held[1];
          final q = Uint8List.fromList(held.sublist(2, n + 2));
          held = held.sublist(n + 2);
          final (name, type, _) = _question(q);
          dotAsked.add('$name ${type == 1 ? 'A' : 'AAAA'}');
          final r = _reply(q, dohRecords);
          s.add([r.length >> 8, r.length & 0xFF, ...r]);
        }
      }, onError: (Object _) {}, cancelOnError: true);
    }, onError: (Object _) {});
    EncryptedDns.dotPort = dot.port;
    EncryptedDns.systemLookup = fakeSystem;
    EncryptedDns.serverTrust = trust;
    EncryptedDns.fallbackServers = [Uri.parse('https://127.0.0.1:${doh.port}/dns-query')];
  });

  tearDownAll(() async {
    AppSettings.dns.value = EncryptedDns.off;
    EncryptedDns.forget();
    await doh.close(force: true);
    await app.close(force: true);
    await tls.close(force: true);
    await dot.close();
  });

  setUp(() {
    AppSettings.dns.value = EncryptedDns.off;
    AppSettings.dnsUrl.value = '';
    EncryptedDns.forget();
    dohAsked.clear();
    dotAsked.clear();
    systemAsked.clear();
    h2Refused = 0;
  });

  test('a server that takes DoH only over HTTP/2 (Quad9) is asked over DNS over TLS instead', () async {
    AppSettings.dns.value = EncryptedDns.custom;
    AppSettings.dnsUrl.value = 'https://127.0.0.1:${doh.port}/h2-only';
    expect((await EncryptedDns.lookup('good.test')).map((a) => a.address), ['127.0.0.1', '::1']);
    expect(dotAsked, unorderedEquals(['good.test A', 'good.test AAAA']));
    expect(h2Refused, 2);
    expect((await EncryptedDns.lookup('app.test')).single, _local4);
    expect(await EncryptedDns.problemWith(EncryptedDns.server!), isNull);
    expect(h2Refused, 2);
    expect(dotAsked, hasLength(5));
    expect(systemAsked, isEmpty);
  });

  test('wire format: the question, and a reply with a CNAME and compressed names', () {
    final q = dnsQuery('good.test', 28);
    expect(q, [0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 4, ...'good'.codeUnits, 4, ...'test'.codeUnits, 0, 0, 28, 0, 1]);
    expect(dnsQuery('good.test.', 1).length, dnsQuery('good.test', 1).length);

    final r = parseDnsReply(_reply(q, dohRecords))!;
    expect(r.rcode, 0);
    expect(r.addresses, [_local6]);
    expect(r.ttl, 300);

    final a = parseDnsReply(_reply(dnsQuery('good.test', 1), dohRecords))!;
    expect(a.addresses, [_local4]);

    final nx = parseDnsReply(_reply(dnsQuery('nope.test', 1), dohRecords))!;
    expect(nx.rcode, 3);
    expect(nx.addresses, isEmpty);

    expect(parseDnsReply(q), isNull, reason: 'a question is not a reply');
    final whole = _reply(q, dohRecords);
    expect(parseDnsReply(whole.sublist(0, whole.length - 3)), isNull, reason: 'cut short');
    expect(() => dnsQuery('bücher.de', 1), throwsFormatException);
    expect(() => dnsQuery('${'a' * 64}.test', 1), throwsFormatException);
  });

  test('presets are addressed by number; a custom address is read as typed', () {
    for (final (choice, url) in [
      (EncryptedDns.cloudflare, 'https://1.1.1.1/dns-query'),
      (EncryptedDns.google, 'https://8.8.8.8/dns-query'),
      (EncryptedDns.quad9, 'https://9.9.9.9/dns-query'),
    ]) {
      AppSettings.dns.value = choice;
      expect(EncryptedDns.server.toString(), url);
      expect(InternetAddress.tryParse(EncryptedDns.server!.host), isNotNull, reason: 'nothing to look up first');
      expect(EncryptedDns.on, isTrue);
    }
    AppSettings.dns.value = EncryptedDns.off;
    expect(EncryptedDns.server, isNull);
    expect(EncryptedDns.on, isFalse);
    AppSettings.dns.value = 'something old';
    expect(EncryptedDns.choice, EncryptedDns.off);
    expect(EncryptedDns.server, isNull);

    AppSettings.dns.value = EncryptedDns.custom;
    expect(EncryptedDns.server, isNull, reason: 'Custom with no address is off');
    AppSettings.dnsUrl.value = 'https://dns.example.com/q';
    expect(EncryptedDns.server.toString(), 'https://dns.example.com/q');

    String? read(String typed) => EncryptedDns.parseAddress(typed)?.toString();
    expect(read('9.9.9.9'), 'https://9.9.9.9/dns-query');
    expect(read('[2620:fe::fe]'), 'https://[2620:fe::fe]/dns-query');
    expect(read('dns.example.com'), 'https://dns.example.com/dns-query');
    expect(read('https://dns.example.com/'), 'https://dns.example.com/dns-query');
    expect(read(' https://dns.nextdns.io/abc123 '), 'https://dns.nextdns.io/abc123');
    expect(read('http://dns.example.com/dns-query'), isNull, reason: 'plain http would say every name to anyone on the way');
    expect(read('not an address'), isNull);
    expect(read(''), isNull);
  });

  test('on: names are asked of the chosen server first (A and AAAA), and kept for their TTL', () async {
    useDoh();
    expect((await EncryptedDns.lookup('good.test')).map((a) => a.address), ['127.0.0.1', '::1']);
    expect((await EncryptedDns.lookup('good.test', type: InternetAddressType.IPv6)).map((a) => a.address), ['::1']);
    expect(dohAsked, unorderedEquals(['good.test A', 'good.test AAAA']), reason: 'the second answer was the kept one');
    expect(systemAsked, isEmpty);

    final c = resilientHttpClient();
    expect(await get(c, 'http://app.test:${app.port}/'), 'app');
    c.close(force: true);
    expect(dohAsked, containsAll(['app.test A', 'app.test AAAA']));
    expect(systemAsked, isEmpty, reason: "the network's DNS never heard of app.test");
  });

  test('a custom server named by its host name is looked up once, by the system', () async {
    AppSettings.dns.value = EncryptedDns.custom;
    AppSettings.dnsUrl.value = 'https://doh.test:${doh.port}/dns-query';
    await Future.wait([EncryptedDns.lookup('good.test'), EncryptedDns.lookup('app.test')]);
    await EncryptedDns.lookup('bad.test');
    expect(dohAsked, hasLength(6));
    expect(systemAsked, ['doh.test']);
  });

  test("this network's own names, and names the server has no answer for, are the system's", () async {
    useDoh();
    expect((await EncryptedDns.lookup('nas.local')).single, _local4);
    expect((await EncryptedDns.lookup('nas')).single, _local4);
    expect(dohAsked, isEmpty, reason: 'a .local name or a single word never goes to a public server');
    expect((await EncryptedDns.lookup('printer.example.net')).single, _local4);
    expect(dohAsked, unorderedEquals(['printer.example.net A', 'printer.example.net AAAA']));
    expect(systemAsked, ['nas.local', 'nas', 'printer.example.net']);

    final c = resilientHttpClient();
    expect(await get(c, 'http://nas.local:${app.port}/'), 'app');
    c.close(force: true);
  });

  test("a server that can't be reached leaves names to the system, and is left alone for a while", () async {
    final gone = await ServerSocket.bind(_local4, 0);
    final port = gone.port;
    await gone.close();
    AppSettings.dns.value = EncryptedDns.custom;
    AppSettings.dnsUrl.value = 'https://127.0.0.1:$port/dns-query';

    final c = resilientHttpClient();
    expect(await get(c, 'http://app.test:${app.port}/'), 'app');
    c.close(force: true);
    expect(systemAsked, ['app.test']);

    final clock = Stopwatch()..start();
    expect((await EncryptedDns.lookup('app.test')).single, _local4);
    expect(clock.elapsed, lessThan(const Duration(seconds: 1)), reason: 'not asked again so soon');

    expect(await EncryptedDns.problemWith(EncryptedDns.server!), startsWith("Couldn't reach that server"));
  });

  test("another isolate (a JS plugin's engine) reads none of the settings; the carried setting reaches it", () async {
    useDoh();
    final carried = EncryptedDns.carry();
    expect(carried, 'https://127.0.0.1:${doh.port}/dns-query');
    expect(await _inAnotherIsolate(null, app.port, adopt: false), ['off', 'refused']);
    expect(dohAsked, isEmpty);
    expect(await _inAnotherIsolate(carried, app.port), ['on', 'app']);
    expect(dohAsked, containsAll(['app.test A', 'app.test AAAA']));
    expect(systemAsked, isEmpty, reason: "the test isolate's system stand-in wasn't asked either");
  });

  test('TLS is checked against the real host name, not the address the server gave', () async {
    useDoh();
    EncryptedDns.start();
    expect(HttpOverrides.current, isNotNull);
    final c = HttpClient(context: trust);
    expect(await get(c, 'https://good.test:${tls.port}/'), 'tls');
    await expectLater(get(c, 'https://bad.test:${tls.port}/'), throwsA(isA<HandshakeException>()));
    c.close(force: true);
    expect(dohAsked, containsAll(['good.test A', 'bad.test A']));

    AppSettings.dns.value = EncryptedDns.off;
    expect(HttpOverrides.current, isNull);
    AppSettings.dns.value = EncryptedDns.cloudflare;
    expect(HttpOverrides.current, isNotNull);
    AppSettings.dns.value = EncryptedDns.off;
    expect(HttpOverrides.current, isNull);
  });

  test("off: the system's DNS as before, and Cloudflare only for a name the network sinkholes", () async {
    expect(EncryptedDns.on, isFalse);
    expect(HttpOverrides.current, isNull, reason: "every other client is the SDK's own");
    expect((await EncryptedDns.lookup('app.test')).single, _local4);
    expect(systemAsked, ['app.test']);
    expect(dohAsked, isEmpty);

    final c = resilientHttpClient();
    expect(await get(c, 'http://blocked.test:${app.port}/'), 'app');
    c.close(force: true);
    expect(systemAsked, ['app.test', 'blocked.test']);
    expect(dohAsked, contains('blocked.test A'));
    final again = resilientHttpClient();
    expect(await get(again, 'http://blocked.test:${app.port}/'), 'app');
    again.close(force: true);
    expect(systemAsked, ['app.test', 'blocked.test']);
    expect(dohAsked.where((q) => q.startsWith('blocked.test')), hasLength(2));
  });

  test('a proxy the client was told to use is dialled, and names are left to it', () async {
    useDoh();
    final asked = <String>[];
    final proxy = await HttpServer.bind(_local4, 0);
    proxy.listen((req) {
      asked.add('${req.uri}');
      req.response
        ..write('via proxy')
        ..close();
    });
    final c = resilientHttpClient()..findProxy = (_) => 'PROXY 127.0.0.1:${proxy.port}';
    expect(await get(c, 'http://far.example.org/x'), 'via proxy');
    c.close(force: true);
    await proxy.close(force: true);
    expect(asked.single, contains('far.example.org/x'));
    expect(dohAsked, isEmpty);
    expect(systemAsked, isEmpty);
  });

  test("media servers: the race runs on the chosen server's addresses, a LAN name on the system's", () async {
    useDoh();
    final c = HttpClient()..connectionFactory = happyEyeballsConnectionFactory;
    expect(await get(c, 'http://app.test:${app.port}/'), 'app');
    expect(dohAsked, containsAll(['app.test A', 'app.test AAAA']));
    expect(systemAsked, isEmpty);
    expect(await get(c, 'http://nas.local:${app.port}/'), 'app');
    expect(systemAsked, isNotEmpty);
    expect(systemAsked, everyElement('nas.local'));
    c.close(force: true);
  });

  test('the phone page: Encrypted DNS and its server; and frame timing and the renderer', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final items = phoneSections(fonts: const [SubtitleStyle.defaultFont]).expand((s) => s.items).toList();
    debugDefaultTargetPlatformOverride = null;
    PhoneItem item(String id) => items.firstWhere((i) => i.id == id);

    final dns = item('device.dns');
    expect(dns.kind, 'select');
    expect((dns.toJson()['options'] as List).map((o) => (o as Map)['v']), EncryptedDns.choices);
    expect((await dns.take({'v': EncryptedDns.cloudflare}))?.what, 'Encrypted DNS: Cloudflare 1.1.1.1');
    expect(AppSettings.dns.value, EncryptedDns.cloudflare);
    expect((await dns.take({'v': EncryptedDns.custom}))?.note?.bad, isTrue, reason: 'no address of its own yet');
    expect(AppSettings.dns.value, EncryptedDns.cloudflare);
    expect(await dns.take({'v': 'nonsense'}), isNull);

    final address = item('device.dns.url');
    expect((await address.take({'v': 'https://127.0.0.1:${doh.port}/nope'}))?.note?.bad, isTrue);
    expect(AppSettings.dns.value, EncryptedDns.cloudflare);
    final took = await address.take({'v': 'https://127.0.0.1:${doh.port}/dns-query'});
    expect(took?.note?.bad, isFalse);
    expect(AppSettings.dns.value, EncryptedDns.custom);
    expect(AppSettings.dnsUrl.value, 'https://127.0.0.1:${doh.port}/dns-query');

    expect((await item('device.frameTiming').take({'v': true}))?.what, 'Show frame timing: on');
    expect(AppSettings.frameTiming.value, isTrue);
    AppSettings.frameTiming.value = false;
    final renderer = item('device.renderer');
    expect(renderer.toJson()['value'], '');
    expect((await renderer.take({'v': 'skia'}))?.what, 'Renderer: Skia');
    expect(AppSettings.renderer.value, 'skia');
    expect(await renderer.take({'v': 'vulkan'}), isNull);
    AppSettings.renderer.value = '';
  });

  test('Check and save: a server that answers is saved and used; one that does not, is not', () async {
    expect(await EncryptedDns.chooseCustom('https://127.0.0.1:${doh.port}/dns-query'), isNull);
    expect(AppSettings.dns.value, EncryptedDns.custom);
    expect(AppSettings.dnsUrl.value, 'https://127.0.0.1:${doh.port}/dns-query');
    expect(dohAsked, ['example.com A']);

    AppSettings.dns.value = EncryptedDns.off;
    AppSettings.dnsUrl.value = '';
    expect(await EncryptedDns.chooseCustom('https://127.0.0.1:${doh.port}/not-dns'), isNotNull);
    expect(await EncryptedDns.chooseCustom('http://127.0.0.1:${doh.port}/dns-query'), startsWith("That isn't"));
    expect(AppSettings.dns.value, EncryptedDns.off);
    expect(AppSettings.dnsUrl.value, '');
  });
}

Future<List<String>> _inAnotherIsolate(String? carried, int appPort, {bool adopt = true}) async {
  final port = ReceivePort();
  await Isolate.spawn(_otherIsolate, (port.sendPort, carried, appPort, adopt));
  return (await port.first as List).cast<String>();
}

Future<void> _otherIsolate((SendPort, String?, int, bool) m) async {
  final (reply, carried, appPort, adopt) = m;
  if (adopt) EncryptedDns.adopt(carried);
  final on = EncryptedDns.on ? 'on' : 'off';
  EncryptedDns.serverTrust = SecurityContext(withTrustedRoots: false)..setTrustedCertificatesBytes(utf8.encode(_caPem));
  EncryptedDns.fallbackServers = [];
  String body;
  try {
    body = (await netClient.get(Uri.parse('http://app.test:$appPort/')).timeout(const Duration(seconds: 20))).body;
  } catch (_) {
    body = 'refused';
  }
  reply.send([on, body]);
}
