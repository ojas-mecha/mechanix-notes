import 'package:flutter/material.dart';
import 'package:mechanix_notes/core/utils/search_matcher.dart';

class SearchTextHighlighter {
  static final _leadingHashRegex = RegExp(r'^(\s*(?:\.\.\.\s*)?)#+\s*');

  static TextSpan highlight({
    required String text,
    required String query,
    required TextStyle baseStyle,
    required TextStyle highlightStyle,
  }) {
    if (text.isEmpty) {
      return TextSpan(text: '', style: baseStyle);
    }

    final terms = SearchMatcher.terms(query);
    if (terms.isEmpty) {
      return TextSpan(text: text, style: baseStyle);
    }

    final spans = <TextSpan>[];
    var start = 0;
    for (final word in SearchMatcher.wordRegex.allMatches(text)) {
      if (!SearchMatcher.matchesAny(word[0]!, terms)) continue;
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

  static String cleanSnippet(String text, {String? title}) {
    if (text.isEmpty) return text;
    // Strip leading '#' characters, e.g. '# blocks' -> 'blocks', '... # blocks' -> '... blocks'
    var cleaned = text.replaceFirstMapped(
      _leadingHashRegex,
      (match) => match.group(1) ?? '',
    );

    if (title != null && title.trim().isNotEmpty) {
      final escapedTitle = RegExp.escape(title.trim());
      final titlePattern = RegExp(
        r'^(?:\.\.\.\s*)?' + escapedTitle + r'(?:\s*[:\-–—]\s*|\s+)',
        caseSensitive: false,
      );

      final stripped = cleaned.replaceFirst(titlePattern, '');
      if (stripped != cleaned) {
        cleaned = stripped.trim();
      }
    }

    return cleaned;
  }
}
