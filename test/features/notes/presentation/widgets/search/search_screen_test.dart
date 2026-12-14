import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_notes/features/notes/bloc/search/search_bloc.dart';
import 'package:mechanix_notes/features/notes/bloc/search/search_event.dart';
import 'package:mechanix_notes/features/notes/bloc/search/search_state.dart';
import 'package:mechanix_notes/features/notes/data/models/note_metadata.dart';
import 'package:mechanix_notes/features/notes/data/repository/note_repository.dart';
import 'package:mechanix_notes/features/notes/presentation/screens/search.dart';
import 'package:mechanix_notes/features/notes/presentation/widgets/search/search_message_view.dart';
import 'package:mechanix_notes/features/notes/presentation/widgets/search/search_view.dart';
import 'package:mechanix_notes/l10n/notes_localizations.dart';
import 'package:mocktail/mocktail.dart';
import 'package:widgets/widgets.dart';

class MockNoteRepository extends Mock implements NoteRepository {}

class MockSearchBloc extends MockBloc<SearchEvent, SearchState>
    implements SearchBloc {}

void main() {
  late MockNoteRepository mockRepository;
  late MockSearchBloc mockSearchBloc;

  setUp(() {
    mockRepository = MockNoteRepository();
    when(
      () => mockRepository.noteRemovals,
    ).thenAnswer((_) => const Stream.empty());
    mockSearchBloc = MockSearchBloc();
  });

  Widget buildAppWithRepository({Widget? child}) {
    return RepositoryProvider<NoteRepository>.value(
      value: mockRepository,
      child: MaterialApp(
        theme: MechanixTheme.dark,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: child ?? const SearchScreen(),
      ),
    );
  }

  Widget buildAppWithBloc({required Widget child}) {
    return BlocProvider<SearchBloc>.value(
      value: mockSearchBloc,
      child: MaterialApp(
        theme: MechanixTheme.dark,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: child),
      ),
    );
  }

  NoteMetaData createNote({
    required String id,
    required String title,
    String preview = '',
    DateTime? updatedAt,
    String? snippet,
  }) {
    return NoteMetaData(
      id: id,
      title: title,
      previewText: preview,
      updatedAt: updatedAt ?? DateTime(2026, 10, 1),
      snippet: snippet,
    );
  }

  group('SearchScreen & SearchView Widget Tests', () {
    testWidgets(
      'renders search text field initially focused and in clean state',
      (tester) async {
        when(
          () => mockRepository.searchNoteIds(any()),
        ).thenAnswer((_) async => []);

        await tester.pumpWidget(buildAppWithRepository());
        await tester.pumpAndSettle();

        expect(find.byType(TextField), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(SearchMessageView), findsNothing);
      },
    );

    testWidgets(
      'typing search query dispatches search and shows loading and results',
      (tester) async {
        final note = createNote(
          id: '1',
          title: 'Buy Groceries',
          preview: 'Milk, Eggs',
        );
        when(
          () => mockRepository.searchNoteIds('Groceries'),
        ).thenAnswer((_) async => [note.id]);
        when(
          () => mockRepository.getNotesMetaData([note.id]),
        ).thenAnswer((_) async => [note]);

        await tester.pumpWidget(buildAppWithRepository());
        await tester.pumpAndSettle();

        final textField = find.byType(TextField);
        await tester.enterText(textField, 'Groceries');

        // Wait for debounce (250ms)
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        verify(() => mockRepository.searchNoteIds('Groceries')).called(1);
        expect(find.text('Buy Groceries'), findsOneWidget);
      },
    );

    testWidgets(
      'shows loading spinner when status is loading with empty results',
      (tester) async {
        when(() => mockSearchBloc.state).thenReturn(
          const SearchState(status: SearchStatus.loading, results: []),
        );

        await tester.pumpWidget(buildAppWithBloc(child: const SearchView()));
        // Don't pumpAndSettle as circular progress indicator animates continuously
        await tester.pump();

        // Enter a query so that SearchList does not show SizedBox.shrink
        final textField = find.byType(TextField);
        await tester.enterText(textField, 'test');
        await tester.pump();

        expect(find.byType(CircularProgressIndicator), findsOneWidget);
      },
    );

    testWidgets('shows error message when status is failure', (tester) async {
      when(() => mockSearchBloc.state).thenReturn(
        const SearchState(status: SearchStatus.failure, results: []),
      );

      await tester.pumpWidget(buildAppWithBloc(child: const SearchView()));
      await tester.pump();

      final textField = find.byType(TextField);
      await tester.enterText(textField, 'error_query');
      await tester.pump();

      expect(find.byType(SearchMessageView), findsOneWidget);
      expect(find.text('Failed to perform search'), findsOneWidget);
    });

    testWidgets('shows empty results view when query has no matches', (
      tester,
    ) async {
      when(() => mockSearchBloc.state).thenReturn(
        const SearchState(status: SearchStatus.success, results: []),
      );

      await tester.pumpWidget(buildAppWithBloc(child: const SearchView()));
      await tester.pump();

      final textField = find.byType(TextField);
      await tester.enterText(textField, 'unmatched');
      await tester.pump();

      expect(find.byType(SearchMessageView), findsOneWidget);
      expect(find.text('No note found'), findsOneWidget);
    });

    testWidgets('renders results with TextSpan highlighting on matching text', (
      tester,
    ) async {
      final note = createNote(
        id: '1',
        title: 'Flutter Testing',
        preview: 'Widget and unit',
      );
      when(
        () => mockSearchBloc.state,
      ).thenReturn(SearchState(status: SearchStatus.success, results: [note]));

      await tester.pumpWidget(buildAppWithBloc(child: const SearchView()));
      await tester.pump();

      // Set the query in the search bar so SearchView passes it to SearchList
      final textField = find.byType(TextField);
      await tester.enterText(textField, 'Testing');
      await tester.pump();

      expect(find.text('Widget and unit'), findsOneWidget);

      // Verify Text.rich with TextSpan styling
      bool foundHighlightedSpan = false;
      final richTextWidgets = tester.widgetList<RichText>(
        find.byType(RichText),
      );

      for (final richText in richTextWidgets) {
        richText.text.visitChildren((InlineSpan span) {
          if (span is TextSpan && span.text == 'Testing') {
            foundHighlightedSpan = true;
            expect(span.style?.color, isNotNull);
            return false; // stop visiting
          }
          return true;
        });
        if (foundHighlightedSpan) break;
      }

      expect(
        foundHighlightedSpan,
        isTrue,
        reason: 'Highlighted TextSpan for "Testing" not found',
      );
    });

    testWidgets(
      'highlights search query matching in note previewText (review text)',
      (tester) async {
        final note = createNote(
          id: '1',
          title: 'Meeting Notes',
          preview: 'Discussion about Architecture and design',
        );
        when(() => mockSearchBloc.state).thenReturn(
          SearchState(status: SearchStatus.success, results: [note]),
        );

        await tester.pumpWidget(buildAppWithBloc(child: const SearchView()));
        await tester.pump();

        final textField = find.byType(TextField);
        await tester.enterText(textField, 'Architecture');
        await tester.pump();

        bool foundPreviewHighlightedSpan = false;
        final richTextWidgets = tester.widgetList<RichText>(
          find.byType(RichText),
        );

        for (final richText in richTextWidgets) {
          richText.text.visitChildren((InlineSpan span) {
            if (span is TextSpan && span.text == 'Architecture') {
              foundPreviewHighlightedSpan = true;
              expect(span.style?.color, isNotNull);
              return false;
            }
            return true;
          });
          if (foundPreviewHighlightedSpan) break;
        }

        expect(
          foundPreviewHighlightedSpan,
          isTrue,
          reason:
              'Highlighted TextSpan for "Architecture" in preview not found',
        );
      },
    );

    testWidgets(
      'renders dynamic snippet when snippet is present on NoteMetaData',
      (tester) async {
        final note = createNote(
          id: '1',
          title: 'Deep Research',
          preview: 'Top paragraph introduction text',
          snippet:
              '... deep dive into compiler optimizations and benchmarks ...',
        );
        when(() => mockSearchBloc.state).thenReturn(
          SearchState(status: SearchStatus.success, results: [note]),
        );

        await tester.pumpWidget(buildAppWithBloc(child: const SearchView()));
        await tester.pump();

        final textField = find.byType(TextField);
        await tester.enterText(textField, 'compiler');
        await tester.pump();

        // Title should be visible
        expect(find.text('Deep Research'), findsOneWidget);

        // Highlight for 'compiler' inside the snippet should be active
        bool foundSnippetHighlight = false;
        final richTextWidgets = tester.widgetList<RichText>(
          find.byType(RichText),
        );
        for (final richText in richTextWidgets) {
          richText.text.visitChildren((InlineSpan span) {
            if (span is TextSpan && span.text == 'compiler') {
              foundSnippetHighlight = true;
              expect(span.style?.color, isNotNull);
              return false;
            }
            return true;
          });
          if (foundSnippetHighlight) break;
        }
        expect(foundSnippetHighlight, isTrue);
      },
    );

    testWidgets(
      'highlights fuzzy matched word in snippet even if query is a typo',
      (tester) async {
        final note = createNote(
          id: '1',
          title: 'blocks',
          preview: 'hello team world',
          snippet:
              '... please review the project documentation for details ...',
        );
        when(() => mockSearchBloc.state).thenReturn(
          SearchState(status: SearchStatus.success, results: [note]),
        );

        await tester.pumpWidget(buildAppWithBloc(child: const SearchView()));
        await tester.pump();

        // User typed typo "documantation" (1 edit away from documentation)
        final textField = find.byType(TextField);
        await tester.enterText(textField, 'documantation');
        await tester.pump();

        bool foundFuzzyHighlight = false;
        final richTextWidgets = tester.widgetList<RichText>(
          find.byType(RichText),
        );
        for (final richText in richTextWidgets) {
          richText.text.visitChildren((InlineSpan span) {
            if (span is TextSpan && span.text == 'documentation') {
              foundFuzzyHighlight = true;
              expect(span.style?.color, isNotNull);
              return false;
            }
            return true;
          });
          if (foundFuzzyHighlight) break;
        }
        expect(
          foundFuzzyHighlight,
          isTrue,
          reason: 'Fuzzy match should be highlighted in snippet',
        );
      },
    );

    testWidgets(
      'strips leading markdown header # and title text from snippet preview',
      (tester) async {
        final note = createNote(
          id: '1',
          title: 'blocks',
          preview: '# blocks hello team world',
          snippet: '# blocks hello team world',
        );
        when(() => mockSearchBloc.state).thenReturn(
          SearchState(status: SearchStatus.success, results: [note]),
        );

        await tester.pumpWidget(buildAppWithBloc(child: const SearchView()));
        await tester.pump();

        final textField = find.byType(TextField);
        await tester.enterText(textField, 'hello');
        await tester.pump();

        // Title should be visible once, and subtitle should strip '# blocks'
        expect(find.text('blocks'), findsOneWidget);
        expect(find.textContaining('# blocks'), findsNothing);
        expect(find.textContaining('hello team world'), findsOneWidget);
      },
    );

    testWidgets('tapping search result invokes onResultSelected callback', (
      tester,
    ) async {
      final note = createNote(
        id: '1',
        title: 'Selectable Note',
        preview: 'Tap me',
      );
      when(
        () => mockSearchBloc.state,
      ).thenReturn(SearchState(status: SearchStatus.success, results: [note]));

      NoteMetaData? selectedNote;

      await tester.pumpWidget(
        buildAppWithBloc(
          child: SearchView(onResultSelected: (n) => selectedNote = n),
        ),
      );
      await tester.pump();

      final textField = find.byType(TextField);
      await tester.enterText(textField, 'Selectable');
      await tester.pump();

      await tester.tap(find.text('Tap me'));
      await tester.pumpAndSettle();

      expect(selectedNote, equals(note));
    });
  });
}
