import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../debrid_keys.dart';

import '../models/debrid_file.dart';
import '../../torrent_file_ask.dart';
import '../utils/debrid_media_matcher.dart';

class DebridLinkService {
  static const String _key = 'debridlink_api_key';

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
        Uri.parse('https://debrid-link.com/api/v2/account/infos'),
        headers: {'Authorization': 'Bearer $trimmed'},
      );
      if (res.statusCode == 200) {
        final data = json.decode(res.body);
        if (data['success'] == true) {
          return data['value'] as Map<String, dynamic>?;
        }
      }
    } catch (_) {}
    return null;
  }

  Map<String, dynamic> _dlDecode(http.Response res) {
    final body = json.decode(res.body) as Map<String, dynamic>;
    if (body['success'] != true) {
      throw Exception('Debrid-Link: ${body['error'] ?? res.body}');
    }
    return body;
  }

  List<Map<String, dynamic>> _dlExtractFiles(dynamic torrentValue) {
    final out = <Map<String, dynamic>>[];
    if (torrentValue is! Map) return out;
    final files = torrentValue['files'];
    if (files is! List) return out;
    for (final raw in files) {
      if (raw is! Map) continue;
      out.add({
        'path': (raw['name'] as String?) ?? '',
        'size': (raw['size'] as num?)?.toInt() ?? 0,
        'link': (raw['downloadUrl'] as String?) ?? '',
        'percent': (raw['downloadPercent'] as num?)?.toDouble() ?? 0.0,
      });
    }
    return out;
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
      throw Exception('Debrid-Link API key is missing. Please configure it in Settings.');
    }
    final headers = {
      'Authorization': 'Bearer $apiKey',
      'Content-Type': 'application/json',
    };

    final addRes = await http.post(
      Uri.parse('https://debrid-link.com/api/v2/seedbox/add'),
      headers: headers,
      body: json.encode({'url': magnet, 'async': true}),
    );
    final addBody = _dlDecode(addRes);
    final torrent = addBody['value'];
    if (torrent is! Map || torrent['id'] == null) {
      throw Exception('Debrid-Link: no torrent id returned');
    }
    final torrentId = torrent['id'] as String;

    var files = _dlExtractFiles(torrent);
    bool ready = files.isNotEmpty &&
        files.every((f) => (f['link'] as String).isNotEmpty);

    int attempts = 0;
    while (!ready && attempts < 40) {
      await Future.delayed(const Duration(seconds: 3));
      final stRes = await http.get(
        Uri.parse('https://debrid-link.com/api/v2/seedbox/list?ids=$torrentId'),
        headers: {'Authorization': 'Bearer $apiKey'},
      );
      final stBody = _dlDecode(stRes);
      final list = stBody['value'];
      if (list is List && list.isNotEmpty) {
        files = _dlExtractFiles(list.first);
        ready = files.isNotEmpty &&
            files.every((f) => (f['link'] as String).isNotEmpty);
      }
      attempts++;
    }
    if (files.isEmpty) {
      throw Exception('Debrid-Link: no files in torrent');
    }
    if (!ready) {
      throw Exception('Debrid-Link: torrent not ready after 120s');
    }

    final picked = await DebridMediaMatcher.pickOrAsk<Map<String, dynamic>>(
      ask,
      files,
      fileIndex: fileIndex,
      filename: filename,
      season: season,
      episode: episode,
      episodeTitle: episodeTitle,
      name: (f) => (f['path'] as String?) ?? '',
      size: (f) => (f['size'] as num?)?.toInt() ?? 0,
    );
    if (picked == null) {
      throw Exception('Debrid-Link: no suitable media file found in torrent');
    }
    final pickedPath = (picked['path'] as String?) ?? '';
    final pickedLink = (picked['link'] as String?) ?? '';
    if (pickedLink.isEmpty) {
      throw Exception('Debrid-Link: picked file has no download link');
    }

    return [
      DebridFile(
        filename: pickedPath.split('/').last,
        filesize: (picked['size'] as num?)?.toInt() ?? 0,
        downloadUrl: pickedLink,
      ),
    ];
  }
}
