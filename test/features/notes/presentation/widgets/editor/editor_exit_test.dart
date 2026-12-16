import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_markdown_editor/live_markdown_editor.dart';
import 'package:mechanix_notes/core/exceptions/storage_exception.dart';
import 'package:mechanix_notes/features/notes/bloc/notes/notes_bloc.dart';
import 'package:mechanix_notes/features/notes/data/models/note_metadata.dart';
import 'package:mechanix_notes/features/notes/data/models/note_model.dart';
import 'package:mechanix_notes/features/notes/data/repository/note_repository.dart';
import 'package:mechanix_notes/features/notes/presentation/screens/editor.dart';
import 'package:mechanix_notes/features/notes/presentation/widgets/editor/editor_content.dart';
import 'package:mechanix_notes/features/notes/presentation/widgets/editor/editor_top_bar.dart';
import 'package:mechanix_notes/features/notes/presentation/widgets/editor/editor_trash_confirmation_sheet.dart';
import 'package:mechanix_notes/features/notes/presentation/widgets/editor/markdown_controller_provider.dart';
import 'package:mechanix_notes/l10n/notes_localizations.dart';
import 'package:widgets/widgets.dart';

/// In-memory notes folder whose saves can be slow or fail.
class _SlowRepository extends Fake implements NoteRepository {
  final files = <String, String>{'Note.md': '# Note\nold'};
  final renames = StreamController<NoteRenamed>.broadcast();
  Duration saveDelay = Duration.zero;
  bool failSaves = false;

  @override
  Future<String> upsertNote(NoteModel note) async {
    final existing = note.fileName;
    final content = note.content;
    await Future<void>.delayed(saveDelay);
    if (failSaves) throw DbFullException('full', 1018);
    if (existing != null && !files.containsKey(existing)) {
      throw NoteFileMissingException(existing);
    }
    final name = existing ?? 'New.md';
    files[name] = content;
    return name;
  }

  @override
  Future<NoteModel?> getNoteById(String id) async {
    final content = files[id];
    if (content == null) return null;
    return NoteModel(
      id: id,
      title: 'Note',
      content: content,
      previewText: '',
      fileName: id,
      updatedAt: DateTime(2026),
    );
  }

  @override
  Future<void> deleteNotes(List<String> ids) async => ids.forEach(files.remove);

  @override
  Stream<List<NoteMetaData>> watchNotes() => const Stream.empty();

  @override
  Stream<NoteRenamed> get noteRenames => renames.stream;

  @override
  Future<int> syncNotesFromDisk() async => 0;
}

