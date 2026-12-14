import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'notes_test_app.dart';

/// Coarse timing checks. Limits are generous because these run as debug
/// builds; each result is also reported through the binding's reportData.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('Performance', () {
    testWidgets('starts and lists 300 notes quickly', (tester) async {
      final now = DateTime.now();
      final seed = [
        for (var i = 0; i < 300; i++)
          SeedNote(
            'Note $i.md',
            '# Note $i\n${'content ' * 30}\n',
            modified: now.subtract(Duration(minutes: i)),
          ),
      ];

      final watch = Stopwatch()..start();
      final app = await NotesTestApp.launch(tester, seed: seed);
      await app.waitForNoteCard('Note 0');
      watch.stop();

      binding.reportData = {
        ...?binding.reportData,
        'startup_300_notes_ms': watch.elapsedMilliseconds,
      };
      expect(watch.elapsed, lessThan(const Duration(seconds: 20)));

      // A fast fling scrolls the long list, and every card down to the last
      // can be reached (waitForNoteCard scrolls the rest of the way; a fixed
      // fling distance depends on card height and window size).
      // Grab the list's position before the fling: afterwards "Note 0" is
      // scrolled away and no longer built.
      final position = tester
          .state<ScrollableState>(
            find
                .ancestor(
                  of: app.noteCard('Note 0'),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      await tester.fling(app.noteCard('Note 0'), const Offset(0, -20000), 8000);
      await app.pumpFor(const Duration(seconds: 1));
      expect(position.pixels, greaterThan(10000));
      await app.waitForNoteCard('Note 299');
    });

    testWidgets('typing stays responsive and the final text is saved', (
      tester,
    ) async {
      final app = await NotesTestApp.launch(tester);
      await app.createNote();

      final watch = Stopwatch()..start();
      var text = '# Fast typing\n';
      for (var i = 0; i < 200; i++) {
        text += 'w$i ';
        await app.setText(text);
      }
      watch.stop();

      binding.reportData = {
        ...?binding.reportData,
        'typing_200_edits_ms': watch.elapsedMilliseconds,
      };
      expect(watch.elapsed, lessThan(const Duration(seconds: 20)));

      await app.goBack();
      expect(await app.waitForFile('Fast typing.md'), '$text\n');
      expect(app.noteFiles, ['Fast typing.md']);
    });
  });
}
