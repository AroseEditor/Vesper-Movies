
typedef TorrentFileChoice = ({String name, int size});

typedef AskTorrentFile = Future<int?> Function(List<TorrentFileChoice> files);

class TorrentFileNotChosen implements Exception {
  const TorrentFileNotChosen();
  @override
  String toString() => 'No file was picked';
}

const _video = ['.mkv', '.mp4', '.m4v', '.avi', '.webm', '.mov', '.ts', '.m2ts', '.wmv', '.flv', '.mpg', '.mpeg'];
const _audio = ['.mp3', '.flac', '.m4a', '.m4b', '.ogg', '.opus', '.wav', '.aac'];

bool _ends(String path, List<String> exts) {
  final p = path.toLowerCase();
  return exts.any(p.endsWith);
}

List<T> offeredTorrentFiles<T>(List<T> files, {required String Function(T) pathOf, required int Function(T) sizeOf}) {
  var list = [for (final f in files) if (_ends(pathOf(f), _video)) f];
  if (list.isEmpty) list = [for (final f in files) if (_ends(pathOf(f), _audio)) f];
  if (list.isEmpty) list = [...files];
  bool sample(T f) => RegExp(r'(^|[^a-z])sample([^a-z]|$)', caseSensitive: false).hasMatch(pathOf(f)) && sizeOf(f) < 150 << 20;
  list.sort((a, b) {
    final sa = sample(a), sb = sample(b);
    if (sa != sb) return sa ? 1 : -1;
    return _natural(pathOf(a).toLowerCase(), pathOf(b).toLowerCase());
  });
  return list;
}

int _natural(String a, String b) {
  final pa = RegExp(r'\d+|\D+').allMatches(a).map((m) => m[0]!).toList();
  final pb = RegExp(r'\d+|\D+').allMatches(b).map((m) => m[0]!).toList();
  for (var i = 0; i < pa.length && i < pb.length; i++) {
    final x = pa[i], y = pb[i];
    final nx = int.tryParse(x), ny = int.tryParse(y);
    final c = nx != null && ny != null ? nx.compareTo(ny) : x.compareTo(y);
    if (c != 0) return c;
  }
  return pa.length.compareTo(pb.length);
}

Future<T> chooseTorrentFile<T>(
  List<T> files, {
  required String Function(T) pathOf,
  required int Function(T) sizeOf,
  required AskTorrentFile ask,
}) async {
  if (files.isEmpty) throw StateError('The torrent has no files');
  final list = offeredTorrentFiles(files, pathOf: pathOf, sizeOf: sizeOf);
  final i = await ask([for (final f in list) (name: pathOf(f), size: sizeOf(f))]);
  if (i == null || i < 0 || i >= list.length) throw const TorrentFileNotChosen();
  return list[i];
}

class MagnetLink {
  const MagnetLink({required this.uri, required this.hash, this.name, this.trackers = const []});

  final String uri;

  final String hash;
  final String? name;
  final List<String> trackers;

  static MagnetLink? parse(String text) {
    final t = text.trim();
    if (RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(t)) {
      return MagnetLink(uri: 'magnet:?xt=urn:btih:${t.toLowerCase()}', hash: t.toLowerCase());
    }
    if (!t.toLowerCase().startsWith('magnet:?')) return null;
    final Uri uri;
    try {
      uri = Uri.parse(t);
    } catch (_) {
      return null;
    }
    final all = uri.queryParametersAll;
    String? hash;
    for (final xt in all['xt'] ?? const <String>[]) {
      final m = RegExp(r'^urn:btih:([0-9a-zA-Z]+)$').firstMatch(xt.trim());
      if (m == null) continue;
      final h = m[1]!;
      if (RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(h)) {
        hash = h.toLowerCase();
      } else if (RegExp(r'^[A-Za-z2-7]{32}$').hasMatch(h)) {
        hash = _base32ToHex(h);
      }
      if (hash != null) break;
    }
    if (hash == null) return null;
    final name = (all['dn'] ?? const <String>[]).where((s) => s.trim().isNotEmpty).firstOrNull;
    return MagnetLink(
      uri: t,
      hash: hash,
      name: name?.trim(),
      trackers: [for (final tr in all['tr'] ?? const <String>[]) if (tr.trim().isNotEmpty) tr.trim()],
    );
  }

  static String? _base32ToHex(String s) {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
    var bits = 0, value = 0;
    final out = StringBuffer();
    for (final c in s.toUpperCase().split('')) {
      final v = alphabet.indexOf(c);
      if (v < 0) return null;
      value = (value << 5) | v;
      bits += 5;
      while (bits >= 4) {
        bits -= 4;
        out.write(((value >> bits) & 0xF).toRadixString(16));
      }
      value &= (1 << bits) - 1;
    }
    final hex = out.toString();
    return hex.length >= 40 ? hex.substring(0, 40) : null;
  }
}
