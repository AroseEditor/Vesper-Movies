import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../../models/audiobook/audiobook_model.dart';
import '../../utils/search/relevance_scorer.dart';

class AudiobookScraperService {
  AudiobookScraperService._();

  static final AudiobookScraperService instance = AudiobookScraperService._();

  final List<Future<List<Audiobook>> Function(String)> _searchScrapers = [
    _searchBookAudio,
    _searchGolden,
    _searchFullLength,
    _searchHot,
    _searchAudiozaic,
    _searchAudioAZ,
    _searchAudiobooks4Soul,
    _searchAudionest,
    _searchLibriVox,
  ];

  Future<List<Audiobook>> search(String query) async {
    final futures = _searchScrapers.map(
      (scraper) => scraper(query)
          .timeout(const Duration(seconds: 8), onTimeout: () => <Audiobook>[])
          .catchError((e) {
            debugPrint('Audiobook scraper failed: $e');
            return <Audiobook>[];
          }),
    );

    final results = await Future.wait(futures);
    final allBooks = deduplicateBooks(results.expand((x) => x));

    allBooks.sort((a, b) {
      final scoreA = RelevanceScorer.score(title: a.title, query: query);
      final scoreB = RelevanceScorer.score(title: b.title, query: query);
      return scoreB.compareTo(scoreA);
    });

    return allBooks;
  }

  @visibleForTesting
  static List<Audiobook> deduplicateBooks(Iterable<Audiobook> raw) {
    final byKey = <String, Audiobook>{};
    for (final b in raw) {
      final normTitle = b.title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
      final key = normTitle.isEmpty ? b.uuid : '${b.source}:$normTitle';
      final existing = byKey[key];
      if (existing == null || (existing.coverImage.isEmpty && b.coverImage.isNotEmpty)) {
        byKey[key] = b;
      }
    }
    return byKey.values.toList();
  }

  Future<List<AudiobookChapter>> getChapters(Audiobook book) async {
    try {
      switch (book.source) {
        case 'goldenaudiobooks':
          return await _getStandardWpChapters(book.pageUrl);
        case 'fulllengthaudiobooks':
          return await _getStandardWpChapters(book.pageUrl);
        case 'hotaudiobooks':
          return await _getStandardWpChapters(book.pageUrl);
        case 'bookaudiobooks':
          return await _getStandardWpChapters(book.pageUrl);
        case 'audiozaic':
          return await _getAudiozaicChapters(book.pageUrl);
        case 'audioaz':
          return await _getAudioAZChapters(book.pageUrl);
        case 'audiobooks4soul':
          return await _getAudiobooks4SoulChapters(book.pageUrl);
        case 'audionest':
          return await _getAudionestChapters(book.audioBookId);
        case 'librivox':
          return await _getLibriVoxChapters(book.audioBookId);
        default:
          return [];
      }
    } catch (e) {
      debugPrint('Failed to fetch chapters for ${book.title}: $e');
      return [];
    }
  }

  static Future<http.Response> _fetch(String url) {
    return http
        .get(
          Uri.parse(url),
          headers: {
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
          },
        )
        .timeout(const Duration(seconds: 12));
  }

  @visibleForTesting
  static List<String> extractWpAudio(String html, {String? baseUrl}) => _extractWpAudio(html, baseUrl: baseUrl);

  static List<String> _extractWpAudio(String html, {String? baseUrl}) {
    final base = baseUrl == null ? null : Uri.tryParse(baseUrl);
    final seen = <String>{};
    final out = <String>[];
    void addRaw(String? raw) {
      if (raw == null) return;
      final trimmed = raw.trim().replaceAll('&amp;', '&');
      if (trimmed.isEmpty || trimmed.startsWith('data:')) return;
      final resolved = base != null ? base.resolve(trimmed).toString() : trimmed;
      if (seen.add(resolved)) out.add(resolved);
    }

    for (final re in [
      RegExp(r"""<source[^>]*\bsrc=["']([^"']+)["']""", caseSensitive: false),
      RegExp(r"""<audio[^>]*\bsrc=["']([^"']+)["']""", caseSensitive: false),
      RegExp(r"""\bdata-src=["']([^"']+\.(?:mp3|m4b|m4a|ogg|aac)(?:\?[^"']*)?)["']""", caseSensitive: false),
      RegExp(r"""<a[^>]*\bhref=["']([^"']+\.(?:mp3|m4b|m4a|ogg)(?:\?[^"']*)?)["']""", caseSensitive: false),
    ]) {
      for (final m in re.allMatches(html)) {
        addRaw(m.group(1));
      }
    }
    return out;
  }

