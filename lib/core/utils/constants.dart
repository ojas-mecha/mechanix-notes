class Constants {
  static const String tableName = "notesTablev1";
  static const int pageSize = 20;
  static const int minSearchQueryLength = 3;
  static const String notesTantivyDbPath =
      "/.config/mechanix_apps/notes/tantivy";
  static const int noteTitleMaxLength = 40;
  static const int notePreviewTextMaxLength = 200;
  static const int searchResultLimit = 1000;
  static const int searchFuzzyDistance = 1;
  static const int maxDBSizeInKB = 15000; //15 mb
  static const String notesSubDir = "notes";
  static const String defaultNoteFileName = "untitled";
}
