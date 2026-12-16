import 'dart:async';

import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mechanix_notes/core/utils/app_logger.dart';
import 'package:mechanix_notes/core/utils/constants.dart';
import 'package:mechanix_notes/features/notes/bloc/search/search_event.dart';
import 'package:mechanix_notes/features/notes/bloc/search/search_state.dart';
import 'package:mechanix_notes/features/notes/data/models/note_metadata.dart';
import 'package:mechanix_notes/features/notes/data/repository/note_repository.dart';

class SearchBloc extends Bloc<SearchEvent, SearchState> {
  final NoteRepository noteRepository;
  late final StreamSubscription<Set<String>> _removalsSub;

  /// Ids removed while a search was in flight; that search may have read the
  /// index before the removal and must not show them.
  final Set<String> _removedDuringSearch = {};

  /// Changes with every new or cleared search, so a page that arrives late is
  /// not added to another search's results.
  int _searchCount = 0;

  SearchBloc({required this.noteRepository}) : super(const SearchState()) {
    on<SearchQueryChanged>(_onSearchQueryChanged, transformer: restartable());
    on<LoadMoreSearchResults>(
      _onLoadMoreSearchResults,
      transformer: droppable(),
    );
    on<ClearSearch>(_onClearSearch);
    on<SearchNotesRemoved>(_onNotesRemoved);

    // A note deleted from the editor is removed from the index after the
    // editor has already popped, so the re-run search can still return it.
    _removalsSub = noteRepository.noteRemovals.listen(
      (ids) => add(SearchNotesRemoved(ids: ids)),
    );
  }

  @override
  Future<void> close() async {
    await _removalsSub.cancel();
    return super.close();
  }

  Future<void> _onSearchQueryChanged(
    SearchQueryChanged event,
    Emitter<SearchState> emit,
  ) async {
    _searchCount++;
    final query = event.query.trim();
    if (query.length < Constants.minSearchQueryLength) {
      emit(const SearchState());
      return;
    }

    emit(
      state.copyWith(
        status: SearchStatus.loading,
        query: query,
        isLoadingMore: false,
      ),
    );
    AppLogger.i("Searching notes for query: $query");

    _removedDuringSearch.clear();
    try {
      final page = await noteRepository.searchNotes(query);
      final notes = _withoutRemoved(page.notes);

      AppLogger.i("Loaded ${notes.length} matching notes");

      emit(
        state.copyWith(
          status: SearchStatus.success,
          results: notes,
          hasMore: page.hasMore,
          nextOffset: notes.length,
          isLoadingMore: false,
        ),
      );
    } catch (e) {
      AppLogger.e("Error searching notes: $e");
      emit(state.copyWith(status: SearchStatus.failure, isLoadingMore: false));
    }
  }

  Future<void> _onLoadMoreSearchResults(
    LoadMoreSearchResults event,
    Emitter<SearchState> emit,
  ) async {
    // While a new search runs, the query no longer matches the results.
    if (state.status != SearchStatus.success) return;
    if (state.isLoadingMore || !state.hasMore) return;

    AppLogger.i("Loading more search results");
    final search = _searchCount;
    _removedDuringSearch.clear();
    emit(state.copyWith(isLoadingMore: true));

    try {
      final page = await noteRepository.searchNotes(
        state.query,
        offset: state.nextOffset,
      );
      if (search != _searchCount) return;

      final notes = _withoutRemoved(page.notes);
      // A note edited since the last page may have moved into this one.
      final shown = {for (final n in state.results) n.id};

      emit(
        state.copyWith(
          results: [
            ...state.results,
            ...notes.where((n) => !shown.contains(n.id)),
          ],
          isLoadingMore: false,
          hasMore: page.hasMore,
          nextOffset: state.nextOffset + notes.length,
        ),
      );
    } catch (e) {
      AppLogger.e("Error loading more search results: $e");
      if (search == _searchCount) emit(state.copyWith(isLoadingMore: false));
    }
  }

  List<NoteMetaData> _withoutRemoved(List<NoteMetaData> notes) =>
      notes.where((n) => !_removedDuringSearch.contains(n.id)).toList();

  void _onNotesRemoved(SearchNotesRemoved event, Emitter<SearchState> emit) {
    _removedDuringSearch.addAll(event.ids);
    final remaining = state.results
        .where((n) => !event.ids.contains(n.id))
        .toList();
    final removed = state.results.length - remaining.length;
    if (removed == 0) return;

    emit(
      state.copyWith(
        results: remaining,
        nextOffset: state.nextOffset - removed,
      ),
    );
  }

  void _onClearSearch(ClearSearch event, Emitter<SearchState> emit) {
    _searchCount++;
    emit(const SearchState());
  }
}
