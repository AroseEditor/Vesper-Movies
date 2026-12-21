
import 'dart:convert';
import 'dart:typed_data';

enum TgChatKind { channel, group, person, bot, saved }

class TgChat {
  const TgChat({
    required this.key,
    required this.kind,
    required this.title,
    this.username,
    this.unread = 0,
    this.preview,
    this.hasPhoto = false,
  });

  final String key;
  final TgChatKind kind;
  final String title;

  final String? username;
  final int unread;

  final Uint8List? preview;

  final bool hasPhoto;

  String get initials {
    final words = title.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty && RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(w)).toList();
    if (words.isEmpty) return '?';
    String first(String w) => String.fromCharCodes(w.runes.where((r) => RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(String.fromCharCode(r))).take(1));
    final a = first(words.first);
    final b = words.length > 1 ? first(words.last) : '';
    return (a + b).toUpperCase();
  }

  String get kindLabel => switch (kind) {
        TgChatKind.channel => 'Channel',
        TgChatKind.group => 'Group',
        TgChatKind.person => 'Person',
        TgChatKind.bot => 'Bot',
        TgChatKind.saved => 'Saved Messages',
      };
}

class TgVideo {
  const TgVideo({
    required this.chatKey,
    required this.chatTitle,
    required this.messageId,
    required this.size,
    required this.date,
    this.fileName = '',
    this.caption = '',
    this.mime = '',
    this.duration,
    this.width = 0,
    this.height = 0,
    this.preview,
    this.hasThumb = false,
  });

  final String chatKey;
  final String chatTitle;
  final int messageId;

  final int size;
  final DateTime date;
  final String fileName;
  final String caption;
  final String mime;
  final Duration? duration;
  final int width, height;

  final Uint8List? preview;

  final bool hasThumb;

  String get id => '$chatKey/$messageId';

  String get title => tgTitle(caption: caption, fileName: fileName, messageId: messageId);

  String get subtitle {
    if (tgNameWithoutEnding(fileName).isEmpty) return '';
    return title != tgTitle(caption: '', fileName: fileName, messageId: messageId) ? fileName : '';
  }

  String get quality => tgQuality(width, height);

  String get ending => tgEnding(fileName, mime);
}

String tgTitle({required String caption, required String fileName, required int messageId}) {
  for (final raw in caption.split('\n')) {
    var line = raw.trim();
    if (line.isEmpty) continue;
    final words = line.replaceAll(RegExp(r'https?://\S+|t\.me/\S+|[#@]\w+'), ' ').trim();
    if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(words)) continue;
    if (line.length > 140) line = '${line.substring(0, 137).trimRight()}…';
    return line;
  }
  final n = tgNameWithoutEnding(fileName).replaceAll(RegExp(r'[._]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (n.isNotEmpty) return n;
  return 'Video $messageId';
}

String tgNameWithoutEnding(String fileName) => fileName.trim().replaceFirst(RegExp(r'\.[A-Za-z0-9]{2,5}$'), '');

const _videoEndings = {'mkv', 'mp4', 'm4v', 'avi', 'mov', 'webm', 'ts', 'm2ts', 'mts', 'wmv', 'flv', 'mpg', 'mpeg', '3gp', 'ogv', 'vob', 'rmvb', 'divx', 'hevc'};

String tgEnding(String fileName, String mime) {
  final m = RegExp(r'\.([A-Za-z0-9]{2,5})$').firstMatch(fileName.trim());
  final own = m?.group(1)?.toLowerCase();
  if (own != null && _videoEndings.contains(own)) return own;
  final t = mime.toLowerCase();
  if (t.contains('matroska')) return 'mkv';
  if (t.contains('webm')) return 'webm';
  if (t.contains('quicktime')) return 'mov';
  if (t.contains('x-msvideo') || t.contains('avi')) return 'avi';
  if (t.contains('mp2t')) return 'ts';
  if (t.contains('x-flv')) return 'flv';
  if (t.contains('wmv') || t.contains('ms-asf')) return 'wmv';
  if (t.contains('mpeg') && !t.contains('mp4')) return 'mpg';
  return 'mp4';
}

bool tgIsVideoFile({required String mime, required String fileName, bool round = false, bool animated = false}) {
  if (round || animated) return false;
  final t = mime.toLowerCase();
  if (t.startsWith('video/') || t == 'application/x-matroska' || t == 'application/mp4') return true;
  final m = RegExp(r'\.([A-Za-z0-9]{2,5})$').firstMatch(fileName.trim());
  return m != null && _videoEndings.contains(m.group(1)!.toLowerCase());
}

String tgQuality(int w, int h) {
  if (w <= 0 || h <= 0) return '';
  final short = w < h ? w : h;
  final long = w < h ? h : w;
  if (long >= 3400 || short >= 2000) return '4K';
  if (long >= 2400 || short >= 1400) return '1440p';
  if (long >= 1800 || short >= 1000) return '1080p';
  if (long >= 1200 || short >= 700) return '720p';
  if (short >= 460) return '480p';
  return '${short}p';
}

String tgSize(int bytes) {
  if (bytes <= 0) return '';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v >= 100 || i == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(1)} ${units[i]}';
}

