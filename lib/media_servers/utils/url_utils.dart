library;

String stripTrailingSlash(String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) return trimmed;
  if (trimmed.endsWith('/')) {
    return trimmed.substring(0, trimmed.length - 1);
  }
  return trimmed;
}

String encodeQueryParameters(Map<String, Object?>? params) {
  if (params == null || params.isEmpty) return '';
  final parts = <String>[];

  void add(String key, Object? value) {
    if (value == null) return;
    if (value is Iterable) {
      for (final item in value) {
        add(key, item);
      }
      return;
    }
    parts.add(
      '${Uri.encodeComponent(key)}='
      '${Uri.encodeComponent(value.toString())}',
    );
  }

  for (final entry in params.entries) {
    add(entry.key, entry.value);
  }
  return parts.join('&');
}

final RegExp _schemePattern = RegExp(r'^[A-Za-z][A-Za-z\d+.-]*://');

String canonicalizeBaseUrl(String input) {
  final stripped = stripTrailingSlash(input);
  final match = _schemePattern.firstMatch(stripped);
  if (match == null) return stripped;
  return stripped.replaceRange(0, match.end, match.group(0)!.toLowerCase());
}

typedef BaseUrlGuess = ({String scheme, int? port});

bool hasUrlScheme(String input) => _schemePattern.hasMatch(input);

List<String> expandBaseUrlCandidates(String input, {required List<BaseUrlGuess> guesses}) {
  final trimmed = canonicalizeBaseUrl(input);
  if (trimmed.isEmpty) return const [];
  if (hasUrlScheme(trimmed)) return List.unmodifiable([trimmed]);

  final parsed = Uri.tryParse('http://$trimmed');
  if (parsed == null || parsed.host.isEmpty) return const [];

  final candidates = <String>[];
  final seen = <String>{};
  for (final guess in guesses) {
    final candidate = Uri(
      scheme: guess.scheme,
      userInfo: parsed.userInfo,
      host: parsed.host,
      port: parsed.hasPort ? parsed.port : guess.port,
      path: parsed.path,
    );
    final normalized = stripTrailingSlash(candidate.toString());
    if (normalized.isEmpty || !seen.add(normalized)) continue;
    candidates.add(normalized);
  }
  return List.unmodifiable(candidates);
}