  @visibleForTesting
  static String cleanTitle(String rawTitle) => _cleanAudiobookTitle(rawTitle);

  static String _cleanAudiobookTitle(String rawTitle) {
    var title = rawTitle;

    title = title
        .replaceAll('&#8220;', '"')
        .replaceAll('&#8221;', '"')
        .replaceAll('&#8217;', "'")
        .replaceAll('&#8216;', "'")
        .replaceAll('&#8211;', '-')
        .replaceAll('&#8212;', '-')
        .replaceAll('&#038;', '&')
        .replaceAll('&#38;', '&')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&rsquo;', "'")
        .replaceAll('&lsquo;', "'")
        .replaceAll('&ldquo;', '"')
        .replaceAll('&rdquo;', '"')
        .replaceAll('&ndash;', '-')
        .replaceAll('&mdash;', '-')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>');

    title = title.replaceAll(
      RegExp(r'\[\s*(?:Listen|Download|Audiobook|Stream|MP3|Free)\s*\]', caseSensitive: false),
      '',
    );

    final quoteMatch = RegExp(r'[""“]([^""”]+)[""”]').firstMatch(title);
    if (quoteMatch != null && quoteMatch.group(1)!.trim().isNotEmpty) {
      title = quoteMatch.group(1)!;
    }

    title = title
        .replaceAll(RegExp('[""“”„‘’]'), '')
        .replaceAll(RegExp(r'\s*Audiobook\s*', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'[,:\-–—\s]+$'), '')
        .replaceAll(RegExp(r'^[,:\-–—\s]+'), '')
        .trim();

    return title.isNotEmpty ? title : rawTitle.trim();
  }

  static List<Audiobook> _parseWordPressResults(
    String html,
    String sourceId,
    String prefix,
  ) {
    final books = <Audiobook>[];
    final RegExp blockExp = RegExp(
      r'(?:<article[^>]*>|<div[^>]*class="[^"]*post[^"]*"[^>]*>|<li[^>]*class="[^"]*post[^"]*"[^>]*>)([\s\S]*?)(?:</article>|div<!-- end .post -->|</div>\s*</article>|</li>)',
      caseSensitive: false,
    );
    final blocks = blockExp
        .allMatches(html)
        .map((m) => m.group(1) ?? '')
        .toList();
    final iterableBlocks = blocks.isNotEmpty ? blocks : [html];

    for (final block in iterableBlocks) {
      final titleExp = RegExp(
        r'<h[23][^>]*>\s*<a[^>]*href="([^"]+)"[^>]*>([^<]+)</a>',
        caseSensitive: false,
      );
      final titleMatch = titleExp.firstMatch(block);
      if (titleMatch == null) continue;

      final url = titleMatch.group(1)!;
      final title = _cleanAudiobookTitle(titleMatch.group(2)!);

      final imgExp = RegExp(r'<img[^>]+>', caseSensitive: false);
      final imgMatch = imgExp.firstMatch(block);
      String coverImage = '';
      if (imgMatch != null) {
        final imgTag = imgMatch.group(0)!;
        for (final attr in ['data-lazy-src', 'data-src', 'src']) {
          final attrExp = RegExp('$attr="([^"]+)"', caseSensitive: false);
          final attrMatch = attrExp.firstMatch(imgTag);
          if (attrMatch != null) {
            final val = attrMatch.group(1)!;
            if (!val.startsWith('data:image') &&
                !val.contains('histats.com') &&
                !val.contains('yandex.ru')) {
              coverImage = val;
              break;
            }
          }
        }
      }

      books.add(
        Audiobook(
          uuid: '${prefix}_$url',
          audioBookId: url,
          dynamicSlugId: url,
          title: title,
          coverImage: coverImage,
          source: sourceId,
          pageUrl: url,
        ),
      );
    }
    return books;
  }