String tgDuration(Duration? d) {
  if (d == null || d <= Duration.zero) return '';
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

class TgLink {
  const TgLink({this.username, this.channelId, required this.messageId});

  final String? username;

  final int? channelId;
  final int messageId;

  bool get isPrivate => channelId != null;

  String get url => channelId != null ? 'https://t.me/c/$channelId/$messageId' : 'https://t.me/$username/$messageId';

  @override
  bool operator ==(Object other) => other is TgLink && other.username == username && other.channelId == channelId && other.messageId == messageId;

  @override
  int get hashCode => Object.hash(username, channelId, messageId);

  @override
  String toString() => url;

  static const _notChats = {'joinchat', 'addstickers', 'addemoji', 'addtheme', 'addlist', 'proxy', 'socks', 'share', 'iv', 'login', 'invoice', 'setlanguage', 'confirmphone', 'contact', 'boost', 'giftcode', 'm', 'nft'};

  static TgLink? parse(String text) {
    final t = text.trim();
    if (t.isEmpty || t.contains(RegExp(r'\s'))) return null;
    if (t.toLowerCase().startsWith('tg://')) return _tg(t);
    var s = t.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
    final host = s.split('/').first.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
    if (host != 't.me' && host != 'telegram.me' && host != 'telegram.dog') return null;
    final slash = s.indexOf('/');
    s = slash < 0 ? '' : s.substring(slash + 1);
    s = s.split('?').first.split('#').first;
    var parts = [for (final p in s.split('/')) if (p.isNotEmpty) p];
    if (parts.isNotEmpty && parts.first == 's') parts = parts.sublist(1);
    if (parts.length < 2) return null;
    if (parts.first == 'c') {
      if (parts.length < 3) return null;
      final id = int.tryParse(parts[1]);
      final post = int.tryParse(parts.last);
      if (id == null || id <= 0 || post == null || post <= 0) return null;
      return TgLink(channelId: id, messageId: post);
    }
    final name = parts.first;
    if (!_name(name)) return null;
    final post = int.tryParse(parts.last);
    if (post == null || post <= 0) return null;
    return TgLink(username: name, messageId: post);
  }

  static bool _name(String n) => RegExp(r'^[A-Za-z][A-Za-z0-9_]{2,63}$').hasMatch(n) && !_notChats.contains(n.toLowerCase());

  static TgLink? _tg(String t) {
    final uri = Uri.tryParse(t);
    if (uri == null) return null;
    final q = uri.queryParameters;
    final post = int.tryParse(q['post'] ?? '');
    if (post == null || post <= 0) return null;
    switch (uri.host.toLowerCase()) {
      case 'resolve':
        final name = q['domain'] ?? '';
        return _name(name) ? TgLink(username: name, messageId: post) : null;
      case 'privatepost':
        final id = int.tryParse(q['channel'] ?? '');
        return id == null || id <= 0 ? null : TgLink(channelId: id, messageId: post);
    }
    return null;
  }
}

class TgProxy {
  const TgProxy.mtproto({required this.host, required this.port, required String this.secret})
      : kind = TgProxyKind.mtproto,
        user = null,
        pass = null;
  const TgProxy.socks5({required this.host, required this.port, this.user, this.pass})
      : kind = TgProxyKind.socks5,
        secret = null;

  final TgProxyKind kind;
  final String host;
  final int port;

  final String? secret;
  final String? user, pass;

  String get label => '${kind == TgProxyKind.mtproto ? 'MTProxy' : 'SOCKS5'} · $host:$port';

  String get link => kind == TgProxyKind.mtproto
      ? 'tg://proxy?server=${Uri.encodeQueryComponent(host)}&port=$port&secret=${Uri.encodeQueryComponent(secret!)}'
      : 'tg://socks?server=${Uri.encodeQueryComponent(host)}&port=$port'
          '${user == null ? '' : '&user=${Uri.encodeQueryComponent(user!)}'}${pass == null ? '' : '&pass=${Uri.encodeQueryComponent(pass!)}'}';

  Uint8List? get secretBytes => secret == null ? null : tgSecretBytes(secret!);

  static TgProxy? parse(String text) {
    final t = text.trim();
    if (t.isEmpty || t.contains(RegExp(r'\s'))) return null;
    final uri = Uri.tryParse(t);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'socks5' || scheme == 'socks5h') {
      if (uri.host.isEmpty || !uri.hasPort || uri.port <= 0) return null;
      final info = uri.userInfo;
      final at = info.indexOf(':');
      return TgProxy.socks5(
        host: uri.host,
        port: uri.port,
        user: info.isEmpty ? null : Uri.decodeComponent(at < 0 ? info : info.substring(0, at)),
        pass: at < 0 ? null : Uri.decodeComponent(info.substring(at + 1)),
      );
    }
    String? what;
    if (scheme == 'tg') {
      what = uri.host.toLowerCase();
    } else if (scheme == 'http' || scheme == 'https') {
      final host = uri.host.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
      if (host != 't.me' && host != 'telegram.me' && host != 'telegram.dog') return null;
      what = uri.pathSegments.where((p) => p.isNotEmpty).firstOrNull?.toLowerCase();
    }
    final q = uri.queryParameters;
    final server = (q['server'] ?? '').trim();
    final port = int.tryParse(q['port'] ?? '') ?? 0;
    if (server.isEmpty || port <= 0 || port > 65535) return null;
    if (what == 'proxy') {
      final secret = (q['secret'] ?? '').trim();
      if (tgSecretBytes(secret) == null) return null;
      return TgProxy.mtproto(host: server, port: port, secret: secret);
    }
    if (what == 'socks') {
      final user = q['user'], pass = q['pass'];
      return TgProxy.socks5(host: server, port: port, user: user == null || user.isEmpty ? null : user, pass: pass == null || pass.isEmpty ? null : pass);
    }
    return null;
  }
}

