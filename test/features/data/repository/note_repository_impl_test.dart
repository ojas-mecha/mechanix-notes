import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_notes/core/exceptions/storage_exception.dart';
import 'package:mechanix_notes/features/notes/data/models/note_metadata.dart';
import 'package:mechanix_notes/features/notes/data/models/note_model.dart';
import 'package:mechanix_notes/features/notes/data/models/search_page.dart';
import 'package:mechanix_notes/features/notes/data/repository/note_repository.dart';
import 'package:mechanix_notes/features/notes/data/repository/note_repository_impl.dart';
import 'package:mechanix_notes/features/notes/data/services/indexing_service.dart';
import 'package:mechanix_notes/features/notes/data/services/note_file_storage.dart';
import 'package:mechanix_notes/features/notes/data/services/pin_storage.dart';
import 'package:mocktail/mocktail.dart';

// ---------------------------------------------------------------------------
// Mocks & Fakes
// ---------------------------------------------------------------------------

class MockIndexingService extends Mock implements IndexingService {}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

NoteModel _makeNote({
  required String id,
  required String title,
  String previewText = '',
  DateTime? updatedAt,
  bool isPinned = false,
  String? fileName,
}) {
  final now = DateTime.now();
  return NoteModel(
    id: id,
    title: title,
    content: 'content',
    previewText: previewText,
    updatedAt: updatedAt ?? now,
    isPinned: isPinned,
    fileName: fileName,
  );
}

NoteMetaData _makeDoc({
  required String id,
  required String title,
  String previewText = '',
  bool isPinned = false,
  DateTime? updatedAt,
}) {
  return _makeMetaData(
    id: id,
    title: title,
    previewText: previewText,
    isPinned: isPinned,
    updatedAt: updatedAt,
  );
}

