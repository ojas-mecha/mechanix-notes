import 'package:mechanix_notes/core/utils/constants.dart';

class SearchMatcher {
  SearchMatcher._();

  static final wordRegex = RegExp(r'[\p{L}\p{N}]+', unicode: true);

  /// The distinct lowercase words of [query].
  static List<String> terms(String query) => wordRegex
      .allMatches(query.toLowerCase())
      .map((m) => m[0]!)
      .toSet()
      .toList();

  static bool matchesTerm(String word, String term) {
    if (word.isEmpty || term.isEmpty) return false;
    if (word.startsWith(term)) return true;
    const maxDist = Constants.searchFuzzyDistance;
    if (maxDist == 0 || term.length <= maxDist) return false;
    final minLen = (term.length - maxDist).clamp(1, word.length);
    final maxLen = (term.length + maxDist).clamp(0, word.length);
    for (var len = minLen; len <= maxLen; len++) {
      if (_editDistance(word.substring(0, len), term, maxDist) <= maxDist) {
        return true;
      }
    }
    return false;
  }

  /// Whether [word] (any case) matches any of the lowercase [terms].
  static bool matchesAny(String word, List<String> terms) {
    final lower = word.toLowerCase();
    return terms.any((t) => matchesTerm(lower, t));
  }

  static String? snippet(
    String text,
    String query, {
    int before = 30,
    int maxLength = 160,
  }) {
    final terms = SearchMatcher.terms(query);
    if (terms.isEmpty || text.isEmpty) return null;
    final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();

    RegExpMatch? hit;
    for (final m in wordRegex.allMatches(flat)) {
      if (matchesAny(m[0]!, terms)) {
        hit = m;
        break;
      }
    }
    if (hit == null) return null;

    // Start at a word boundary about [before] characters ahead of the match.
    var start = hit.start - before;
    if (start <= 0) {
      start = 0;
    } else {
      // Skip forward past the partial word so the excerpt starts on a word.
      final space = flat.indexOf(' ', start);
      start = (space != -1 && space < hit.start) ? space + 1 : hit.start;
    }

    var end = start + maxLength;
    if (end >= flat.length) {
      end = flat.length;
    } else {
      final space = flat.lastIndexOf(' ', end);
      if (space > hit.end) end = space;
    }

    final prefix = start > 0 ? '... ' : '';
    final suffix = end < flat.length ? ' ...' : '';
    return '$prefix${flat.substring(start, end).trim()}$suffix';
  }

  static int _editDistance(String a, String b, int limit) {
    if ((a.length - b.length).abs() > limit) return limit + 1;
    var prev2 = List<int>.filled(b.length + 1, 0);
    var prev = List<int>.generate(b.length + 1, (j) => j);
    var cur = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      cur[0] = i;
      var rowMin = cur[0];
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        var d = prev[j] + 1;
        if (cur[j - 1] + 1 < d) d = cur[j - 1] + 1;
        if (prev[j - 1] + cost < d) d = prev[j - 1] + cost;
        if (i > 1 &&
            j > 1 &&
            a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) &&
            a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1) &&
            prev2[j - 2] + 1 < d) {
          d = prev2[j - 2] + 1;
        }
        cur[j] = d;
        if (d < rowMin) rowMin = d;
      }
      if (rowMin > limit) return limit + 1;
      final t = prev2;
      prev2 = prev;
      prev = cur;
      cur = t;
    }
    return prev[b.length];
  }
}
