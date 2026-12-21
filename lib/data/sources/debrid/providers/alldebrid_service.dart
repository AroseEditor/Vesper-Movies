import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../debrid_keys.dart';

import '../models/debrid_file.dart';
import '../../torrent_file_ask.dart';
import '../utils/debrid_media_matcher.dart';

class AllDebridService {
  static const String _key = 'alldebrid_api_key';

  Future<String?> getKey() async {
    return DebridKeys.read(_key);
  }

  Future<void> saveKey(String key) async {
    await DebridKeys.write(_key, key.trim());
  }

  Future<bool> hasKey() async {
    final key = await getKey();
    return key != null && key.isNotEmpty;
  }

  Future<Map<String, dynamic>?> verifyKey(String key) async {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return null;
    try {
      final res = await http.get(
        Uri.parse('https://api.alldebrid.com/v4/user?agent=PlayTorrio&apikey=$trimmed'),
      );
      if (res.statusCode == 200) {
        final data = json.decode(res.body);
        if (data['status'] == 'success') {
          return data['data']?['user'] as Map<String, dynamic>?;
        }
      }
    } catch (_) {}
    return null;
  }

  void _flattenAdFiles(
    List<dynamic> nodes,
    String prefix,
    List<Map<String, dynamic>> out,
  ) {
    for (final node in nodes) {
      if (node is! Map) continue;
      final name = (node['n'] as String?) ?? '';
      final children = node['e'];
      if (children is List) {
        _flattenAdFiles(
          children,
          prefix.isEmpty ? name : '$prefix/$name',
          out,
        );
      } else {
        out.add({
          'path': prefix.isEmpty ? name : '$prefix/$name',
          'size': (node['s'] as num?)?.toInt() ?? 0,
          'link': (node['l'] as String?) ?? '',
        });
      }
    }
  }

  Map<String, dynamic> _adDecode(http.Response res) {
    final body = json.decode(res.body) as Map<String, dynamic>;
    if (body['status'] == 'error') {
      final err = body['error'] as Map<String, dynamic>?;
      throw Exception(
        'AllDebrid: ${err?['code']} - ${err?['message'] ?? res.body}',
      );
    }
    return (body['data'] as Map).cast<String, dynamic>();
  }

  Future<List<DebridFile>> resolveMagnet(
    String magnet, {
    int? fileIndex,
    String? filename,
    int? season,
    int? episode,
    String? episodeTitle,
    AskTorrentFile? ask,
  }) async {
    final apiKey = await getKey();
    if (apiKey == null || apiKey.isEmpty) {
      throw Exception('AllDebrid API key is missing. Please configure it in Settings.');
    }
    final headers = {'Authorization': 'Bearer $apiKey'};

    final upRes = await http.post(
      Uri.parse('https://api.alldebrid.com/v4/magnet/upload'),
      headers: headers,
      body: {'magnets[]': magnet},
    );
    final upData = _adDecode(upRes);
    final magnets = (upData['magnets'] as List?) ?? const [];
    if (magnets.isEmpty || magnets.first is! Map) {
      throw Exception('AllDebrid: empty magnet upload response');
    }
    final m = (magnets.first as Map).cast<String, dynamic>();
    if (m['error'] != null) {
      final e = (m['error'] as Map).cast<String, dynamic>();
      throw Exception('AllDebrid: ${e['code']} - ${e['message']}');
    }
    final magnetId = m['id'];
    if (magnetId == null) throw Exception('AllDebrid: no magnet id returned');

    int attempts = 0;
    while (attempts < 40) {
      final stRes = await http.post(
        Uri.parse('https://api.alldebrid.com/v4.1/magnet/status'),
        headers: headers,
        body: {'id': magnetId.toString()},
      );
      final stData = _adDecode(stRes);
      final mags = stData['magnets'];
      Map<String, dynamic>? magObj;
      if (mags is List && mags.isNotEmpty && mags.first is Map) {
        magObj = (mags.first as Map).cast<String, dynamic>();
      } else if (mags is Map) {
        magObj = mags.cast<String, dynamic>();
      }
      final code = (magObj?['statusCode'] as num?)?.toInt() ?? -1;
      if (code == 4) break;
      if (code >= 5) {
        throw Exception(
          'AllDebrid magnet failed: ${magObj?['status']} (code $code)',
        );
      }
      await Future.delayed(const Duration(seconds: 3));
      attempts++;
    }

    final filesRes = await http.post(
      Uri.parse('https://api.alldebrid.com/v4/magnet/files'),
      headers: headers,
      body: {'id[]': magnetId.toString()},
    );
    final filesData = _adDecode(filesRes);
    final filesMagnets = (filesData['magnets'] as List?) ?? const [];
    if (filesMagnets.isEmpty || filesMagnets.first is! Map) {
      throw Exception('AllDebrid: empty files response');
    }
    final filesObj = (filesMagnets.first as Map).cast<String, dynamic>();
    if (filesObj['error'] != null) {
      final e = (filesObj['error'] as Map).cast<String, dynamic>();
      throw Exception('AllDebrid files: ${e['code']} - ${e['message']}');
    }
    final tree = (filesObj['files'] as List?) ?? const [];
    final flat = <Map<String, dynamic>>[];
    _flattenAdFiles(tree, '', flat);
    if (flat.isEmpty) {
      throw Exception('AllDebrid: no files in magnet');
    }

    final picked = await DebridMediaMatcher.pickOrAsk<Map<String, dynamic>>(
      ask,
      flat,
      fileIndex: fileIndex,
      filename: filename,
      season: season,
      episode: episode,
      episodeTitle: episodeTitle,
      name: (f) => (f['path'] as String?) ?? '',
      size: (f) => (f['size'] as num?)?.toInt() ?? 0,
    );
    if (picked == null) {
      throw Exception('AllDebrid: no suitable media file found in torrent');
    }
    final pickedPath = (picked['path'] as String?) ?? '';
    final pickedLink = (picked['link'] as String?) ?? '';
    final pickedSize = (picked['size'] as num?)?.toInt() ?? 0;
    if (pickedLink.isEmpty) {
      throw Exception('AllDebrid: picked file has no unlock link');
    }

    final unRes = await http.post(
      Uri.parse('https://api.alldebrid.com/v4/link/unlock'),
      headers: headers,
      body: {'link': pickedLink},
    );
    final unData = _adDecode(unRes);
    final dlLink = unData['link'] as String?;
    if (dlLink == null || dlLink.isEmpty) {
      if (unData['delayed'] != null) {
        throw Exception('AllDebrid returned a delayed link');
      }
      throw Exception('AllDebrid unlock returned no link');
    }
    return [
      DebridFile(
        filename: (unData['filename'] as String?) ?? pickedPath.split('/').last,
        filesize: (unData['filesize'] as num?)?.toInt() ?? pickedSize,
        downloadUrl: dlLink,
      ),
    ];
  }
}
