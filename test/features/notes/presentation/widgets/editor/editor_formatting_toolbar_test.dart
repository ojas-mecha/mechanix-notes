import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_markdown_editor/live_markdown_editor.dart';
import 'package:mechanix_notes/features/notes/presentation/widgets/editor/editor_bottom_bar.dart';
import 'package:mechanix_notes/features/notes/presentation/widgets/editor/editor_formatting_toolbar.dart';
import 'package:mechanix_notes/features/notes/presentation/widgets/editor/markdown_controller_provider.dart';
import 'package:mechanix_notes/l10n/notes_localizations.dart';

void main() {
  late MarkdownEditorController controller;
  late FocusNode focusNode;

  setUp(() {
    controller = MarkdownEditorController(text: 'hello');
    focusNode = FocusNode();
  });

  tearDown(() {
    controller.dispose();
    focusNode.dispose();
  });

  final openButton = find.byKey(EditorFormattingToolbar.openButtonKey);
  final closeButton = find.byKey(EditorBottomBar.closeButtonKey);
  final bar = find.byType(EditorBottomBar);
  const boldButton = Key('notes_text_bold_button');

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MarkdownControllerProvider(
          controller: controller,
          focusNode: focusNode,
          child: Scaffold(
            body: Column(
              children: [
                // Stands in for the editor, which owns this focus node.
                Focus(focusNode: focusNode, child: const SizedBox(height: 50)),
                const Expanded(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: EditorFormattingToolbar(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('EditorFormattingToolbar', () {
    testWidgets('starts with only the floating button', (tester) async {
      await pump(tester);

      expect(openButton, findsOneWidget);
      expect(bar, findsNothing);
      expect(closeButton, findsNothing);
    });

    testWidgets('the floating button opens the bar, with a close button', (
      tester,
    ) async {
      await pump(tester);

      await tester.tap(openButton);
      await tester.pumpAndSettle();

      expect(bar, findsOneWidget);
      expect(closeButton, findsOneWidget);
      expect(find.byKey(boldButton), findsOneWidget);
      expect(openButton, findsNothing);
    });

    testWidgets('the close button hides the bar and brings the button back', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(openButton);
      await tester.pumpAndSettle();

      await tester.tap(closeButton);
      await tester.pumpAndSettle();

      expect(bar, findsNothing);
      expect(openButton, findsOneWidget);
    });

    testWidgets('opening and closing keeps editor focus and selection', (
      tester,
    ) async {
      await pump(tester);
      focusNode.requestFocus();
      controller.selection = const TextSelection(
        baseOffset: 1,
        extentOffset: 4,
      );
      await tester.pump();
      expect(focusNode.hasFocus, isTrue);

      await tester.tap(openButton);
      await tester.pumpAndSettle();
      expect(focusNode.hasFocus, isTrue);

      await tester.tap(closeButton);
      await tester.pumpAndSettle();
      expect(focusNode.hasFocus, isTrue);
      expect(
        controller.selection,
        const TextSelection(baseOffset: 1, extentOffset: 4),
      );
      expect(controller.text, 'hello');
    });

    testWidgets('formatting still works from the opened bar', (tester) async {
      await pump(tester);
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 5,
      );
      await tester.tap(openButton);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(boldButton));
      await tester.pumpAndSettle();

      expect(controller.text, '**hello**');
    });
  });
}
