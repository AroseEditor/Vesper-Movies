import 'dart:convert';

import 'common.dart';

typedef _Anchor = ({String href, String text});

List<_Anchor> _anchors(String html, [String? base]) {
  final out = <_Anchor>[];
  final re = RegExp(r'''<a\b[^>]*\bhref\s*=\s*(?:"([^"]*)"|'([^']*)')[^>]*>(.*?)</a>''', caseSensitive: false, dotAll: true);
  for (final m in re.allMatches(html)) {
    var href = (m[1] ?? m[2] ?? '').trim();
    if (href.isEmpty) continue;
    if (!href.startsWith('http') && base != null) {
      try {
        href = Uri.parse(base).resolve(href).toString();
      } catch (_) {}
    }
    final text = _stripTags(m[3] ?? '');
    out.add((href: href, text: text));
  }
  return out;
}

String _stripTags(String html) => html.replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

String _rot13(String s) => String.fromCharCodes(s.codeUnits.map((c) {
      if (c >= 65 && c <= 90) return (c - 65 + 13) % 26 + 65;
      if (c >= 97 && c <= 122) return (c - 97 + 13) % 26 + 97;
      return c;
    }));

bool _looksLikeTheFile(_Anchor a) =>
    a.text.contains('10Gbps') ||
    a.text.contains('Download File') ||
    a.text.contains('Instant') ||
    a.text.contains('Direct') ||
    a.href.contains('r2.dev') ||
    a.href.contains('r2.cloudflarestorage.com') ||
    a.text.contains('ZipDisk') ||
    a.href.contains('workers.dev') ||
    a.href.contains('pixeldra');

String? _unwrapHubCloudRedirect(String html) {
  final m = RegExp(r"""'o'\s*,\s*'(.*?)'""").firstMatch(html);
  if (m == null) return null;
  try {
    final step1 = utf8.decode(base64.decode(m[1]!));
    final step2 = utf8.decode(base64.decode(step1));
    final step3 = _rot13(step2);
    final step4 = utf8.decode(base64.decode(step3));
    final data = json.decode(step4);
    if (data is Map && data['o'] is String) return utf8.decode(base64.decode(data['o'] as String));
  } catch (_) {}
  return null;
}

Future<String?> resolveHubCloud(String url, {required String ua}) async {
  try {
    var html = await fetchText(url, headers: {'User-Agent': ua, 'Referer': url}, timeout: const Duration(seconds: 10));
    var pageUrl = url;
    final unwrapped = _unwrapHubCloudRedirect(html);
    if (unwrapped != null && unwrapped.startsWith('http')) {
      pageUrl = unwrapped;
      html = await fetchText(pageUrl, headers: {'User-Agent': ua, 'Referer': url}, timeout: const Duration(seconds: 10));
    } else {
      final varUrl = RegExp(r"""var\s+url\s*=\s*'(.*?)'""").firstMatch(html)?[1];
      if (varUrl != null && varUrl.startsWith('http')) {
        pageUrl = varUrl;
        html = await fetchText(pageUrl, headers: {'User-Agent': ua, 'Referer': url}, timeout: const Duration(seconds: 10));
      }
    }
    final direct = _anchors(html, pageUrl).where(_looksLikeTheFile).toList();
    return direct.isEmpty ? null : direct.first.href;
  } catch (_) {
    return null;
  }
}

Future<String?> resolveVCloud(String url, {required String ua}) async {
  try {
    var html = await fetchText(url, headers: {'User-Agent': ua, 'Referer': url}, timeout: const Duration(seconds: 10));
    var pageUrl = url;
    final varUrl = RegExp(r"""var\s+url\s*=\s*'(.*?)'""").firstMatch(html)?[1] ?? RegExp(r'''window\.location(?:\.href)?\s*=\s*"([^"]+)"''').firstMatch(html)?[1];
    if (varUrl != null && varUrl.startsWith('http')) {
      pageUrl = varUrl;
      html = await fetchText(pageUrl, headers: {'User-Agent': ua, 'Referer': url}, timeout: const Duration(seconds: 10));
    }
    final direct = _anchors(html, pageUrl).where(_looksLikeTheFile).toList();
    return direct.isEmpty ? null : direct.first.href;
  } catch (_) {
    return null;
  }
}

Future<String?> resolveGDFlix(String url, {required String ua}) async {
  try {
    final html = await fetchText(url, headers: {'User-Agent': ua, 'Referer': url}, timeout: const Duration(seconds: 10));
    final direct = _anchors(html, url).where(_looksLikeTheFile).toList();
    if (direct.isNotEmpty) return direct.first.href;
    final apiPath = RegExp(r'''(?:href|action)\s*=\s*["\']([^"\']*(?:/api/|/file/)[^"\']*)["\']''').firstMatch(html)?[1];
    if (apiPath == null) return null;
    final apiUrl = apiPath.startsWith('http') ? apiPath : Uri.parse(url).resolve(apiPath).toString();
    final data = await fetchJson(apiUrl, headers: {'User-Agent': ua, 'Referer': url}, timeout: const Duration(seconds: 10));
    final found = dig(data, ['url']) ?? dig(data, ['link']) ?? dig(data, ['downloadUrl']);
    return found is String && found.startsWith('http') ? found : null;
  } catch (_) {
    return null;
  }
}

Future<String?> resolveCloudLink(String url, {required String ua}) {
  final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
  if (host.contains('hubcloud')) return resolveHubCloud(url, ua: ua);
  if (host.contains('vcloud')) return resolveVCloud(url, ua: ua);
  if (host.contains('gdflix')) return resolveGDFlix(url, ua: ua);
  return Future.value(null);
}