  static Future<List<Audiobook>> _searchGolden(String query) async {
    final res = await _fetch(
      'https://goldenaudiobooks.com/?s=${Uri.encodeComponent(query)}',
    );
    return _parseWordPressResults(res.body, 'goldenaudiobooks', 'golden');
  }

  static Future<List<Audiobook>> _searchFullLength(String query) async {
    final res = await _fetch(
      'https://fulllengthaudiobooks.com/?s=${Uri.encodeComponent(query)}',
    );
    return _parseWordPressResults(res.body, 'fulllengthaudiobooks', 'full');
  }

  static Future<List<Audiobook>> _searchHot(String query) async {
    final res = await _fetch(
      'https://hotaudiobooks.com/?s=${Uri.encodeComponent(query)}',
    );
    return _parseWordPressResults(res.body, 'hotaudiobooks', 'hot');
  }

  static Future<List<Audiobook>> _searchBookAudio(String query) async {
    final res = await _fetch(
      'https://bookaudiobooks.com/?s=${Uri.encodeComponent(query)}',
    );
    return _parseWordPressResults(res.body, 'bookaudiobooks', 'book');
  }

  static Future<List<Audiobook>> _searchAudiozaic(String query) async {
    final res = await _fetch(
      'https://audiozaic.com/?s=${Uri.encodeComponent(query)}',
    );
    return _parseWordPressResults(res.body, 'audiozaic', 'zaic');
  }

  static Future<List<Audiobook>> _searchAudioAZ(String query) async {
    final res = await _fetch(
      'https://audioaz.com/en/search?q=${Uri.encodeComponent(query)}',
    );
    final RegExp bookExp = RegExp(
      r'href="(/en/(?:audiobook|archive)/[^"]+)"[^>]*title="([^"]+)"',
      caseSensitive: false,
    );
    final books = <Audiobook>[];
    for (final match in bookExp.allMatches(res.body)) {
      final url = 'https://audioaz.com${match.group(1)!}';
      books.add(
        Audiobook(
          uuid: 'az_${match.group(1)!}',
          audioBookId: url,
          dynamicSlugId: url,
          title: match.group(2)!.trim(),
          coverImage: '',
          source: 'audioaz',
          pageUrl: url,
        ),
      );
    }
    return books;
  }

  static Future<List<Audiobook>> _searchAudiobooks4Soul(String query) async {
    final res = await _fetch(
      'https://audiobooks4soul.com/?s=${Uri.encodeComponent(query)}',
    );
    return _parseWordPressResults(res.body, 'audiobooks4soul', 'soul');
  }

  static String? _audionestIdToken;
  static DateTime? _audionestIdTokenExpiry;

