import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_markdown_editor/live_markdown_editor.dart';
import 'package:mechanix_notes/features/notes/bloc/editor/editor_bloc.dart';
import 'package:mechanix_notes/features/notes/bloc/notes/notes_bloc.dart';
import 'package:mechanix_notes/features/notes/bloc/notes/notes_event.dart';
import 'package:mechanix_notes/features/notes/presentation/widgets/editor/editor_bottom_bar.dart';
import 'package:mechanix_notes/features/notes/presentation/widgets/editor/editor_formatting_toolbar.dart';
import 'package:mechanix_notes/features/notes/presentation/widgets/editor/editor_view.dart';
import 'package:mechanix_notes/l10n/notes_localizations.dart';
import 'package:mocktail/mocktail.dart';
import 'package:widgets/widgets.dart';

class MockEditorBloc extends Mock implements EditorBloc {}

class MockNotesBloc extends Mock implements NotesBloc {}

void main() {
  setUpAll(() {
    registerFallbackValue(DeleteNotes(noteIds: const []));
    registerFallbackValue(EditorSaveRequested(content: '', plainText: ''));
  });

  group('EditorView Back Navigation & PopScope Tests', () {
    late MockEditorBloc mockEditorBloc;
    late MockNotesBloc mockNotesBloc;
    late StreamController<EditorState> editorStateController;

    setUp(() {
      mockEditorBloc = MockEditorBloc();
      mockNotesBloc = MockNotesBloc();
      editorStateController = StreamController<EditorState>.broadcast();

      when(
        () => mockEditorBloc.stream,
      ).thenAnswer((_) => editorStateController.stream);
      when(() => mockNotesBloc.stream).thenAnswer((_) => const Stream.empty());
    });

    tearDown(() {
      editorStateController.close();
    });

    Widget buildTestWidget({required NavigatorObserver observer}) {
      when(() => mockEditorBloc.state).thenReturn(
        const EditorLoaded(
          noteId: 'test-note-1',
          title: 'Hello',
          markdownContent: 'Hello world\n',
          isNewNote: false,
          isContentLoading: false,
        ),
      );

      return MaterialApp(
        theme: MechanixTheme.dark,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        navigatorObservers: [observer],
        home: const Scaffold(body: Text('HomeScreen')),
        routes: {
          '/editor': (context) => MultiBlocProvider(
            providers: [
              BlocProvider<EditorBloc>.value(value: mockEditorBloc),
              BlocProvider<NotesBloc>.value(value: mockNotesBloc),
            ],
            child: const EditorView(),
          ),
        },
      );
    }

    testWidgets('EditorSaveSuccess pops route without notifying NotesBloc', (
      tester,
    ) async {
      final mockObserver = MockNavigatorObserver();
      await tester.pumpWidget(buildTestWidget(observer: mockObserver));

      // Navigate to editor
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(navigator.pushNamed('/editor'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(EditorView), findsOneWidget);

      // Emit EditorSaveSuccess
      editorStateController.add(const EditorSaveSuccess('test-note-1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));

      // The notes list updates itself from the repository
      verifyNever(() => mockNotesBloc.add(any()));

      // Verify editor is popped and HomeScreen is visible
      expect(find.byType(EditorView), findsNothing);
      expect(find.text('HomeScreen'), findsOneWidget);
    });

    testWidgets(
      'EditorDiscarded with noteId pops route without notifying NotesBloc',
      (tester) async {
        final mockObserver = MockNavigatorObserver();
        await tester.pumpWidget(buildTestWidget(observer: mockObserver));

        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        unawaited(navigator.pushNamed('/editor'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));

        // Emit EditorDiscarded with noteId
        editorStateController.add(const EditorDiscarded(noteId: 'test-note-1'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));

        verifyNever(() => mockNotesBloc.add(any()));

        expect(find.byType(EditorView), findsNothing);
      },
    );

    testWidgets(
      'EditorDiscarded without noteId pops route without notifying NotesBloc',
      (tester) async {
        final mockObserver = MockNavigatorObserver();
        await tester.pumpWidget(buildTestWidget(observer: mockObserver));

        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        unawaited(navigator.pushNamed('/editor'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));

        // Emit EditorDiscarded with null noteId
        editorStateController.add(const EditorDiscarded(noteId: null));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));

        verifyNever(() => mockNotesBloc.add(any()));
        expect(find.byType(EditorView), findsNothing);
      },
    );

    testWidgets(
      'invoking pop on route triggers PopScope _saveAndExit and dispatches EditorSaveRequested',
      (tester) async {
        final mockObserver = MockNavigatorObserver();
        await tester.pumpWidget(buildTestWidget(observer: mockObserver));

        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        unawaited(navigator.pushNamed('/editor'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));

        // Attempt to pop the route (simulating Android back gesture/button)
        await navigator.maybePop();
        await tester.pump();

        // Verify that EditorSaveRequested was dispatched
        verify(
          () => mockEditorBloc.add(
            any(
              that: isA<EditorSaveRequested>().having(
                (e) => e.content,
                'content',
                'Hello world\n',
              ),
            ),
          ),
        ).called(1);
      },
    );

    Future<void> openEditor(WidgetTester tester) async {
      await tester.pumpWidget(
        buildTestWidget(observer: MockNavigatorObserver()),
      );
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(navigator.pushNamed('/editor'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
    }

    void verifySaveRequested() => verify(
      () => mockEditorBloc.add(any(that: isA<EditorSaveRequested>())),
    ).called(1);

    testWidgets(
      'Esc goes back (saves and exits) while the editor is unfocused',
      (tester) async {
        await openEditor(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        verifySaveRequested();
      },
    );

    testWidgets('Esc goes back (saves and exits) while typing', (tester) async {
      await openEditor(tester);
      await tester.tap(find.byType(LiveMarkdownEditor));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      verifySaveRequested();
    });

    testWidgets(
      'formatting FAB matches create-note offset and expanded bar keeps margins',
      (tester) async {
        await openEditor(tester);
        final editorRect = tester.getRect(find.byType(EditorView));
        final fabFinder = find.byKey(EditorFormattingToolbar.openButtonKey);
        final fabRect = tester.getRect(fabFinder);

        expect(editorRect.right - fabRect.right, 24);
        expect(editorRect.bottom - fabRect.bottom, 44);

        await tester.tap(fabFinder);
        await tester.pumpAndSettle();

        final barRect = tester.getRect(find.byType(EditorBottomBar));
        expect(barRect.center.dx, editorRect.center.dx);
        expect(barRect.left - editorRect.left, greaterThanOrEqualTo(26));
        expect(editorRect.right - barRect.right, greaterThanOrEqualTo(26));
        expect(editorRect.bottom - barRect.bottom, 20);
      },
    );
  });
}

class MockNavigatorObserver extends Mock implements NavigatorObserver {}
