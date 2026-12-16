import 'package:mechanix_notes/features/notes/data/models/note_metadata.dart';

/// One page of search results, most relevant first.
class SearchPage {
  final List<NoteMetaData> notes;

  /// Whether more results follow this page.
  final bool hasMore;

  const SearchPage({this.notes = const [], this.hasMore = false});
}