void main() {
  const slow = Duration(milliseconds: 1500);
  const autoSaveDelay = Duration(milliseconds: 2010);
  late _SlowRepository repository;

  setUp(() => repository = _SlowRepository());
  tearDown(() => repository.renames.close());

  Future<void> settle(WidgetTester tester, [int steps = 50]) async {
    for (var i = 0; i < steps; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> openEditor(WidgetTester tester, {String? noteId}) async {
    await tester.pumpWidget(
      RepositoryProvider<NoteRepository>.value(
        value: repository,
        child: BlocProvider(
          create: (_) => NotesBloc(noteRepository: repository),
          child: MaterialApp(
            theme: MechanixTheme.dark,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(body: Text('HomeScreen')),
            routes: {'/editor': (_) => const EditorScreen()},
          ),
        ),
      ),
    );
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .pushNamed('/editor', arguments: {'noteId': noteId}),
    );
    await settle(tester, 10);
  }

  MarkdownEditorController controllerOf(WidgetTester tester) =>
      MarkdownControllerProvider.of(
        tester.element(find.byType(EditorContent)),
      ).controller;

  Future<void> type(WidgetTester tester, String text) async {
    controllerOf(tester).text = text;
    await tester.pump();
  }

  Future<void> pressEsc(WidgetTester tester) =>
      tester.sendKeyEvent(LogicalKeyboardKey.escape);

  Future<void> openTrashSheet(WidgetTester tester) async {
    await tester.tap(
      find
          .descendant(
            of: find.byType(EditorTopBar),
            matching: find.byType(MechanixIconButton),
          )
          .last,
    );
    await settle(tester, 5);
    await tester.tap(find.text('Delete'));
    await settle(tester, 5);
  }

  void confirmTrash(WidgetTester tester) => tester
      .widget<EditorTrashConfirmationSheet>(
        find.byType(EditorTrashConfirmationSheet),
      )
      .onConfirm();

  void expectClosed() {
    expect(find.byType(EditorScreen), findsNothing);
    expect(find.text('HomeScreen'), findsOneWidget);
  }

  group('leaving the editor', () {
    testWidgets('Esc during an auto-save stays open until the last text is '
        'saved', (tester) async {
      repository.saveDelay = slow;
      await openEditor(tester, noteId: 'Note.md');
      await type(tester, '# Note\nfirst');
      await tester.pump(autoSaveDelay);
      await type(tester, '# Note\nfirst last');

      await pressEsc(tester);
      await settle(tester, 10);
      expect(find.byType(EditorScreen), findsOneWidget);

      await settle(tester);
      expectClosed();
      expect(repository.files, {'Note.md': '# Note\nfirst last'});
    });

    testWidgets('an unchanged note closes without saving', (tester) async {
      await openEditor(tester, noteId: 'Note.md');
      await pressEsc(tester);
      await settle(tester);
      expectClosed();
      expect(repository.files, {'Note.md': '# Note\nold'});
    });

    testWidgets('a cleared note is deleted even when saving is slow', (
      tester,
    ) async {
      repository.saveDelay = slow;
      await openEditor(tester, noteId: 'Note.md');
      await type(tester, '# Note\nfirst');
      await tester.pump(autoSaveDelay);
      await type(tester, '');

      await pressEsc(tester);
      await settle(tester);
      expectClosed();
      expect(repository.files, isEmpty);
    });

    testWidgets('closes when a sheet was opened while saving', (tester) async {
      repository.saveDelay = slow;
      await openEditor(tester, noteId: 'Note.md');
      await type(tester, '# Note\nnew');
      await pressEsc(tester);
      await openTrashSheet(tester);
      expect(find.byType(EditorTrashConfirmationSheet), findsOneWidget);

      await settle(tester);
      expectClosed();
      expect(find.byType(EditorTrashConfirmationSheet), findsNothing);
      expect(repository.files, {'Note.md': '# Note\nnew'});
    });
  });

  group('a failed save', () {
    testWidgets('keeps the same editor and text, and can be retried', (
      tester,
    ) async {
      repository.failSaves = true;
      await openEditor(tester, noteId: 'Note.md');
      await type(tester, '# Note\nnew');
      final editor = tester.state(find.byType(EditorContent));
      final controller = controllerOf(tester);

      await pressEsc(tester);
      await settle(tester, 10);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(tester.state(find.byType(EditorContent)), same(editor));
      expect(controllerOf(tester), same(controller));
      expect(controller.text, '# Note\nnew');

      repository.failSaves = false;
      await pressEsc(tester);
      await settle(tester);
      expectClosed();
      expect(find.byType(SnackBar), findsNothing);
      expect(repository.files, {'Note.md': '# Note\nnew'});
    });

    testWidgets('can be abandoned with "Discard changes"', (tester) async {
      repository.failSaves = true;
      await openEditor(tester, noteId: 'Note.md');
      await type(tester, '# Note\nnew');
      await pressEsc(tester);
      await settle(tester, 10);

      await tester.tap(find.text('Discard changes'));
      await settle(tester);
      expectClosed();
      expect(repository.files, {'Note.md': '# Note\nold'});
    });

    testWidgets('during auto-save keeps the editor open', (tester) async {
      repository.failSaves = true;
      await openEditor(tester, noteId: 'Note.md');
      await type(tester, '# Note\nnew');
      await tester.pump(autoSaveDelay);
      await settle(tester, 5);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(controllerOf(tester).text, '# Note\nnew');

      // The message does not outlive the problem.
      await settle(tester);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byType(EditorScreen), findsOneWidget);
    });

    testWidgets('keeps a rename that happened while saving', (tester) async {
      repository
        ..failSaves = true
        ..saveDelay = slow;
      await openEditor(tester, noteId: 'Note.md');
      await type(tester, '# Note\nnew');
      await pressEsc(tester);
      await tester.pump(const Duration(milliseconds: 100));

      repository.files['Renamed.md'] = repository.files.remove('Note.md')!;
      repository.renames.add(
        const NoteRenamed(oldId: 'Note.md', newId: 'Renamed.md'),
      );
      await settle(tester, 20);
      expect(find.byType(EditorScreen), findsOneWidget);

      repository.failSaves = false;
      await pressEsc(tester);
      await settle(tester);
      expectClosed();
      expect(repository.files, {'Renamed.md': '# Note\nnew'});
    });
  });

  group('trash', () {
    for (final noteId in ['Note.md', null]) {
      final kind = noteId == null ? 'a new note' : 'an existing note';

      testWidgets('with unsaved edits leaves nothing behind for $kind', (
        tester,
      ) async {
        if (noteId == null) repository.files.clear();
        await openEditor(tester, noteId: noteId);
        await type(tester, '# Note\nunsaved');
        await openTrashSheet(tester);
        confirmTrash(tester);
        await settle(tester);
        expectClosed();
        expect(repository.files, isEmpty);
      });

      testWidgets('during an auto-save leaves nothing behind for $kind', (
        tester,
      ) async {
        if (noteId == null) repository.files.clear();
        repository.saveDelay = const Duration(seconds: 3);
        await openEditor(tester, noteId: noteId);
        await type(tester, '# Note\nunsaved');
        await tester.pump(autoSaveDelay);
        await openTrashSheet(tester);
        confirmTrash(tester);
        await settle(tester);
        expectClosed();
        expect(repository.files, isEmpty);
      });
    }
  });
}