  static Future<String?> _audionestEnsureToken({bool force = false}) async {
    const apiKey = 'AIzaSyAG-z_yl0_55NEYTEKGoVJyixtHG-FhnfA';
    if (!force &&
        _audionestIdToken != null &&
        _audionestIdTokenExpiry != null &&
        DateTime.now().isBefore(_audionestIdTokenExpiry!)) {
      return _audionestIdToken;
    }
    try {
      final res = await http.post(
        Uri.parse(
          'https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=$apiKey',
        ),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'returnSecureToken': true}),
      );
      if (res.statusCode == 200) {
        final data = json.decode(res.body);
        _audionestIdToken = data['idToken'];
        final expiresIn =
            int.tryParse('${data['expiresIn'] ?? '3600'}') ?? 3600;
        _audionestIdTokenExpiry = DateTime.now().add(
          Duration(seconds: expiresIn - 60),
        );
        return _audionestIdToken;
      }
    } catch (e) {
      debugPrint('Audionest auth error: $e');
    }
    return null;
  }

  static Future<List<Audiobook>> _searchAudionest(String query) async {
    try {
      final res = await http.post(
        Uri.parse('https://search.audionestapp.com/indexes/trackfiles/search'),
        headers: {
          'Authorization': 'Bearer MWJiNWM0MjA2N2ZkM2RiMDNhNWFmNGNk',
          'Content-Type': 'application/json',
        },
        body: json.encode({'q': query, 'limit': 30}),
      );
      if (res.statusCode != 200) return [];
      final data = json.decode(res.body);
      final hits = data['hits'] as List?;
      if (hits == null) return [];

      return hits.map((hit) {
        final id = hit['id'].toString();
        return Audiobook(
          uuid: 'nest_$id',
          audioBookId: id,
          dynamicSlugId: id,
          title: hit['title'] ?? '',
          coverImage: hit['thumbnailUrl'] ?? hit['img_prefix'] ?? '',
          source: 'audionest',
          pageUrl: id,
        );
      }).toList();
    } catch (e) {
      debugPrint('Audionest search error: $e');
      return [];
    }
  }

  Future<List<AudiobookChapter>> _getStandardWpChapters(String url) async {
    final res = await _fetch(url);
    final streams = _extractWpAudio(res.body, baseUrl: url);
    return List.generate(streams.length, (i) {
      final uri = Uri.parse(url);
      final host = uri.host;
      return AudiobookChapter(
        title: 'Chapter ${i + 1}',
        url: streams[i],
        httpHeaders: {
          'Referer': 'https://$host/',
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        },
      );
    });
  }

  Future<List<AudiobookChapter>> _getAudiozaicChapters(String url) async {
    final res = await _fetch(url);
    final RegExp listenExp = RegExp(r"window\.open\('([^']+)'");
    final match = listenExp.firstMatch(res.body);
    if (match == null) return [];

    var listenUrl = match.group(1)!;
    if (listenUrl.startsWith('/')) {
      listenUrl = 'https://audiozaic.com$listenUrl';
    }

    final audioPage = await _fetch(listenUrl);
    final streams = _extractWpAudio(audioPage.body);
    return List.generate(
      streams.length,
      (i) => AudiobookChapter(
        title: 'Chapter ${i + 1}',
        url: streams[i],
        httpHeaders: {
          'Referer': 'https://audiozaic.com/',
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        },
      ),
    );
  }

  Future<List<AudiobookChapter>> _getAudioAZChapters(String url) async {
    final res = await _fetch(url);
    final streams = _extractWpAudio(res.body);
    return List.generate(
      streams.length,
      (i) => AudiobookChapter(
        title: streams.length == 1 ? 'Full Audiobook' : 'Part ${i + 1}',
        url: streams[i],
        httpHeaders: {
          'Referer': 'https://audioaz.com/',
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        },
      ),
    );
  }

  Future<List<AudiobookChapter>> _getAudiobooks4SoulChapters(String url) async {
    final res = await _fetch(url);
    final RegExp playlistExp = RegExp(
      r'<div[^>]*class="[^"]*simp-playlist[^"]*"[\s\S]*?</div>',
      caseSensitive: false,
    );
    final playlistMatch = playlistExp.firstMatch(res.body);
    if (playlistMatch == null) return [];

    final RegExp dataSrcExp = RegExp(r"""data-src=(?:'|")([^'"]+)(?:'|")""");
    final blobList = dataSrcExp.allMatches(playlistMatch.group(0)!).map((m) => m.group(1)!).toList();
    final decrypted = List<String?>.filled(blobList.length, null);
    for (var start = 0; start < blobList.length; start += 6) {
      final end = start + 6 > blobList.length ? blobList.length : start + 6;
      await Future.wait([
        for (var i = start; i < end; i++)
          () async {
            try {
              final r = await http
                  .get(
                    Uri.parse(
                      'https://audiobooks4soul.com/wp-content/plugins/custom-story-audio/inc/security/decrypt.php?encrypted=${Uri.encodeComponent(blobList[i])}',
                    ),
                  )
                  .timeout(const Duration(seconds: 10));
              if (r.statusCode == 200 && r.body.trim().startsWith('http')) {
                final u = r.body.trim();
                if (!u.contains('Soulful_Exploration')) decrypted[i] = u;
              }
            } catch (_) {}
          }(),
      ]);
    }
    final chapters = <AudiobookChapter>[];
    for (final streamUrl in decrypted) {
      if (streamUrl == null) continue;
      chapters.add(
        AudiobookChapter(
          title: 'Chapter ${chapters.length + 1}',
          url: streamUrl,
          httpHeaders: {
            'Referer': 'https://audiobooks4soul.com/',
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
          },
        ),
      );
    }
    return chapters;
  }

  Future<List<AudiobookChapter>> _getAudionestChapters(String bookId) async {
    var token = await _audionestEnsureToken();
    if (token == null) return [];

    final body = json.encode({
      'structuredQuery': {
        'from': [
          {'collectionId': 'TrackFiles'},
        ],
        'where': {
          'fieldFilter': {
            'field': {'fieldPath': 'book_id'},
            'op': 'EQUAL',
            'value': {'integerValue': bookId},
          },
        },
        'limit': 1,
      },
    });

    Future<http.Response> runQuery(String tk) => http.post(
      Uri.parse(
        'https://firestore.googleapis.com/v1/projects/learningfirebase-ae02f/databases/(default)/documents:runQuery',
      ),
      headers: {
        'Authorization': 'Bearer $tk',
        'Content-Type': 'application/json',
      },
      body: body,
    );

    var res = await runQuery(token);
    if (res.statusCode == 401 || res.statusCode == 403) {
      token = await _audionestEnsureToken(force: true);
      if (token == null) return [];
      res = await runQuery(token);
    }

    if (res.statusCode != 200) return [];
    try {
      final data = json.decode(res.body) as List;
      for (final entry in data) {
        if (entry['document'] != null) {
          final values =
              entry['document']['fields']['urlLink']['arrayValue']['values'];
          final urls = values.map((v) => v['stringValue'].toString()).toList();
          return List.generate(
            urls.length,
            (i) => AudiobookChapter(
              title: urls.length == 1 ? 'Full Audiobook' : 'Chapter ${i + 1}',
              url: urls[i],
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('Audionest firestore error: $e');
    }
    return [];
  }

  static List<Audiobook>? _librivoxCatalogCache;
  static Future<List<Audiobook>>? _librivoxCatalogFlight;

  static Future<List<Audiobook>> _loadLibriVoxCatalog() {
    if (_librivoxCatalogCache != null) return Future.value(_librivoxCatalogCache);
    return _librivoxCatalogFlight ??= () async {
      try {
        final res = await http.get(
          Uri.parse('https://librivox.org/api/feed/audiobooks/?format=json&limit=50'),
          headers: const {'User-Agent': 'Mozilla/5.0'},
        );
        if (res.statusCode != 200) return const <Audiobook>[];
        final decoded = json.decode(res.body);
        final list = decoded is Map && decoded['books'] is List ? decoded['books'] as List : const [];
        final out = _parseLibriVoxBooks(list);
        if (out.isNotEmpty) _librivoxCatalogCache = out;
        return out;
      } catch (_) {
        return const <Audiobook>[];
      } finally {
        _librivoxCatalogFlight = null;
      }
    }();
  }

  static List<Audiobook> _parseLibriVoxBooks(List<dynamic> rawBooks) {
    final out = <Audiobook>[];
    for (final raw in rawBooks) {
      if (raw is! Map) continue;
      final id = '${raw['id'] ?? ''}'.trim();
      final title = '${raw['title'] ?? ''}'.trim();
      if (id.isEmpty || title.isEmpty) continue;
      final archiveUrl = '${raw['url_iarchive'] ?? ''}'.trim();
      final archiveId = archiveUrl.split('/').where((s) => s.isNotEmpty).lastOrNull ?? '';
      final cover = archiveId.isNotEmpty ? 'https://archive.org/services/img/$archiveId' : '';
      String? author;
      if (raw['authors'] is List && (raw['authors'] as List).isNotEmpty) {
        final a = (raw['authors'] as List).first;
        if (a is Map) {
          author = '${a['first_name'] ?? ''} ${a['last_name'] ?? ''}'.trim();
          if (author.isEmpty) author = null;
        }
      }
      out.add(Audiobook(
        uuid: 'librivox_$id',
        audioBookId: id,
        dynamicSlugId: id,
        title: title,
        author: author,
        coverImage: cover,
        source: 'librivox',
        pageUrl: '${raw['url_librivox'] ?? archiveUrl}',
      ));
    }
    return out;
  }

  static Future<List<Audiobook>> _searchLibriVox(String query) async {
    try {
      final clean = query.trim();
      if (clean.isEmpty) return await _loadLibriVoxCatalog();
      final firstToken = clean.split(RegExp(r'\s+')).first.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
      final prefixReq = firstToken.length >= 2
          ? http
              .get(
                Uri.parse('https://librivox.org/api/feed/audiobooks/?format=json&title=%5E${Uri.encodeQueryComponent(firstToken)}&limit=20'),
                headers: const {'User-Agent': 'Mozilla/5.0'},
              )
              .timeout(const Duration(seconds: 4))
              .catchError((_) => http.Response('', 500))
          : Future.value(http.Response('', 204));

      final results = await Future.wait([prefixReq, _loadLibriVoxCatalog()]);
      final byId = <String, Audiobook>{};
      final titleRes = results[0] as http.Response;
      if (titleRes.statusCode == 200 && titleRes.body.startsWith('{')) {
        final j = json.decode(titleRes.body);
        if (j is Map && j['books'] is List) {
          for (final b in _parseLibriVoxBooks(j['books'] as List)) {
            byId[b.audioBookId] = b;
          }
        }
      }

      final qLower = clean.toLowerCase();
      final tokens = qLower.split(RegExp(r'\s+')).where((t) => t.length >= 2).toList();
      for (final b in results[1] as List<Audiobook>) {
        final hay = '${b.title} ${b.author ?? ''}'.toLowerCase();
        if (tokens.isEmpty || tokens.any(hay.contains) || qLower.contains('classic') || qLower.contains('bestseller')) {
          byId.putIfAbsent(b.audioBookId, () => b);
        }
      }
      return byId.values.take(20).toList();
    } catch (e) {
      debugPrint('LibriVox search error: $e');
      return const [];
    }
  }

  Future<List<AudiobookChapter>> _getLibriVoxChapters(String bookId) async {
    try {
      final res = await _fetch('https://librivox.org/api/feed/audiobooks/?format=json&extended=1&id=${Uri.encodeQueryComponent(bookId)}');
      if (res.statusCode != 200) return const [];
      final decoded = json.decode(res.body);
      final books = decoded is Map && decoded['books'] is List ? decoded['books'] as List : const [];
      if (books.isEmpty || books.first is! Map) return const [];
      final book = books.first as Map;
      final sections = book['sections'] is List ? book['sections'] as List : const [];
      final out = <AudiobookChapter>[];
      for (var i = 0; i < sections.length; i++) {
        final sec = sections[i];
        if (sec is! Map) continue;
        final url = '${sec['listen_url'] ?? ''}'.trim();
        if (url.isEmpty) continue;
        final title = '${sec['title'] ?? ''}'.trim();
        out.add(AudiobookChapter(
          title: title.isEmpty ? 'Chapter ${i + 1}' : title,
          url: url,
        ));
      }
      return out;
    } catch (e) {
      debugPrint('LibriVox chapters error: $e');
      return const [];
    }
  }
}
