import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_notes/core/utils/helper.dart';
import 'package:mechanix_notes/core/utils/search_matcher.dart';

const _note = '''
# blocks
hello team worldI am ojas, this is notes app, how are we going to implement it its better

chiragbhai is good QAETSTET. Also chiragbhai is hardware engineer.

elephant
# Re Indexed
- [ ] checkbox
''';

void main() {
  final content = markdownToPlainText(_note);

  group('SearchMatcher.snippet', () {
    test('starts near a match deep in the note', () {
      final snippet = SearchMatcher.snippet(content, 'indexed')!;

      expect(snippet, startsWith('... '));
      // The match is close enough to the start to show in one line.
      expect(snippet.indexOf('Indexed'), lessThan(40));
      expect(snippet, contains('elephant Re Indexed checkbox'));
    });

    test('finds prefix and typo matches', () {
      expect(SearchMatcher.snippet(content, 'index'), contains('Indexed'));
      expect(SearchMatcher.snippet(content, 'hardwre'), contains('hardware'));
    });

    test('starts at the beginning when the match is near the start', () {
      final snippet = SearchMatcher.snippet(content, 'hello')!;

      expect(snippet, startsWith('blocks hello team'));
    });

    test('starts on a whole word, never mid-word', () {
      final snippet = SearchMatcher.snippet(content, 'engineer')!;
      final firstWord = snippet.substring(4).split(' ').first;

      expect(content.split(RegExp(r'\s+')), contains(firstWord));
    });

    test('collapses whitespace and caps the length', () {
      final snippet = SearchMatcher.snippet(
        'start ${'filler ' * 100}target ${'tail ' * 100}',
        'target',
      )!;

      expect(snippet, isNot(contains('\n')));
      expect(snippet, isNot(contains('  ')));
      expect(snippet, startsWith('... '));
      expect(snippet, endsWith(' ...'));
      expect(snippet.length, lessThanOrEqualTo(160 + 8));
    });

    test('returns null when nothing in the text matches', () {
      expect(SearchMatcher.snippet(content, 'zebra'), isNull);
      expect(SearchMatcher.snippet(content, '***'), isNull);
      expect(SearchMatcher.snippet('', 'hello'), isNull);
    });
  });

  test('terms are distinct lowercase words without punctuation', () {
    expect(SearchMatcher.terms('Trend, trend AND "notes"'), [
      'trend',
      'and',
      'notes',
    ]);
  });

  group('SearchMatcher.matchesTerm edge cases', () {
    test('returns false for empty word or term without throwing', () {
      expect(SearchMatcher.matchesTerm('', 'test'), isFalse);
      expect(SearchMatcher.matchesTerm('test', ''), isFalse);
      expect(SearchMatcher.matchesTerm('', ''), isFalse);
    });

    test('does not fuzzy-match single-character terms against unrelated words', () {
      expect(SearchMatcher.matchesTerm('zebra', 'b'), isFalse);
      expect(SearchMatcher.matchesTerm('beta', 'b'), isTrue);
      expect(SearchMatcher.snippet('apple orange cherry', 'plan b'), isNull);
      expect(
        SearchMatcher.snippet('${'filler ' * 20}beta', 'plan b'),
        endsWith('beta'),
      );
    });
  });
}