enum TgProxyKind { mtproto, socks5 }

Uint8List? tgSecretBytes(String secret) {
  final s = secret.trim();
  if (RegExp(r'^[0-9a-fA-F]+$').hasMatch(s) && s.length.isEven && s.length >= 32) {
    final out = Uint8List(s.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(s.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return _secretShape(out) ? out : null;
  }
  try {
    final norm = s.replaceAll('-', '+').replaceAll('_', '/');
    final bytes = base64.decode(norm.padRight((norm.length + 3) ~/ 4 * 4, '='));
    return _secretShape(bytes) ? bytes : null;
  } catch (_) {
    return null;
  }
}

bool _secretShape(Uint8List b) {
  if (b.length == 16) return true;
  if (b.length == 17 && b[0] == 0xdd) return true;
  return b.length > 17 && b[0] == 0xee;
}

({int start, int end, bool whole})? tgRange(String? header, int total) {
  if (header == null || header.trim().isEmpty) return (start: 0, end: total, whole: true);
  final h = header.trim().toLowerCase();
  if (!h.startsWith('bytes=') || total <= 0) return null;
  final spec = h.substring(6).split(',').first.trim();
  final dash = spec.indexOf('-');
  if (dash < 0) return null;
  final a = spec.substring(0, dash).trim(), b = spec.substring(dash + 1).trim();
  if (a.isEmpty) {
    final n = int.tryParse(b);
    if (n == null || n <= 0) return null;
    return (start: n >= total ? 0 : total - n, end: total, whole: false);
  }
  final start = int.tryParse(a);
  if (start == null || start < 0 || start >= total) return null;
  if (b.isEmpty) return (start: start, end: total, whole: false);
  final last = int.tryParse(b);
  if (last == null || last < start) return null;
  return (start: start, end: last + 1 > total ? total : last + 1, whole: false);
}

class TgMerge<T> {
  TgMerge(List<Future<List<T>> Function()> sources, {required this.newer, required this.same})
      : _sources = [for (final s in sources) _Source<T>(s)];

  final List<_Source<T>> _sources;

  final bool Function(T a, T b) newer;

  final bool Function(T a, T b) same;

  final _given = <T>[];

  bool get done => _sources.every((s) => s.done && s.buffer.isEmpty);

  Future<List<T>> more() async {
    while (true) {
      await Future.wait([for (final s in _sources) if (!s.done && s.buffer.isEmpty) s.fetch()]);
      T? bound;
      for (final s in _sources) {
        if (s.done || s.last == null) continue;
        if (bound == null || newer(s.last as T, bound)) bound = s.last;
      }
      final ready = <T>[];
      for (final s in _sources) {
        s.buffer.removeWhere((item) {
          final ok = bound == null || !newer(bound, item);
          if (ok) ready.add(item);
          return ok;
        });
      }
      ready.sort((a, b) => newer(a, b) ? -1 : (newer(b, a) ? 1 : 0));
      final out = <T>[];
      for (final item in ready) {
        if (_given.any((g) => same(g, item)) || out.any((g) => same(g, item))) continue;
        out.add(item);
      }
      _given.addAll(out);
      if (_given.length > 4000) _given.removeRange(0, _given.length - 4000);
      if (out.isNotEmpty || done) return out;
      if (ready.isNotEmpty) continue;
    }
  }
}

class _Source<T> {
  _Source(this._next);
  final Future<List<T>> Function() _next;
  final buffer = <T>[];
  T? last;
  bool done = false;

  Future<void> fetch() async {
    final page = await _next();
    if (page.isEmpty) {
      done = true;
      return;
    }
    buffer.addAll(page);
    last = page.last;
  }
}
