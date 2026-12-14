import 'package:flutter/material.dart';
import 'package:mechanix_notes/core/utils/constants.dart';

class SearchTextHighlighter {
  static final _wordRegex = RegExp(r'[\p{L}\p{N}]+', unicode: true);

  static TextSpan highlight({
    required String text,
    required String query,
    required TextStyle baseStyle,
    required TextStyle highlightStyle,
  }) {
    if (text.isEmpty) {
      return TextSpan(text: '', style: baseStyle);
    }

    final terms = _wordRegex
        .allMatches(query.toLowerCase())
        .map((m) => m[0]!)
        .toSet()
        .toList();
    if (terms.isEmpty) {
      return TextSpan(text: text, style: baseStyle);
    }

    final spans = <TextSpan>[];
    var start = 0;
    for (final word in _wordRegex.allMatches(text)) {
      final lowerWord = word[0]!.toLowerCase();
      if (!terms.any((t) => matchesTerm(lowerWord, t))) continue;
      if (word.start > start) {
        spans.add(
          TextSpan(text: text.substring(start, word.start), style: baseStyle),
        );
      }
      spans.add(TextSpan(text: word[0], style: highlightStyle));
      start = word.end;
    }

    if (spans.isEmpty) {
      return TextSpan(text: text, style: baseStyle);
    }
    if (start < text.length) {
      spans.add(TextSpan(text: text.substring(start), style: baseStyle));
    }
    return TextSpan(children: spans);
  }

  @visibleForTesting
  static bool matchesTerm(String word, String term) {
    if (word.startsWith(term)) return true;
    const maxDist = Constants.searchFuzzyDistance;
    if (maxDist == 0) return false;
    final minLen = (term.length - maxDist).clamp(1, word.length);
    final maxLen = (term.length + maxDist).clamp(0, word.length);
    for (var len = minLen; len <= maxLen; len++) {
      if (_editDistance(word.substring(0, len), term, maxDist) <= maxDist) {
        return true;
      }
    }
    return false;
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

  static String cleanSnippet(String text, {String? title}) {
    if (text.isEmpty) return text;
    // Strip leading '#' characters, e.g. '# blocks' -> 'blocks', '... # blocks' -> '... blocks'
    var cleaned = text.replaceFirstMapped(
      RegExp(r'^(\s*(?:\.\.\.\s*)?)#+\s*'),
      (match) => match.group(1) ?? '',
    );

    if (title != null && title.trim().isNotEmpty) {
      final trimmedTitle = title.trim();
      final escapedTitle = RegExp.escape(trimmedTitle);
      final titlePattern = RegExp(
        r'^(?:\.\.\.\s*)?(?:<b>\s*' +
            escapedTitle +
            r'\s*</b>|' +
            escapedTitle +
            r')(?:\s*[:\-–—]\s*|\s+)',
        caseSensitive: false,
      );

      final stripped = cleaned.replaceFirst(titlePattern, '');
      if (stripped != cleaned) {
        cleaned = stripped.trim();
      }
    }

    return cleaned;
  }

  /// Parses and highlights text containing `<b>...</b>` tags (e.g. from Tantivy snippet).
  /// Text inside `<b>...</b>` is highlighted with [highlightStyle], everything else with [baseStyle].
  /// If no `<b>` tags exist, falls back to standard query highlighting.
  static TextSpan highlightSnippet({
    required String text,
    required String query,
    required TextStyle baseStyle,
    required TextStyle highlightStyle,
  }) {
    if (text.isEmpty) {
      return TextSpan(text: '', style: baseStyle);
    }

    if (!text.contains('<b>') || !text.contains('</b>')) {
      return highlight(
        text: text,
        query: query,
        baseStyle: baseStyle,
        highlightStyle: highlightStyle,
      );
    }

    final spans = <TextSpan>[];
    var cursor = 0;

    while (cursor < text.length) {
      final openTag = text.indexOf('<b>', cursor);
      if (openTag == -1) {
        spans.add(TextSpan(text: text.substring(cursor), style: baseStyle));
        break;
      }

      if (openTag > cursor) {
        spans.add(
          TextSpan(text: text.substring(cursor, openTag), style: baseStyle),
        );
      }

      final closeTag = text.indexOf('</b>', openTag + 3);
      if (closeTag == -1) {
        // Malformed closing tag, take remainder as normal text
        spans.add(
          TextSpan(text: text.substring(openTag + 3), style: baseStyle),
        );
        break;
      }

      final matchedText = text.substring(openTag + 3, closeTag);
      if (matchedText.isNotEmpty) {
        spans.add(TextSpan(text: matchedText, style: highlightStyle));
      }

      cursor = closeTag + 4;
    }

    return TextSpan(children: spans);
  }
}
