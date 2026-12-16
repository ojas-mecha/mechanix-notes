import 'package:equatable/equatable.dart';
import 'package:mechanix_notes/features/notes/data/models/note_metadata.dart';

enum SearchStatus { initial, loading, success, failure }

class SearchState extends Equatable {
  final SearchStatus status;
  final List<NoteMetaData> results;
  final String query;
  final bool hasMore;
  final int nextOffset;
  final bool isLoadingMore;

  const SearchState({
    this.status = SearchStatus.initial,
    this.results = const [],
    this.query = '',
    this.hasMore = false,
    this.nextOffset = 0,
    this.isLoadingMore = false,
  });

  SearchState copyWith({
    SearchStatus? status,
    List<NoteMetaData>? results,
    String? query,
    bool? hasMore,
    int? nextOffset,
    bool? isLoadingMore,
  }) {
    return SearchState(
      status: status ?? this.status,
      results: results ?? this.results,
      query: query ?? this.query,
      hasMore: hasMore ?? this.hasMore,
      nextOffset: nextOffset ?? this.nextOffset,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
    );
  }

  @override
  List<Object?> get props => [
    status,
    results,
    query,
    hasMore,
    nextOffset,
    isLoadingMore,
  ];
}
