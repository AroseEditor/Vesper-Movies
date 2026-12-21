class RelevanceScorer {
  static double score({required String title, required String query}) {
    final cleanTitle = _normalize(title);
    final cleanQuery = _normalize(query);

    if (cleanTitle.isEmpty || cleanQuery.isEmpty) return 0.0;

    final strippedTitle = _stripArticles(cleanTitle);
    final strippedQuery = _stripArticles(cleanQuery);

    if (cleanTitle == cleanQuery || strippedTitle == strippedQuery) {
      return 10000.0;
    }

    double totalScore = 0.0;

    if (cleanTitle.contains(cleanQuery) || strippedTitle.contains(strippedQuery)) {
      totalScore += 5000.0;
    }

    if (cleanTitle.startsWith(cleanQuery) || strippedTitle.startsWith(strippedQuery)) {
      totalScore += 3000.0;
    }

    final queryTokens = cleanQuery.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final titleTokens = cleanTitle.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toSet();

    if (queryTokens.isNotEmpty) {
      int matchedCount = 0;

      for (int i = 0; i < queryTokens.length; i++) {
        final qToken = queryTokens[i];
        if (titleTokens.contains(qToken)) {
          matchedCount++;
        } else {
          final isPartialMatch = titleTokens.any((t) => t.contains(qToken) || qToken.contains(t));
          if (isPartialMatch) {
            matchedCount++;
          }
        }
      }

      final tokenMatchRatio = matchedCount / queryTokens.length;

      if (queryTokens.length > 1 && tokenMatchRatio < 1.0) {
        totalScore = (totalScore + (tokenMatchRatio * 200.0)) * 0.1;
      } else {
        totalScore += tokenMatchRatio * 1000.0;
        if (tokenMatchRatio == 1.0) {
          totalScore += 2000.0;
        }
      }
    }

    return totalScore;
  }

  static String _stripArticles(String s) {
    return s.replaceAll(RegExp(r'^(?:the|a|an)\s+', caseSensitive: false), '').trim();
  }

  static String _normalize(String input) {
    return input
        .toLowerCase()
        .replaceAll(RegExp(r'[^\w\s]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