NoteMetaData _makeMetaData({
  required String id,
  required String title,
  String previewText = '',
  DateTime? updatedAt,
  bool isPinned = false,
}) {
  final now = DateTime.now();
  return NoteMetaData(
    id: id,
    title: title,
    previewText: previewText,
    updatedAt: updatedAt ?? now,
    isPinned: isPinned,
  );
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  late MockIndexingService mockIndexingService;
  late NoteFileStorage fileStorage;
  late Directory tempDir;
  late NoteRepositoryImpl repository;

  setUpAll(() {
    registerFallbackValue(
      NoteModel(
        id: '',
        title: '',
        content: '',
        updatedAt: DateTime.now(),
        previewText: '',
      ),
    );
  });

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('note_repo_impl_test_');
    fileStorage = NoteFileStorage(notesDirectory: tempDir);
    mockIndexingService = MockIndexingService();
    repository = NoteRepositoryImpl(
      indexingService: mockIndexingService,
      fileStorage: fileStorage,
    );

    // Setup default indexing stubs
    when(() => mockIndexingService.initialize()).thenAnswer((_) async {});
    when(() => mockIndexingService.upsertNote(any())).thenAnswer((_) async {});
    when(() => mockIndexingService.upsertNotesBatch(any())).thenAnswer((
      invocation,
    ) async {
      final notes = invocation.positionalArguments[0] as List<NoteModel>;
      for (final note in notes) {
        await mockIndexingService.upsertNote(note);
      }
    });
    when(
      () => mockIndexingService.deleteNotesBatch(any()),
    ).thenAnswer((_) async {});
    when(
      () => mockIndexingService.getNotes(
        skip: any(named: 'skip'),
        take: any(named: 'take'),
      ),
    ).thenAnswer((_) async => []);
    when(
      () => mockIndexingService.search(any()),
    ).thenAnswer((_) async => const SearchPage());
    when(
      () => mockIndexingService.getAllMetadata(),
    ).thenAnswer((_) async => []);
  });

  Future<void> pinOnDisk(List<String> ids) async {
    final pins = PinStorage(notesDirectory: tempDir);
    for (final id in ids) {
      await pins.toggle(id);
    }
  }

  Future<Set<String>> pinsOnDisk() async {
    final pins = PinStorage(notesDirectory: tempDir);
    await pins.load();
    return pins.pinnedIds;
  }

  tearDown(() async {
    await repository.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  // -------------------------------------------------------------------------
  // watchNotes
  // -------------------------------------------------------------------------

  group('watchNotes', () {
    test('emits initial notes and re-emits when a note is updated', () async {
      final note1 = _makeMetaData(id: '1', title: 'Note 1');
      final note2 = _makeMetaData(id: '2', title: 'Note 2');

      when(
        () => mockIndexingService.getNotes(
          skip: any(named: 'skip'),
          take: any(named: 'take'),
        ),
      ).thenAnswer((_) async => [note1]);

      final lists = StreamIterator(repository.watchNotes());

      try {
        expect(await lists.moveNext(), isTrue);
        expect(lists.current.first.id, '1');

        when(
          () => mockIndexingService.getNotes(
            skip: any(named: 'skip'),
            take: any(named: 'take'),
          ),
        ).thenAnswer((_) async => [note1, note2]);

        await repository.upsertNote(_makeNote(id: '2', title: 'Note 2'));

        expect(await lists.moveNext(), isTrue);
        expect(lists.current.length, 2);
      } finally {
        await lists.cancel();
      }
    });

    test('reads the index once, then applies saves, renames and deletes '
        'without re-reading it', () async {
      when(
        () => mockIndexingService.getNotes(
          skip: any(named: 'skip'),
          take: any(named: 'take'),
        ),
      ).thenAnswer(
        (_) async => [
          _makeMetaData(
            id: 'Old.md',
            title: 'Old',
            updatedAt: DateTime(2026, 1, 1),
          ),
        ],
      );

      final lists = StreamIterator(repository.watchNotes());
      List<String> ids() => lists.current.map((n) => n.id).toList();

      try {
        expect(await lists.moveNext(), isTrue);
        expect(ids(), ['Old.md']);

        // New note: appears at the top (most recently updated).
        final created = await repository.upsertNote(
          _makeNote(id: 'uuid-1', title: 'Fresh')..content = '# Fresh',
        );
        expect(await lists.moveNext(), isTrue);
        expect(created, 'Fresh.md');
        expect(ids(), ['Fresh.md', 'Old.md']);

        // Title change renames the file: one emission, entry replaced.
        await repository.upsertNote(
          _makeNote(id: 'Fresh.md', title: 'Renamed', fileName: 'Fresh.md')
            ..content = '# Renamed',
        );
        expect(await lists.moveNext(), isTrue);
        expect(ids(), ['Renamed.md', 'Old.md']);

        when(
          () => mockIndexingService.getDocument('Renamed.md'),
        ).thenAnswer((_) async => null);
        await repository.deleteNotes(['Renamed.md']);
        expect(await lists.moveNext(), isTrue);
        expect(ids(), ['Old.md']);

        verify(
          () => mockIndexingService.getNotes(
            skip: any(named: 'skip'),
            take: any(named: 'take'),
          ),
        ).called(1);
      } finally {
        await lists.cancel();
      }
    });

    test('keeps pinned notes first', () async {
      await pinOnDisk(['Pinned.md']);
      when(
        () => mockIndexingService.getNotes(
          skip: any(named: 'skip'),
          take: any(named: 'take'),
        ),
      ).thenAnswer(
        (_) async => [
          _makeMetaData(
            id: 'Pinned.md',
            title: 'Pinned',
            updatedAt: DateTime(2020),
          ),
        ],
      );

      final lists = StreamIterator(repository.watchNotes());
      try {
        expect(await lists.moveNext(), isTrue);
        await repository.upsertNote(
          _makeNote(id: 'n', title: 'Newer')..content = '# Newer',
        );
        expect(await lists.moveNext(), isTrue);
        expect(lists.current.map((n) => n.id), ['Pinned.md', 'Newer.md']);
      } finally {
        await lists.cancel();
      }
    });

    test('re-reads the index after a disk sync', () async {
      when(
        () => mockIndexingService.getNotes(
          skip: any(named: 'skip'),
          take: any(named: 'take'),
        ),
      ).thenAnswer((_) async => []);

      final lists = StreamIterator(repository.watchNotes());
      try {
        expect(await lists.moveNext(), isTrue);
        File('${tempDir.path}/External.md').writeAsStringSync('# External');
        when(
          () => mockIndexingService.getNotes(
            skip: any(named: 'skip'),
            take: any(named: 'take'),
          ),
        ).thenAnswer(
          (_) async => [_makeMetaData(id: 'External.md', title: 'External')],
        );

        expect(await repository.syncNotesFromDisk(), 1);
        expect(await lists.moveNext(), isTrue);

        expect(lists.current.map((n) => n.id), ['External.md']);
        verify(
          () => mockIndexingService.getNotes(
            skip: any(named: 'skip'),
            take: any(named: 'take'),
          ),
        ).called(2);
      } finally {
        await lists.cancel();
      }
    });

    test('does not subscribe if cancelled while initializing', () async {
      final init = Completer<void>();
      when(
        () => mockIndexingService.initialize(),
      ).thenAnswer((_) => init.future);

      final sub = repository.watchNotes().listen((_) {});
      await pumpEventQueue();
      await sub.cancel();
      init.complete();
      await pumpEventQueue();

      verifyNever(
        () => mockIndexingService.getNotes(
          skip: any(named: 'skip'),
          take: any(named: 'take'),
        ),
      );
    });

    test('re-throws when indexingService.initialize fails', () async {
      when(
        () => mockIndexingService.initialize(),
      ).thenAnswer((_) => Future.error(StateError('init failed')));

      expect(() => repository.watchNotes().first, throwsA(isA<StateError>()));
    });
  });

  group('getNotes', () {
    test('returns empty list when index is empty', () async {
      when(
        () => mockIndexingService.getNotes(skip: 0, take: 10),
      ).thenAnswer((_) async => []);

      final result = await repository.getNotes(0, 10);

      expect(result, isEmpty);
    });

    test('returns NoteMetaData list when index has notes', () async {
      final meta1 = _makeMetaData(id: '1', title: 'Note 1');
      final meta2 = _makeMetaData(id: '2', title: 'Note 2');

      when(
        () => mockIndexingService.getNotes(skip: 0, take: 10),
      ).thenAnswer((_) async => [meta1, meta2]);

      final result = await repository.getNotes(0, 10);

      expect(result, hasLength(2));
      expect(result.map((n) => n.id), containsAll(['1', '2']));
    });

    test('returns empty list and does not throw on exception', () async {
      when(
        () => mockIndexingService.getNotes(skip: 0, take: 10),
      ).thenThrow(Exception('Tantivy error'));

      final result = await repository.getNotes(0, 10);

      expect(result, isEmpty);
    });
  });

  // -------------------------------------------------------------------------
  // getNoteById
  // -------------------------------------------------------------------------

  group('getNoteById & getNoteMetaData', () {
    test('returns metadata of single note by id correctly', () async {
      final meta = _makeMetaData(id: 'solo', title: 'Solo Note');
      when(
        () => mockIndexingService.getNoteMetaData('solo'),
      ).thenAnswer((_) async => meta);

      final result = await repository.getNoteMetaData('solo');

      expect(result, isNotNull);
      expect(result!.id, equals('solo'));
      expect(result.title, equals('Solo Note'));
    });

    test('returns NoteModel by id correctly', () async {
      final fileName = await fileStorage.createNoteFile(
        title: 'Solo Note',
        markdown: '# Solo Note\nbody',
      );
      await pinOnDisk([fileName]);
      final doc = _makeDoc(id: fileName, title: 'Solo Note');
      when(
        () => mockIndexingService.getDocument(fileName),
      ).thenAnswer((_) async => doc);

      final result = await repository.getNoteById(fileName);

      expect(result, isNotNull);
      expect(result!.id, equals('Solo Note.md'));
      expect(result.fileName, equals('Solo Note.md'));
      expect(result.title, equals('Solo Note'));
      expect(result.content, equals('# Solo Note\nbody'));
      expect(result.isPinned, isTrue);
    });

    test(
      'returns null and purges the index entry when file is missing',
      () async {
        final doc = _makeDoc(id: 'orphan.md', title: 'Orphan');
        when(
          () => mockIndexingService.getDocument('orphan.md'),
        ).thenAnswer((_) async => doc);

        final result = await repository.getNoteById('orphan.md');
        await Future<void>.delayed(Duration.zero);

        expect(result, isNull);
        verify(
          () => mockIndexingService.deleteNotesBatch(['orphan.md']),
        ).called(1);
      },
    );

    test('returns null when document not found in Tantivy', () async {
      when(
        () => mockIndexingService.getDocument('missing'),
      ).thenAnswer((_) async => null);

      final result = await repository.getNoteById('missing');

      expect(result, isNull);
    });
  });

  // -------------------------------------------------------------------------
  // deleteNotes & upsertNote
  // -------------------------------------------------------------------------

  group('deleteNotes & upsertNote', () {
    test('deleteNotes calls deleteNotesBatch and deletes files', () async {
      final id1 = await fileStorage.createNoteFile(
        title: 'Note 1',
        markdown: 'content 1',
      );
      final id2 = await fileStorage.createNoteFile(
        title: 'Note 2',
        markdown: 'content 2',
      );

      await repository.deleteNotes([id1, id2]);

      verify(
        () => mockIndexingService.deleteNotesBatch(['Note 1.md', 'Note 2.md']),
      ).called(1);
      expect(await fileStorage.noteFileExists('Note 1.md'), isFalse);
      expect(await fileStorage.noteFileExists('Note 2.md'), isFalse);
    });

    test(
      'upsertNote writes full markdown to .md file and updates Tantivy',
      () async {
        when(
          () => mockIndexingService.getDocument('save-test'),
        ).thenAnswer((_) async => null);

        final note = _makeNote(
          id: 'save-test',
          title: 'File Test',
          previewText: 'preview',
        );
        note.content = 'My awesome note content';

        await repository.upsertNote(note);

        expect(await fileStorage.noteFileExists('File Test.md'), isTrue);
        final savedContent = await fileStorage.readNoteContent('File Test.md');
        expect(savedContent, contains('My awesome note content'));
        expect(savedContent, equals('My awesome note content\n'));
        expect(savedContent, isNot(contains('mechanix:id')));

        verify(() => mockIndexingService.upsertNote(any())).called(1);
      },
    );

    test('upsertNote on a title change renames the file, returns the new id '
        'and emits NoteRenamed', () async {
      final created = await repository.upsertNote(
        _makeNote(id: 'uuid-1', title: 'Foo')..content = '# Foo',
      );
      expect(created, 'Foo.md');

      final renamed = expectLater(
        repository.noteRenames,
        emits(
          isA<NoteRenamed>()
              .having((r) => r.oldId, 'oldId', 'Foo.md')
              .having((r) => r.newId, 'newId', 'Bar.md'),
        ),
      );
      final updated = await repository.upsertNote(
        _makeNote(id: 'Foo.md', title: 'Bar', fileName: 'Foo.md')
          ..content = '# Bar',
      );
      await renamed;

      expect(updated, 'Bar.md');
      final names = tempDir.listSync().map((e) => e.uri.pathSegments.last);
      expect(names, ['Bar.md']);
    });

    test(
      'upsertNote throws NoteFileMissingException instead of writing a copy',
      () async {
        await fileStorage.createNoteFile(title: 'Hello', markdown: 'other');

        await expectLater(
          repository.upsertNote(
            _makeNote(id: 'gone.md', title: 'Hello', fileName: 'gone.md'),
          ),
          throwsA(isA<NoteFileMissingException>()),
        );
        final names = tempDir.listSync().map((e) => e.uri.pathSegments.last);
        expect(names, ['Hello.md']);
        verifyNever(() => mockIndexingService.upsertNote(any()));
      },
    );

    test(
      'getNoteById reads full markdown from .md file using fileName',
      () async {
        await fileStorage.createNoteFile(
          title: 'Open Test',
          markdown: 'Body text here',
        );

        final doc = _makeDoc(id: 'Open Test.md', title: 'Open Test');
        when(
          () => mockIndexingService.getDocument('Open Test.md'),
        ).thenAnswer((_) async => doc);

        final note = await repository.getNoteById('Open Test.md');

        expect(note, isNotNull);
        expect(note!.content, equals('Body text here'));
      },
    );
  });

  // -------------------------------------------------------------------------
  // searchNotes
  // -------------------------------------------------------------------------

  group('searchNotes', () {
    test('returns the requested page from IndexingService', () async {
      final page = SearchPage(
        notes: [_makeMetaData(id: '1', title: 'matching title')],
        hasMore: true,
      );
      when(
        () => mockIndexingService.search('match', offset: 20),
      ).thenAnswer((_) async => page);

      expect(await repository.searchNotes('match', offset: 20), same(page));
    });

    test('returns an empty page when the index fails', () async {
      when(
        () => mockIndexingService.search('match'),
      ).thenThrow(Exception('index error'));

      final page = await repository.searchNotes('match');

      expect(page.notes, isEmpty);
      expect(page.hasMore, isFalse);
    });
  });

  // -------------------------------------------------------------------------
  // togglePinNote
  // -------------------------------------------------------------------------

  group('togglePinNote', () {
    void write(String name) =>
        File('${tempDir.path}/$name').writeAsStringSync('# $name');

    test('saves the pin without touching the index', () async {
      write('a.md');

      expect(await repository.togglePinNote('a.md'), isTrue);
      expect(await pinsOnDisk(), {'a.md'});
      expect(await repository.togglePinNote('a.md'), isFalse);
      expect(await pinsOnDisk(), isEmpty);

      verifyNever(() => mockIndexingService.upsertNote(any()));
    });

    test('updates the list without reading it again', () async {
      write('a.md');
      write('b.md');
      when(
        () => mockIndexingService.getNotes(
          skip: any(named: 'skip'),
          take: any(named: 'take'),
        ),
      ).thenAnswer(
        (_) async => [
          _makeMetaData(id: 'b.md', title: 'B', updatedAt: DateTime(2026)),
          _makeMetaData(id: 'a.md', title: 'A', updatedAt: DateTime(2025)),
        ],
      );
      final lists = StreamIterator(repository.watchNotes());
      await lists.moveNext();
      expect(lists.current.map((n) => n.id), ['b.md', 'a.md']);

      await repository.togglePinNote('a.md');

      await lists.moveNext();
      expect(lists.current.map((n) => (n.id, n.isPinned)), [
        ('a.md', true),
        ('b.md', false),
      ]);
      verify(
        () => mockIndexingService.getNotes(
          skip: any(named: 'skip'),
          take: any(named: 'take'),
        ),
      ).called(1);
      await lists.cancel();
    });

    test('does nothing for a note that has no file', () async {
      expect(await repository.togglePinNote('gone.md'), isFalse);
      expect(await pinsOnDisk(), isEmpty);
    });

    test('keeps the old state when the pin cannot be saved', () async {
      write('a.md');
      await pinOnDisk(['a.md']);
      Directory('${tempDir.path}/.mechanix/pins.json.tmp').createSync();

      expect(await repository.togglePinNote('a.md'), isTrue);
    });
  });

  group('pins follow the note', () {
    setUp(() {
      when(
        () => mockIndexingService.getDocument(any()),
      ).thenAnswer((_) async => null);
    });

    test('a new note keeps the pin chosen in the editor', () async {
      final id = await repository.upsertNote(
        _makeNote(id: 'temp', title: 'New', isPinned: true),
      );

      expect(await pinsOnDisk(), {id});
      expect((await repository.getNoteById(id))!.isPinned, isTrue);
    });

    test('a new note does not inherit a leftover pin of its name', () async {
      await pinOnDisk(['New.md']);

      await repository.upsertNote(_makeNote(id: 'temp', title: 'New'));

      expect(await pinsOnDisk(), isEmpty);
    });

    test('saving with an outdated pin value changes nothing', () async {
      final id = await repository.upsertNote(
        _makeNote(id: 'temp', title: 'Note'),
      );
      await repository.togglePinNote(id);

      await repository.upsertNote(
        _makeNote(id: id, fileName: id, title: 'Note', isPinned: false),
      );

      expect(await pinsOnDisk(), {id});
    });

    test('renaming moves the pin and deleting removes it', () async {
      final id = await repository.upsertNote(
        _makeNote(id: 'temp', title: 'Old', isPinned: true),
      );
      final renamed = await repository.upsertNote(
        _makeNote(id: id, fileName: id, title: 'New'),
      );
      expect(renamed, 'New.md');
      expect(await pinsOnDisk(), {'New.md'});

      await repository.deleteNotes([renamed]);
      expect(await pinsOnDisk(), isEmpty);
    });

    test('a pin that cannot be saved does not break saving the note', () async {
      Directory(
        '${tempDir.path}/.mechanix/pins.json.tmp',
      ).createSync(recursive: true);

      final id = await repository.upsertNote(
        _makeNote(id: 'temp', title: 'Note', isPinned: true),
      );

      expect(id, 'Note.md');
      final notes = tempDir.listSync().whereType<File>();
      expect(notes.map((f) => f.uri.pathSegments.last), ['Note.md']);
      expect((await repository.getNoteById(id))!.isPinned, isTrue);
    });

    test('disk sync forgets only pins whose file is gone', () async {
      File('${tempDir.path}/a.md').writeAsStringSync('# A');
      await pinOnDisk(['a.md', 'gone.md']);

      await repository.syncNotesFromDisk();

      expect(await pinsOnDisk(), {'a.md'});
    });
  });

  // -------------------------------------------------------------------------
  // syncNotesFromDisk
  // -------------------------------------------------------------------------

  group('syncNotesFromDisk', () {
    test(
      'indexes newly dropped .md files without writing an ID tag to them',
      () async {
        final file = File('${tempDir.path}/external_note.md');
        const original = '# External Title\nBody of external note';
        await file.writeAsString(original);

        final updatedCount = await repository.syncNotesFromDisk();

        expect(updatedCount, equals(1));
        verify(
          () => mockIndexingService.upsertNote(
            any(
              that: isA<NoteModel>()
                  .having((n) => n.title, 'title', 'External Title')
                  .having((n) => n.fileName, 'fileName', 'external_note.md'),
            ),
          ),
        ).called(1);

        // File on disk is left untouched
        expect(await file.readAsString(), equals(original));
      },
    );

    test(
      'purges ghost notes from Tantivy whose files were deleted on disk',
      () async {
        final ghostDoc = _makeDoc(id: 'ghost-1', title: 'Ghost Note');
        when(
          () => mockIndexingService.getAllMetadata(),
        ).thenAnswer((_) async => [ghostDoc]);

        final updatedCount = await repository.syncNotesFromDisk();

        expect(updatedCount, equals(1));
        verify(
          () => mockIndexingService.deleteNotesBatch(['ghost-1']),
        ).called(1);
      },
    );

    test(
      're-indexes unchanged files whose stored title has Markdown',
      () async {
        final file = File('${tempDir.path}/stress.md');
        await file.writeAsString('# Markdown **Stress** Test\nBody\n');
        final stat = await file.stat();

        final doc = _makeDoc(
          id: 'stress.md',
          title: 'Markdown **Stress** Test',
          updatedAt: stat.modified,
        );
        when(
          () => mockIndexingService.getAllMetadata(),
        ).thenAnswer((_) async => [doc]);

        expect(await repository.syncNotesFromDisk(), equals(1));
        verify(
          () => mockIndexingService.upsertNote(
            any(
              that: isA<NoteModel>().having(
                (n) => n.title,
                'title',
                'Markdown Stress Test',
              ),
            ),
          ),
        ).called(1);
      },
    );

    test('leaves unchanged files with a clean title alone', () async {
      final file = File('${tempDir.path}/clean.md');
      await file.writeAsString('# Markdown Stress Test\nBody\n');
      final stat = await file.stat();

      final doc = _makeDoc(
        id: 'clean.md',
        title: 'Markdown Stress Test',
        updatedAt: stat.modified,
      );
      when(
        () => mockIndexingService.getAllMetadata(),
      ).thenAnswer((_) async => [doc]);

      expect(await repository.syncNotesFromDisk(), equals(0));
      verifyNever(() => mockIndexingService.upsertNote(any()));
    });

    test(
      're-indexes files whose modified time is newer than indexed updatedAt',
      () async {
        final file = File('${tempDir.path}/modified_note.md');
        await file.writeAsString('# Updated Title\nUpdated Body\n');

        final oldUpdatedAt = DateTime.now().subtract(
          const Duration(minutes: 10),
        );
        final doc = _makeDoc(
          id: 'modified_note.md',
          title: 'Old Title',
          updatedAt: oldUpdatedAt,
        );
        when(
          () => mockIndexingService.getAllMetadata(),
        ).thenAnswer((_) async => [doc]);

        final updatedCount = await repository.syncNotesFromDisk();

        expect(updatedCount, equals(1));
        verify(
          () => mockIndexingService.upsertNote(
            any(
              that: isA<NoteModel>()
                  .having((n) => n.id, 'id', 'modified_note.md')
                  .having((n) => n.title, 'title', 'Updated Title'),
            ),
          ),
        ).called(1);
        verifyNever(() => mockIndexingService.deleteNotesBatch(any()));
      },
    );

    test(
      're-indexes legacy UUID docs with filename ID and purges old index entry',
      () async {
        final file = File('${tempDir.path}/renamed_note.md');
        await file.writeAsString('# Note 1\nBody\n');
        final fileModified = (await file.stat()).modified;

        final doc = _makeDoc(
          id: 'legacy-uuid-1',
          title: 'Note 1',
          updatedAt: fileModified,
        );
        when(
          () => mockIndexingService.getAllMetadata(),
        ).thenAnswer((_) async => [doc]);

        final updatedCount = await repository.syncNotesFromDisk();

        expect(updatedCount, equals(2));
        verify(
          () => mockIndexingService.upsertNote(
            any(
              that: isA<NoteModel>()
                  .having((n) => n.id, 'id', 'renamed_note.md')
                  .having((n) => n.fileName, 'fileName', 'renamed_note.md'),
            ),
          ),
        ).called(1);
        verify(
          () => mockIndexingService.deleteNotesBatch(['legacy-uuid-1']),
        ).called(1);
      },
    );

    test(
      'purges ghost note from Tantivy and returns null when file is missing from disk (Alternative 2)',
      () async {
        final doc = _makeDoc(id: 'ghost-note', title: 'Ghost Title');
        when(
          () => mockIndexingService.getDocument('ghost-note'),
        ).thenAnswer((_) async => doc);

        final result = await repository.getNoteById('ghost-note');

        expect(result, isNull);
        verify(
          () => mockIndexingService.deleteNotesBatch(['ghost-note']),
        ).called(1);
      },
    );

    test(
      'batches multiple modified notes into a single upsertNotesBatch call',
      () async {
        final file1 = File('${tempDir.path}/note1.md');
        await file1.writeAsString('# Note 1\nBody 1\n');
        final file2 = File('${tempDir.path}/note2.md');
        await file2.writeAsString('# Note 2\nBody 2\n');

        final updatedCount = await repository.syncNotesFromDisk();

        expect(updatedCount, equals(2));
        verify(
          () => mockIndexingService.upsertNotesBatch(
            any(
              that: isA<List<NoteModel>>().having(
                (list) => list.map((n) => n.id).toList(),
                'ids',
                containsAll(['note1.md', 'note2.md']),
              ),
            ),
          ),
        ).called(1);
      },
    );

    test(
      'matches an unmodified file to its note by filename and skips re-indexing',
      () async {
        final file = File('${tempDir.path}/unmodified.md');
        await file.writeAsString('# Unmodified\nBody\n');

        final stat = await file.stat();
        final doc = _makeDoc(
          id: 'unmodified.md',
          title: 'Unmodified',
          updatedAt: stat.modified,
        );
        when(
          () => mockIndexingService.getAllMetadata(),
        ).thenAnswer((_) async => [doc]);

        final updatedCount = await repository.syncNotesFromDisk();

        expect(updatedCount, equals(0));
        verifyNever(() => mockIndexingService.upsertNotesBatch(any()));
        verifyNever(() => mockIndexingService.upsertNote(any()));
        verifyNever(() => mockIndexingService.deleteNotesBatch(any()));
      },
    );
  });
}
