import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_notes/core/utils/constants.dart';
import 'package:mechanix_notes/features/notes/bloc/search/search_bloc.dart';
import 'package:mechanix_notes/features/notes/bloc/search/search_event.dart';
import 'package:mechanix_notes/features/notes/bloc/search/search_state.dart';
import 'package:mechanix_notes/features/notes/data/models/note_metadata.dart';
import 'package:mechanix_notes/features/notes/data/models/search_page.dart';
import 'package:mechanix_notes/features/notes/data/repository/note_repository.dart';
import 'package:mocktail/mocktail.dart';

class MockNoteRepository extends Mock implements NoteRepository {}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

NoteMetaData makeNote({required String id, String title = 'Note'}) =>
    NoteMetaData(
      id: id,
      title: title,
      updatedAt: DateTime(2024, 6, 1),
      previewText: 'Preview $id',
    );

List<NoteMetaData> buildNoteList(int count) =>
    List.generate(count, (i) => makeNote(id: 'note_$i', title: 'Note $i'));

List<String> idsOf(List<NoteMetaData> notes) => notes.map((n) => n.id).toList();

Matcher stateMatching({
  SearchStatus? status,
  String? query,
  int? resultsLength,
  bool? hasMore,
  int? nextOffset,
  bool? isLoadingMore,
}) {
  return predicate<SearchState>((s) {
    if (status != null && s.status != status) return false;
    if (query != null && s.query != query) return false;
    if (resultsLength != null && s.results.length != resultsLength) {
      return false;
    }
    if (hasMore != null && s.hasMore != hasMore) return false;
    if (nextOffset != null && s.nextOffset != nextOffset) return false;
    if (isLoadingMore != null && s.isLoadingMore != isLoadingMore) return false;
    return true;
  }, 'SearchState matches expected fields');
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  late MockNoteRepository mockRepo;

  setUp(() {
    mockRepo = MockNoteRepository();
    when(() => mockRepo.noteRemovals).thenAnswer((_) => const Stream.empty());
  });

  /// Serves [matches] for [query] one page at a time, like the real index.
  void stubSearch(String query, List<NoteMetaData> matches) {
    when(
      () => mockRepo.searchNotes(query, offset: any(named: 'offset')),
    ).thenAnswer((inv) async {
      final offset = inv.namedArguments[#offset] as int? ?? 0;
      return SearchPage(
        notes: matches.skip(offset).take(Constants.pageSize).toList(),
        hasMore: matches.length > offset + Constants.pageSize,
      );
    });
  }

  SearchBloc buildBloc() => SearchBloc(noteRepository: mockRepo);

  // ── Constructor ──────────────────────────────────────────────────────────

  group('SearchBloc – constructor', () {
    test('initial state is default SearchState', () {
      final bloc = buildBloc();
      expect(bloc.state, const SearchState());
      bloc.close();
    });

    test('initial state has SearchStatus.initial', () {
      final bloc = buildBloc();
      expect(bloc.state.status, SearchStatus.initial);
      bloc.close();
    });
  });

  // ── Search events ────────────────────────────────────────────────────────

  group('SearchEvent', () {
    test('SearchQueryChanged stores query', () {
      final event = SearchQueryChanged(query: 'flutter');
      expect(event.query, 'flutter');
    });

    test('LoadMoreSearchResults is instantiable', () {
      expect(LoadMoreSearchResults(), isA<LoadMoreSearchResults>());
    });

    test('ClearSearch is instantiable', () {
      expect(ClearSearch(), isA<ClearSearch>());
    });
  });

  // ── SearchQueryChanged – empty query ─────────────────────────────────────

  group('SearchQueryChanged – empty query', () {
    blocTest<SearchBloc, SearchState>(
      'resets to initial state when query is empty',
      build: buildBloc,
      act: (bloc) => bloc.add(SearchQueryChanged(query: '')),
      expect: () => [const SearchState()],
      verify: (_) {
        verifyNever(() => mockRepo.searchNotes(any()));
      },
    );

    blocTest<SearchBloc, SearchState>(
      'resets to initial state when query is only whitespace',
      build: buildBloc,
      act: (bloc) => bloc.add(SearchQueryChanged(query: '   ')),
      expect: () => [const SearchState()],
      verify: (_) {
        verifyNever(() => mockRepo.searchNotes(any()));
      },
    );

    blocTest<SearchBloc, SearchState>(
      'resets to initial state when query is tabs and newlines only',
      build: buildBloc,
      act: (bloc) => bloc.add(SearchQueryChanged(query: '\t\n  \n')),
      expect: () => [const SearchState()],
      verify: (_) {
        verifyNever(() => mockRepo.searchNotes(any()));
      },
    );

    blocTest<SearchBloc, SearchState>(
      'clears previous success state when query becomes empty',
      build: buildBloc,
      seed: () => SearchState(
        status: SearchStatus.success,
        query: 'old',
        results: buildNoteList(5),
        hasMore: true,
        nextOffset: 2,
        isLoadingMore: false,
      ),
      act: (bloc) => bloc.add(SearchQueryChanged(query: '')),
      expect: () => [const SearchState()],
    );

    blocTest<SearchBloc, SearchState>(
      'clears failure state when query becomes empty',
      build: buildBloc,
      seed: () =>
          const SearchState(status: SearchStatus.failure, query: 'failed'),
      act: (bloc) => bloc.add(SearchQueryChanged(query: '')),
      expect: () => [const SearchState()],
    );
  });

  // ── SearchQueryChanged – success ─────────────────────────────────────────

  group('SearchQueryChanged – success', () {
    blocTest<SearchBloc, SearchState>(
      'emits [loading, success] with matching results',
      build: () {
        final notes = buildNoteList(3);
        stubSearch('test', notes);
        return buildBloc();
      },
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'test')),
      expect: () => [
        stateMatching(
          status: SearchStatus.loading,
          query: 'test',
          resultsLength: 0,
        ),
        stateMatching(
          status: SearchStatus.success,
          query: 'test',
          resultsLength: 3,
          hasMore: false,
          nextOffset: 3,
          isLoadingMore: false,
        ),
      ],
      verify: (_) {
        verify(() => mockRepo.searchNotes('test')).called(1);
      },
    );

    blocTest<SearchBloc, SearchState>(
      'emits success with empty results when repository returns nothing',
      build: () {
        stubSearch('none', []);
        return buildBloc();
      },
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'none')),
      expect: () => [
        stateMatching(status: SearchStatus.loading, query: 'none'),
        stateMatching(
          status: SearchStatus.success,
          query: 'none',
          resultsLength: 0,
          hasMore: false,
          nextOffset: 0,
        ),
      ],
    );

    blocTest<SearchBloc, SearchState>(
      'trims query before calling repository',
      build: () {
        stubSearch('hello', []);
        return buildBloc();
      },
      act: (bloc) => bloc.add(SearchQueryChanged(query: '  hello  ')),
      expect: () => [
        stateMatching(status: SearchStatus.loading, query: 'hello'),
        stateMatching(status: SearchStatus.success, query: 'hello'),
      ],
      verify: (_) {
        verify(() => mockRepo.searchNotes('hello')).called(1);
      },
    );

    blocTest<SearchBloc, SearchState>(
      'sets hasMore=false when results equal pageSize exactly',
      build: () {
        final notes = buildNoteList(Constants.pageSize);
        stubSearch('exact', notes);
        return buildBloc();
      },
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'exact')),
      expect: () => [
        isA<SearchState>(),
        stateMatching(
          status: SearchStatus.success,
          resultsLength: Constants.pageSize,
          hasMore: false,
        ),
      ],
    );

    blocTest<SearchBloc, SearchState>(
      'sets hasMore=true when results are exactly pageSize + 1',
      build: () {
        final notes = buildNoteList(Constants.pageSize + 1);
        stubSearch('plusone', notes);
        return buildBloc();
      },
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'plusone')),
      expect: () => [
        isA<SearchState>(),
        stateMatching(
          status: SearchStatus.success,
          resultsLength: Constants.pageSize,
          hasMore: true,
        ),
      ],
    );

    blocTest<SearchBloc, SearchState>(
      'sets hasMore=true when total results exceed pageSize',
      build: () {
        final notes = buildNoteList(Constants.pageSize + 5);
        stubSearch('query', notes);
        return buildBloc();
      },
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'query')),
      expect: () => [
        isA<SearchState>(),
        stateMatching(
          status: SearchStatus.success,
          resultsLength: Constants.pageSize,
          hasMore: true,
        ),
      ],
    );

    blocTest<SearchBloc, SearchState>(
      'first page contains the first pageSize notes from repository',
      build: () {
        final notes = buildNoteList(Constants.pageSize + 2);
        stubSearch('ids', notes);
        return buildBloc();
      },
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'ids')),
      verify: (bloc) {
        final ids = bloc.state.results.map((n) => n.id).toList();
        expect(ids.first, 'note_0');
        expect(ids.last, 'note_${Constants.pageSize - 1}');
        expect(ids.length, Constants.pageSize);
      },
    );

    blocTest<SearchBloc, SearchState>(
      'replaces previous search results on a new successful query',
      build: () {
        stubSearch('new', [makeNote(id: 'fresh')]);
        return buildBloc();
      },
      seed: () => SearchState(
        status: SearchStatus.success,
        query: 'old',
        results: buildNoteList(3),
        hasMore: false,
        nextOffset: 1,
      ),
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'new')),
      verify: (bloc) {
        expect(bloc.state.results.single.id, 'fresh');
        expect(bloc.state.query, 'new');
      },
    );

    blocTest<SearchBloc, SearchState>(
      'resets nextOffset to 0 on a fresh search',
      build: () {
        stubSearch('new', []);
        return buildBloc();
      },
      seed: () => const SearchState(
        status: SearchStatus.success,
        query: 'old',
        nextOffset: 3,
        hasMore: true,
      ),
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'new')),
      expect: () => [isA<SearchState>(), stateMatching(nextOffset: 0)],
    );

    blocTest<SearchBloc, SearchState>(
      'emits loading before repository returns',
      build: () {
        when(() => mockRepo.searchNotes('slow')).thenAnswer((_) async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          return SearchPage(notes: buildNoteList(1));
        });
        return buildBloc();
      },
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'slow')),
      wait: const Duration(milliseconds: 100),
      expect: () => [
        stateMatching(status: SearchStatus.loading, query: 'slow'),
        stateMatching(status: SearchStatus.success, resultsLength: 1),
      ],
    );

    blocTest<SearchBloc, SearchState>(
      'recovers to success after a previous failure',
      build: () {
        stubSearch('okay', buildNoteList(2));
        return buildBloc();
      },
      seed: () =>
          const SearchState(status: SearchStatus.failure, query: 'fail'),
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'okay')),
      expect: () => [
        stateMatching(status: SearchStatus.loading, query: 'okay'),
        stateMatching(
          status: SearchStatus.success,
          query: 'okay',
          resultsLength: 2,
        ),
      ],
    );

    blocTest<SearchBloc, SearchState>(
      'resets isLoadingMore on a fresh search',
      build: () {
        stubSearch('query', []);
        return buildBloc();
      },
      seed: () =>
          const SearchState(status: SearchStatus.success, isLoadingMore: true),
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'query')),
      expect: () => [
        stateMatching(status: SearchStatus.loading, isLoadingMore: false),
        stateMatching(status: SearchStatus.success, isLoadingMore: false),
      ],
    );

    blocTest<SearchBloc, SearchState>(
      'resets isLoadingMore when search fails',
      build: () {
        when(
          () => mockRepo.searchNotes('fail'),
        ).thenThrow(Exception('db error'));
        return buildBloc();
      },
      seed: () =>
          const SearchState(status: SearchStatus.success, isLoadingMore: true),
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'fail')),
      expect: () => [
        stateMatching(status: SearchStatus.loading, isLoadingMore: false),
        stateMatching(status: SearchStatus.failure, isLoadingMore: false),
      ],
    );
  });

  // ── SearchQueryChanged – failure ─────────────────────────────────────────

  group('SearchQueryChanged – failure', () {
    blocTest<SearchBloc, SearchState>(
      'emits [loading, failure] when repository throws',
      build: () {
        when(
          () => mockRepo.searchNotes('fail'),
        ).thenThrow(Exception('db error'));
        return buildBloc();
      },
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'fail')),
      expect: () => [
        stateMatching(status: SearchStatus.loading, query: 'fail'),
        stateMatching(status: SearchStatus.failure, query: 'fail'),
      ],
    );

    blocTest<SearchBloc, SearchState>(
      'keeps query from the failed search attempt',
      build: () {
        when(
          () => mockRepo.searchNotes('fail'),
        ).thenThrow(Exception('db error'));
        return buildBloc();
      },
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'fail')),
      verify: (bloc) {
        expect(bloc.state.query, 'fail');
      },
    );

    blocTest<SearchBloc, SearchState>(
      'preserves stale results from prior success when new search fails',
      build: () {
        when(
          () => mockRepo.searchNotes('fail'),
        ).thenThrow(Exception('db error'));
        return buildBloc();
      },
      seed: () => SearchState(
        status: SearchStatus.success,
        query: 'old',
        results: buildNoteList(4),
      ),
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'fail')),
      verify: (bloc) {
        expect(bloc.state.status, SearchStatus.failure);
        expect(bloc.state.results.length, 4);
        expect(bloc.state.query, 'fail');
      },
    );

    blocTest<SearchBloc, SearchState>(
      'does not call repository again after failure without a new event',
      build: () {
        when(
          () => mockRepo.searchNotes('fail'),
        ).thenThrow(Exception('db error'));
        return buildBloc();
      },
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'fail')),
      verify: (_) {
        verify(() => mockRepo.searchNotes('fail')).called(1);
      },
    );
  });

  // ── LoadMoreSearchResults – success ──────────────────────────────────────

  group('LoadMoreSearchResults – success', () {
    blocTest<SearchBloc, SearchState>(
      'emits isLoadingMore true then false while appending',
      build: buildBloc,
      seed: () {
        final all = buildNoteList(Constants.pageSize + 5);
        stubSearch('query', all);
        return SearchState(
          status: SearchStatus.success,
          query: 'query',
          results: all.take(Constants.pageSize).toList(),
          nextOffset: Constants.pageSize,
          hasMore: true,
        );
      },
      act: (bloc) => bloc.add(LoadMoreSearchResults()),
      expect: () => [
        stateMatching(isLoadingMore: true),
        stateMatching(
          isLoadingMore: false,
          resultsLength: Constants.pageSize + 5,
          nextOffset: Constants.pageSize + 5,
          hasMore: false,
        ),
      ],
    );

    blocTest<SearchBloc, SearchState>(
      'appends the correct next batch of note ids',
      build: buildBloc,
      seed: () {
        final all = buildNoteList(Constants.pageSize + 3);
        stubSearch('query', all);
        return SearchState(
          status: SearchStatus.success,
          query: 'query',
          results: all.take(Constants.pageSize).toList(),
          nextOffset: Constants.pageSize,
          hasMore: true,
        );
      },
      act: (bloc) => bloc.add(LoadMoreSearchResults()),
      verify: (bloc) {
        final ids = bloc.state.results.map((n) => n.id).toList();
        expect(ids[Constants.pageSize], 'note_${Constants.pageSize}');
        expect(ids.last, 'note_${Constants.pageSize + 2}');
        expect(ids.first, 'note_0');
      },
    );

    blocTest<SearchBloc, SearchState>(
      'sets hasMore=false when last batch is smaller than pageSize',
      build: buildBloc,
      seed: () {
        final all = buildNoteList(Constants.pageSize + 3);
        stubSearch('query', all);
        return SearchState(
          status: SearchStatus.success,
          query: 'query',
          results: all.take(Constants.pageSize).toList(),
          nextOffset: Constants.pageSize,
          hasMore: true,
        );
      },
      act: (bloc) => bloc.add(LoadMoreSearchResults()),
      verify: (bloc) {
        expect(bloc.state.results.length, Constants.pageSize + 3);
        expect(bloc.state.hasMore, isFalse);
      },
    );

    blocTest<SearchBloc, SearchState>(
      'keeps hasMore=true when another full page remains',
      build: buildBloc,
      seed: () {
        final all = buildNoteList(Constants.pageSize * 3);
        stubSearch('query', all);
        return SearchState(
          status: SearchStatus.success,
          query: 'query',
          results: all.take(Constants.pageSize).toList(),
          nextOffset: Constants.pageSize,
          hasMore: true,
        );
      },
      act: (bloc) => bloc.add(LoadMoreSearchResults()),
      expect: () => [
        isA<SearchState>(),
        stateMatching(
          resultsLength: Constants.pageSize * 2,
          nextOffset: Constants.pageSize * 2,
          hasMore: true,
        ),
      ],
    );

    blocTest<SearchBloc, SearchState>(
      'loads all pages when LoadMoreSearchResults is dispatched repeatedly',
      build: buildBloc,
      seed: () {
        final all = buildNoteList(Constants.pageSize * 3);
        stubSearch('query', all);
        return SearchState(
          status: SearchStatus.success,
          query: 'query',
          results: all.take(Constants.pageSize).toList(),
          nextOffset: Constants.pageSize,
          hasMore: true,
        );
      },
      act: (bloc) async {
        bloc.add(LoadMoreSearchResults());
        await bloc.stream.firstWhere((s) => !s.isLoadingMore);
        bloc.add(LoadMoreSearchResults());
      },
      verify: (bloc) {
        expect(bloc.state.results.length, Constants.pageSize * 3);
        expect(bloc.state.nextOffset, Constants.pageSize * 3);
        expect(bloc.state.hasMore, isFalse);
        expect(bloc.state.isLoadingMore, isFalse);
      },
    );

    blocTest<SearchBloc, SearchState>(
      'handles pageSize + 1 notes across two load-more dispatches',
      build: buildBloc,
      seed: () {
        final all = buildNoteList(Constants.pageSize + 1);
        stubSearch('query', all);
        return SearchState(
          status: SearchStatus.success,
          query: 'query',
          results: all.take(Constants.pageSize).toList(),
          nextOffset: Constants.pageSize,
          hasMore: true,
        );
      },
      act: (bloc) => bloc.add(LoadMoreSearchResults()),
      verify: (bloc) {
        expect(bloc.state.results.length, Constants.pageSize + 1);
        expect(bloc.state.hasMore, isFalse);
        expect(bloc.state.results.last.id, 'note_${Constants.pageSize}');
      },
    );
  });

  // ── Paging ───────────────────────────────────────────────────────────────

  group('Paging', () {
    /// State after the first page of [all] was loaded for 'query'.
    SearchState firstPageOf(List<NoteMetaData> all) => SearchState(
      status: SearchStatus.success,
      query: 'query',
      results: all.take(Constants.pageSize).toList(),
      nextOffset: Constants.pageSize,
      hasMore: true,
    );

    blocTest<SearchBloc, SearchState>(
      'a search reads only the first page',
      build: () {
        stubSearch('many', buildNoteList(1000));
        return buildBloc();
      },
      act: (bloc) => bloc.add(SearchQueryChanged(query: 'many')),
      verify: (bloc) {
        verify(() => mockRepo.searchNotes('many')).called(1);
        expect(bloc.state.results, hasLength(Constants.pageSize));
        expect(bloc.state.hasMore, isTrue);
      },
    );

    blocTest<SearchBloc, SearchState>(
      'load more reads only the next page',
      build: () {
        stubSearch('query', buildNoteList(Constants.pageSize * 3));
        return buildBloc();
      },
      seed: () => firstPageOf(buildNoteList(Constants.pageSize * 3)),
      act: (bloc) => bloc.add(LoadMoreSearchResults()),
      verify: (_) {
        verify(
          () => mockRepo.searchNotes('query', offset: Constants.pageSize),
        ).called(1);
        verifyNever(() => mockRepo.searchNotes('query'));
      },
    );

    blocTest<SearchBloc, SearchState>(
      'does not repeat a note that moved into the next page',
      build: () {
        when(
          () => mockRepo.searchNotes('query', offset: Constants.pageSize),
        ).thenAnswer(
          (_) async => SearchPage(
            notes: [
              makeNote(id: 'note_0'),
              makeNote(id: 'new'),
            ],
          ),
        );
        return buildBloc();
      },
      seed: () => firstPageOf(buildNoteList(Constants.pageSize)),
      act: (bloc) => bloc.add(LoadMoreSearchResults()),
      verify: (bloc) {
        final ids = idsOf(bloc.state.results);
        expect(ids.where((id) => id == 'note_0'), hasLength(1));
        expect(ids.last, 'new');
        // Both were read, so the next page starts after both.
        expect(bloc.state.nextOffset, Constants.pageSize + 2);
      },
    );

    blocTest<SearchBloc, SearchState>(
      'drops a page that arrives after a new search started',
      build: () {
        final latePage = Completer<SearchPage>();
        when(
          () => mockRepo.searchNotes('query', offset: Constants.pageSize),
        ).thenAnswer((_) => latePage.future);
        when(() => mockRepo.searchNotes('next')).thenAnswer((_) async {
          latePage.complete(SearchPage(notes: [makeNote(id: 'stale')]));
          return const SearchPage();
        });
        return buildBloc();
      },
      seed: () => firstPageOf(buildNoteList(Constants.pageSize)),
      act: (bloc) async {
        bloc.add(LoadMoreSearchResults());
        await bloc.stream.firstWhere((s) => s.isLoadingMore);
        bloc.add(SearchQueryChanged(query: 'next'));
      },
      // The new search's success replaces results anyway, so check every
      // emitted state for the stale page, not just the final one
      expect: () => everyElement(
        predicate<SearchState>(
          (s) => s.results.every((n) => n.id != 'stale'),
          'has no stale results',
        ),
      ),
      verify: (bloc) => expect(bloc.state.query, 'next'),
    );

    blocTest<SearchBloc, SearchState>(
      'does not load more while a new search is running',
      build: buildBloc,
      seed: () => firstPageOf(
        buildNoteList(Constants.pageSize),
      ).copyWith(status: SearchStatus.loading, query: 'next'),
      act: (bloc) => bloc.add(LoadMoreSearchResults()),
      expect: () => [],
    );

    blocTest<SearchBloc, SearchState>(
      'a failed page keeps the results and can be retried',
      build: () {
        when(
          () => mockRepo.searchNotes('query', offset: Constants.pageSize),
        ).thenThrow(Exception('db error'));
        return buildBloc();
      },
      seed: () => firstPageOf(buildNoteList(Constants.pageSize)),
      act: (bloc) => bloc.add(LoadMoreSearchResults()),
      verify: (bloc) {
        expect(bloc.state.results, hasLength(Constants.pageSize));
        expect(bloc.state.isLoadingMore, isFalse);
        expect(bloc.state.hasMore, isTrue);
      },
    );
  });

  // ── LoadMoreSearchResults – no-op ────────────────────────────────────────

  group('LoadMoreSearchResults – no-op', () {
    blocTest<SearchBloc, SearchState>(
      'does nothing from initial state',
      build: buildBloc,
      act: (bloc) => bloc.add(LoadMoreSearchResults()),
      expect: () => [],
    );

    blocTest<SearchBloc, SearchState>(
      'does nothing when hasMore is false',
      build: buildBloc,
      seed: () => SearchState(
        status: SearchStatus.success,
        query: 'query',
        results: buildNoteList(3),
        hasMore: false,
      ),
      act: (bloc) => bloc.add(LoadMoreSearchResults()),
      expect: () => [],
    );

    blocTest<SearchBloc, SearchState>(
      'does nothing when already loading more',
      build: buildBloc,
      seed: () => SearchState(
        status: SearchStatus.success,
        query: 'query',
        results: buildNoteList(Constants.pageSize + 5),
        hasMore: true,
        isLoadingMore: true,
      ),
      act: (bloc) => bloc.add(LoadMoreSearchResults()),
      expect: () => [],
    );

    blocTest<SearchBloc, SearchState>(
      'does nothing after all results are already loaded',
      build: buildBloc,
      seed: () {
        final all = buildNoteList(Constants.pageSize + 2);
        stubSearch('query', all);
        return SearchState(
          status: SearchStatus.success,
          query: 'query',
          results: all,
          nextOffset: Constants.pageSize,
          hasMore: false,
        );
      },
      act: (bloc) => bloc.add(LoadMoreSearchResults()),
      expect: () => [],
    );
  });

  // ── ClearSearch ──────────────────────────────────────────────────────────

  group('ClearSearch', () {
    blocTest<SearchBloc, SearchState>(
      'resets success state to initial',
      build: buildBloc,
      seed: () => SearchState(
        status: SearchStatus.success,
        query: 'test',
        results: buildNoteList(5),
        hasMore: true,
        nextOffset: 1,
      ),
      act: (bloc) => bloc.add(ClearSearch()),
      expect: () => [const SearchState()],
    );

    blocTest<SearchBloc, SearchState>(
      'resets failure state to initial',
      build: buildBloc,
      seed: () =>
          const SearchState(status: SearchStatus.failure, query: 'fail'),
      act: (bloc) => bloc.add(ClearSearch()),
      expect: () => [const SearchState()],
    );

    blocTest<SearchBloc, SearchState>(
      'resets loading state to initial',
      build: buildBloc,
      seed: () =>
          const SearchState(status: SearchStatus.loading, query: 'pending'),
      act: (bloc) => bloc.add(ClearSearch()),
      expect: () => [const SearchState()],
    );

    blocTest<SearchBloc, SearchState>(
      'resets state when isLoadingMore is true',
      build: buildBloc,
      seed: () => SearchState(
        status: SearchStatus.success,
        query: 'query',
        results: buildNoteList(25),
        hasMore: true,
        isLoadingMore: true,
      ),
      act: (bloc) => bloc.add(ClearSearch()),
      expect: () => [const SearchState()],
    );

    blocTest<SearchBloc, SearchState>(
      'second ClearSearch from initial emits nothing (Equatable dedup)',
      build: buildBloc,
      act: (bloc) {
        bloc.add(ClearSearch());
        bloc.add(ClearSearch());
      },
      expect: () => [const SearchState()],
      verify: (bloc) {
        expect(bloc.state, const SearchState());
      },
    );
  });

  // ── Integration-style flows ──────────────────────────────────────────────

  group('SearchBloc – event sequences', () {
    blocTest<SearchBloc, SearchState>(
      'search → load more → clear returns to initial',
      build: () {
        final all = buildNoteList(Constants.pageSize + 2);
        stubSearch('flow', all);
        return buildBloc();
      },
      act: (bloc) async {
        bloc.add(SearchQueryChanged(query: 'flow'));
        await bloc.stream.firstWhere((s) => s.status == SearchStatus.success);
        bloc.add(LoadMoreSearchResults());
        await bloc.stream.firstWhere(
          (s) => !s.isLoadingMore && s.hasMore == false,
        );
        bloc.add(ClearSearch());
      },
      verify: (bloc) {
        expect(bloc.state, const SearchState());
      },
    );

    blocTest<SearchBloc, SearchState>(
      'search → clear → empty query keeps initial state',
      build: () {
        stubSearch('abc', buildNoteList(1));
        return buildBloc();
      },
      act: (bloc) async {
        bloc.add(SearchQueryChanged(query: 'abc'));
        await bloc.stream.firstWhere((s) => s.status == SearchStatus.success);
        bloc.add(ClearSearch());
        bloc.add(SearchQueryChanged(query: ''));
      },
      verify: (bloc) {
        expect(bloc.state, const SearchState());
      },
    );
  });

  // ── SearchState ──────────────────────────────────────────────────────────

  group('SearchState', () {
    test('pageSize constant is 20', () {
      expect(Constants.pageSize, 20);
    });

    test('default constructor values', () {
      const state = SearchState();
      expect(state.status, SearchStatus.initial);
      expect(state.results, isEmpty);
      expect(state.query, isEmpty);
      expect(state.hasMore, isFalse);
      expect(state.nextOffset, 0);
      expect(state.isLoadingMore, isFalse);
    });

    test('SearchStatus contains all expected values', () {
      expect(SearchStatus.values, containsAll(SearchStatus.values));
      expect(SearchStatus.values.length, 4);
    });

    test('copyWith updates each field independently', () {
      const original = SearchState();
      final note = makeNote(id: 'x');

      expect(
        original.copyWith(status: SearchStatus.loading).status,
        SearchStatus.loading,
      );
      expect(original.copyWith(results: [note]).results, [note]);
      expect(original.copyWith(query: 'query').query, 'query');
      expect(original.copyWith(hasMore: true).hasMore, isTrue);
      expect(original.copyWith(nextOffset: 2).nextOffset, 2);
      expect(original.copyWith(isLoadingMore: true).isLoadingMore, isTrue);
    });

    test('copyWith preserves unspecified fields', () {
      const original = SearchState(
        status: SearchStatus.success,
        query: 'keep',
        nextOffset: 2,
      );
      final copy = original.copyWith(hasMore: true);
      expect(copy.status, SearchStatus.success);
      expect(copy.query, 'keep');
      expect(copy.nextOffset, 2);
      expect(copy.hasMore, isTrue);
    });

    test('two states with same values are equal (Equatable)', () {
      const a = SearchState(status: SearchStatus.success, query: 'query');
      const b = SearchState(status: SearchStatus.success, query: 'query');
      expect(a, equals(b));
    });

    test('states differ when status differs', () {
      const a = SearchState(status: SearchStatus.initial);
      const b = SearchState(status: SearchStatus.loading);
      expect(a, isNot(equals(b)));
    });

    test('states differ when results differ', () {
      final a = SearchState(results: [makeNote(id: '1')]);
      final b = SearchState(results: [makeNote(id: '2')]);
      expect(a, isNot(equals(b)));
    });

    test('states differ when query differs', () {
      const a = SearchState(query: 'abc');
      const b = SearchState(query: 'b');
      expect(a, isNot(equals(b)));
    });

    test('states differ when hasMore differs', () {
      const a = SearchState(hasMore: false);
      const b = SearchState(hasMore: true);
      expect(a, isNot(equals(b)));
    });

    test('states differ when nextOffset differs', () {
      const a = SearchState(nextOffset: 0);
      const b = SearchState(nextOffset: 1);
      expect(a, isNot(equals(b)));
    });

    test('states differ when isLoadingMore differs', () {
      const a = SearchState(isLoadingMore: false);
      const b = SearchState(isLoadingMore: true);
      expect(a, isNot(equals(b)));
    });

    test('props includes all fields', () {
      final note = makeNote(id: '1');
      final state = SearchState(
        status: SearchStatus.success,
        results: [note],
        query: 'query',
        hasMore: true,
        nextOffset: 1,
        isLoadingMore: true,
      );
      expect(state.props.length, 6);
    });
  });

  // ── Removals ─────────────────────────────────────────────────────────────

  group('SearchBloc – note removals', () {
    test('drops a removed note from the current results', () async {
      final removals = StreamController<Set<String>>.broadcast();
      when(() => mockRepo.noteRemovals).thenAnswer((_) => removals.stream);
      final notes = buildNoteList(3);
      stubSearch('note', notes);

      final bloc = buildBloc();
      bloc.add(SearchQueryChanged(query: 'note'));
      await bloc.stream.firstWhere((s) => s.status == SearchStatus.success);

      removals.add({'note_1'});
      final s = await bloc.stream.first;
      expect(idsOf(s.results), ['note_0', 'note_2']);
      // The next page starts one place earlier.
      expect(s.nextOffset, 2);

      await bloc.close();
      await removals.close();
    });

    test('filters a note removed while the search is in flight', () async {
      final removals = StreamController<Set<String>>.broadcast();
      when(() => mockRepo.noteRemovals).thenAnswer((_) => removals.stream);
      final searchDone = Completer<SearchPage>();
      when(
        () => mockRepo.searchNotes(any()),
      ).thenAnswer((_) => searchDone.future);

      final bloc = buildBloc();
      bloc.add(SearchQueryChanged(query: 'note'));
      await bloc.stream.firstWhere((s) => s.status == SearchStatus.loading);

      removals.add({'note_1'});
      await Future<void>.delayed(Duration.zero);
      searchDone.complete(SearchPage(notes: buildNoteList(3)));

      final s = await bloc.stream.firstWhere(
        (s) => s.status == SearchStatus.success,
      );
      expect(idsOf(s.results), ['note_0', 'note_2']);

      await bloc.close();
      await removals.close();
    });
  });
}
