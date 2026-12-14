import 'package:flutter_tantivy/flutter_tantivy.dart';

class NotesIndex {
  static const int sortKeyPinnedOffset = 10000000000000000;

  static int computeSortKey(bool isPinned, int updatedAt) {
    return isPinned ? (sortKeyPinnedOffset + updatedAt) : updatedAt;
  }

  static SchemaDef buildSchema() {
    return const SchemaDef(
      idField: 'id',
      fields: [
        FieldDef(
          name: 'id',
          kind: FieldKind.text,
          stored: true,
          indexed: true,
          tokenized: false,
          fast: false,
        ),
        FieldDef(
          name: 'title',
          kind: FieldKind.text,
          stored: true,
          indexed: true,
          tokenized: true,
          fast: false,
        ),
        FieldDef(
          name: 'preview_text',
          kind: FieldKind.text,
          stored: true,
          indexed: true,
          tokenized: true,
          fast: false,
        ),
        FieldDef(
          name: 'content',
          kind: FieldKind.text,
          stored: false,
          indexed: true,
          tokenized: true,
          fast: false,
        ),
        FieldDef(
          name: 'is_pinned',
          kind: FieldKind.bool,
          stored: true,
          indexed: false,
          tokenized: false,
          fast: true,
        ),
        FieldDef(
          name: 'updated_at',
          kind: FieldKind.i64,
          stored: true,
          indexed: false,
          tokenized: false,
          fast: true,
        ),
        FieldDef(
          name: 'sort_key',
          kind: FieldKind.i64,
          stored: false,
          indexed: false,
          tokenized: false,
          fast: true,
        ),
      ],
    );
  }
}
