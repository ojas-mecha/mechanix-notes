import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:live_markdown_editor/live_markdown_editor.dart';
import 'package:mechanix_notes/core/utils/icons.dart';
import 'package:mechanix_notes/features/notes/data/repository/note_repository.dart';
import 'package:mechanix_notes/main.dart' as app;

/// RESTART: notes live as .md files in ~/Documents/notes; the Tantivy index
/// (~/.config/mechanix_apps/notes/tantivy) is only for the list and search.
/// On start the app reconciles the index with the folder (syncNotesFromDisk).
///
/// Start 1: save "Start one" and "Start gone" through the app, then close.
/// Closed:  change the folder the way another app or a sync tool would:
///          add "Added while closed.md", delete the "Start gone" file, and
///          rename the "Start one" title inside its file.
/// Start 2: the list shows the folder as it is now (one entry each, no
///          ghosts), a new note can be saved, and search finds both the new
///          note and the file added while the app was closed.
///
/// Closing calls NoteRepository.close(), so the folder watcher from start 1
/// is stopped and cannot pick up the changes made while closed. Only the
/// start-up sync can.
///
/// LIMIT: the Tantivy index stays open in the Rust side between the two
/// starts (initTantivy returns early the second time), so this does not test
/// reopening the index from disk. That needs two separate processes.
///
/// WARNING: deletes ~/Documents/notes and ~/.config/mechanix_apps/notes.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final home = Platform.environment['HOME']!;
  final notesDir = Directory('$home/Documents/notes');

  Future<void> resetAppData() async {
    for (final p in [notesDir.path, '$home/.config/mechanix_apps/notes']) {
      final d = Directory(p);
      if (await d.exists()) await d.delete(recursive: true);
    }
  }

  setUpAll(resetAppData);
  tearDownAll(resetAppData);

  // Matches Image.asset (back button) and ImageIcon (search button). An
  // ImageIcon draws its own Image inside; skip that one so a tap has a single
  // target.
  Finder imageAsset(String asset) => find.byElementPredicate((e) {
    final w = e.widget;
    final image = w is ImageIcon
        ? w.image
        : w is Image && e.findAncestorWidgetOfExactType<ImageIcon>() == null
        ? w.image
        : null;
    return image is AssetImage && image.assetName == asset;
  });

  // A Text widget (plain, or Text.rich as in highlighted search results), so
  // text typed into a field never matches.
  Finder label(String text) => find.byWidgetPredicate(
    (w) => w is Text && (w.data ?? w.textSpan?.toPlainText()) == text,
  );

  Future<void> waitFor(
    WidgetTester tester,
    Finder finder,
    String what, {
    int seconds = 30,
  }) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (finder.evaluate().isEmpty) {
      if (DateTime.now().isAfter(end)) {
        throw TestFailure('Timed out after $seconds s waiting for: $what');
      }
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> waitForGone(
    WidgetTester tester,
    Finder finder,
    String what, {
    int seconds = 30,
  }) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (finder.evaluate().isNotEmpty) {
      if (DateTime.now().isAfter(end)) {
        throw TestFailure(
          'Timed out after $seconds s waiting until gone: $what',
        );
      }
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  // The note file whose text contains [text].
  Future<File> noteFileContaining(String text) async {
    await for (final e in notesDir.list()) {
      if (e is File &&
          e.path.endsWith('.md') &&
          (await e.readAsString()).contains(text)) {
        return e;
      }
    }
    throw TestFailure('No note file in ${notesDir.path} contains "$text"');
  }

  Future<void> startApp(WidgetTester tester, int n) async {
    // The eLinux build has no native menu plugin; answer its one call.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('native_adaptive_toolbox/menu'),
      (MethodCall call) async => null,
    );
    app.main(<String>[]);
    await waitFor(tester, find.text('NOTES'), 'start $n: home screen');
  }

  // Stops the repository (folder watcher) the way a real exit would, then
  // removes the app.
  Future<void> closeApp(WidgetTester tester) async {
    final repo = RepositoryProvider.of<NoteRepository>(
      tester.element(find.byType(app.NotesApp)),
    );
    await repo.close();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> createNote(WidgetTester tester, String title) async {
    await tester.pump(const Duration(seconds: 2)); // let animations finish
    await tester.tap(find.byIcon(Icons.add).first);
    await waitFor(tester, find.byType(LiveMarkdownEditor), 'the editor');
    await tester.tap(find.byType(LiveMarkdownEditor));
    await tester.pump(const Duration(seconds: 1));
    tester.testTextInput.enterText('$title\nSaved by the restart test.');
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(imageAsset(NotesIcon.backIcon)); // saves the note
    await waitFor(tester, label(title), 'note "$title" in the list');
    await tester.pump(const Duration(seconds: 3)); // let the save finish
  }

  Future<void> search(
    WidgetTester tester,
    String query,
    String expected,
  ) async {
    await tester.enterText(find.byType(TextField), query);
    await waitFor(
      tester,
      label(expected),
      '"$expected" in the results for "$query"',
      seconds: 10,
    );
  }

  testWidgets('start 1: save two notes, then close', (tester) async {
    await startApp(tester, 1);
    await waitFor(tester, find.text('Write a note'), 'the empty list');
    await createNote(tester, 'Start one');
    await createNote(tester, 'Start gone');
    await closeApp(tester);
  });

  testWidgets('while closed: change the notes folder', (tester) async {
    // Wait so the edited file's time is clearly newer than the indexed one
    // (the sync ignores differences under 1 s).
    await Future<void>.delayed(const Duration(seconds: 2));

    await File(
      '${notesDir.path}/Added while closed.md',
    ).writeAsString('Added while closed\nWritten by another program.');

    await (await noteFileContaining('Start gone')).delete();

    final one = await noteFileContaining('Start one');
    await one.writeAsString(
      (await one.readAsString()).replaceFirst('Start one', 'Start one edited'),
    );
  });

  testWidgets('start 2: the list matches the folder; save and search work', (
    tester,
  ) async {
    await startApp(tester, 2);

    // The start-up sync picks up all three changes.
    await waitFor(tester, label('Added while closed'), 'the added file');
    await waitFor(tester, label('Start one edited'), 'the edited title');
    await waitForGone(tester, label('Start gone'), 'the deleted note');
    expect(label('Added while closed'), findsOneWidget);
    expect(label('Start one edited'), findsOneWidget);
    expect(label('Start one'), findsNothing);

    // Saving still works after a restart, without duplicate entries.
    await createNote(tester, 'Start two');
    expect(label('Start two'), findsOneWidget);
    expect(label('Start one edited'), findsOneWidget);

    // Search uses the index: the new note and the file added while closed.
    await tester.tap(imageAsset(NotesIcon.searchIcon));
    await waitFor(tester, find.byType(TextField), 'the search screen');
    await tester.pump(const Duration(seconds: 1));
    await search(tester, 'two', 'Start two');
    await search(tester, 'closed', 'Added while closed');

    await tester.pump(const Duration(seconds: 5)); // time for late errors
    await closeApp(tester);
  });
}
