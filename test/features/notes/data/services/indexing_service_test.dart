import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_notes/features/notes/data/models/note_model.dart';
import 'package:mechanix_notes/features/notes/data/services/indexing_service.dart';
import 'package:mechanix_notes/features/notes/data/services/notes_index.dart';

void main() {
  final service = IndexingService();
  final updated = DateTime(2026, 11, 24, 18, 5, 1, 500);

  NoteModel note({
    String id = 'Trip.md',
    String title = 'Trip',
    String content = '# Trip\npack the passport',
    String previewText = 'pack the passport',
    bool isPinned = false,
    DateTime? updatedAt,
  }) => NoteModel(
    id: id,
    title: title,
    content: content,
    previewText: previewText,
    isPinned: isPinned,
    updatedAt: updatedAt ?? updated,
  );

  group('IndexingService.noteModelToMap', () {
    test('maps every schema field', () {
      final map = service.noteModelToMap(note());

      expect(map['id'], 'Trip.md');
      expect(map['title'], 'Trip');
      expect(map['preview_text'], 'pack the passport');
      expect(map['content'], contains('pack the passport'));
      expect(map['content'], isNot(contains('#')));
      expect(map['is_pinned'], isFalse);
      expect(map['updated_at'], updated.millisecondsSinceEpoch);
    });

    test('only uses field names defined in the schema', () {
      final schemaFields = NotesIndex.buildSchema().fields.map((f) => f.name);
      final map = service.noteModelToMap(note());

      expect(schemaFields, containsAll(map.keys));
    });

    test('maps is_pinned true when note is pinned', () {
      final map = service.noteModelToMap(note(isPinned: true));

      expect(map['is_pinned'], isTrue);
    });

    test('strips markdown tokens but keeps the words', () {
      final content =
          service.noteModelToMap(
                note(
                  content: '''
# blocks
... elephant
# Re Indexed
- [ ] checkbox
- [x] completed task
**bold** and `code`
''',
                ),
              )['content']
              as String;

      for (final token in ['- [ ]', '- [x]', '#', '**', '`']) {
        expect(content, isNot(contains(token)), reason: token);
      }
      for (final word in [
        'elephant',
        'Re Indexed',
        'checkbox',
        'completed task',
        'bold',
        'code',
      ]) {
        expect(content, contains(word), reason: word);
      }
    });

    test('keeps code, link text, strikethrough and italic words', () {
      final content =
          service.noteModelToMap(
                note(
                  content:
                      '```\nfinal answer = 42;\n```\n'
                      'see [the docs](https://example.com) and ~~old~~ *new* plan\n',
                ),
              )['content']
              as String;

      expect(content, contains('final answer = 42;'));
      expect(content, contains('the docs'));
      expect(content, isNot(contains('https://example.com')));
      expect(content, isNot(contains('```')));
      expect(content, isNot(contains('~~')));
      expect(content, contains('old'));
      expect(content, contains('new plan'));
    });

    test('keeps snake_case words intact', () {
      final content =
          service.noteModelToMap(note(content: 'rename my_var_name'))['content']
              as String;

      expect(content, contains('my_var_name'));
    });

    test('indexes the full note body', () {
      final body = 'word ' * 2000;
      final map = service.noteModelToMap(note(content: body));

      expect((map['content'] as String).trim(), body.trim());
    });
  });

  group('IndexingService.mapToMetaData', () {
    test('round-trips a note through its index map', () {
      final meta = service.mapToMetaData(
        service.noteModelToMap(note(isPinned: true)),
      );

      expect(meta.id, 'Trip.md');
      expect(meta.title, 'Trip');
      expect(meta.previewText, 'pack the passport');
      expect(meta.isPinned, isTrue);
      expect(meta.updatedAt, updated);
      expect(meta.snippet, isNull);
    });

    test('accepts updated_at as BigInt', () {
      final meta = service.mapToMetaData({
        'id': 'a.md',
        'updated_at': BigInt.from(updated.millisecondsSinceEpoch),
      });

      expect(meta.updatedAt, updated);
    });

    test('falls back to defaults for missing fields', () {
      final meta = service.mapToMetaData({});

      expect(meta.id, '');
      expect(meta.title, '');
      expect(meta.previewText, '');
      expect(meta.isPinned, isFalse);
      expect(meta.updatedAt, DateTime.fromMillisecondsSinceEpoch(0));
    });
  });

  group('IndexingService.noteModelToMetaData', () {
    test('copies the list fields without needing the body', () {
      final meta = IndexingService.noteModelToMetaData(
        note(
          content: '# Trip\nfull body is not needed for the list',
          previewText: 'full body',
          isPinned: true,
        ),
      );

      expect(meta.id, 'Trip.md');
      expect(meta.title, 'Trip');
      expect(meta.previewText, 'full body');
      expect(meta.isPinned, isTrue);
      expect(meta.updatedAt, updated);
      expect(meta.snippet, isNull);
    });
  });

  group('IndexingService.withSnippets', () {
    test('adds a snippet around the match, keeping the order', () async {
      final metas = await service.withSnippets([
        service.noteModelToMap(note()),
        service.noteModelToMap(note(id: 'Other.md', content: 'a passport')),
      ], 'passport');

      expect(metas.map((m) => m.id), ['Trip.md', 'Other.md']);
      expect(metas.first.snippet, contains('pack the passport'));
      expect(metas.last.snippet, 'a passport');
    });

    test('leaves the snippet empty when the text does not match', () async {
      final metas = await service.withSnippets([
        service.noteModelToMap(note()),
        {'id': 'empty.md', 'title': 'passport'},
      ], 'elephant');

      expect(metas.map((m) => m.snippet), [null, null]);
    });
  });
}
