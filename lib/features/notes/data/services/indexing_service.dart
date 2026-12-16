import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_tantivy/flutter_tantivy.dart' as tantivy;
import 'package:mechanix_notes/core/utils/app_logger.dart';
import 'package:mechanix_notes/core/utils/constants.dart';
import 'package:mechanix_notes/core/utils/helper.dart';
import 'package:mechanix_notes/core/utils/search_matcher.dart';
import 'package:mechanix_notes/features/notes/data/models/note_metadata.dart';
import 'package:mechanix_notes/features/notes/data/models/note_model.dart';
import 'package:mechanix_notes/features/notes/data/models/search_page.dart';
import 'package:mechanix_notes/features/notes/data/services/notes_index.dart';

class IndexingService {
  Future<void>? _initFuture;
  bool _initialized = false;
  tantivy.TantivyIndex? _index;

  bool get isInitialized => _initialized;

  Future<void> initialize() {
    if (_initialized) return Future.value();
    return _initFuture ??= _doInitialize().catchError((Object e, StackTrace s) {
      _initFuture = null;
      Error.throwWithStackTrace(e, s);
    });
  }

  Future<void> _doInitialize() async {
    try {
      // ignore: invalid_use_of_internal_member
      if (!tantivy.RustLib.instance.initialized) {
        await tantivy.RustLib.init();
      }
      final home = Platform.environment['HOME'];
      final indexDir = Directory('$home${Constants.notesTantivyDbPath}');
      AppLogger.d('[IndexingService] Init: ${indexDir.path}');
      if (!await indexDir.exists()) {
        await indexDir.create(recursive: true);
      }

      _index = await tantivy.TantivyIndex.open(
        dirPath: indexDir.path,
        schema: NotesIndex.buildSchema(),
        options: const tantivy.IndexOptions(resetOnSchemaChange: true),
      );

      _initialized = true;
      AppLogger.d('[IndexingService] Ready with dynamic NotesIndex');
    } catch (e) {
      AppLogger.e('[IndexingService] Init failed: $e');
      rethrow;
    }
  }

  Map<String, dynamic> noteModelToMap(NoteModel note) {
    final updatedAtMs = note.updatedAt.millisecondsSinceEpoch;
    return {
      'id': note.id,
      'title': note.title,
      'preview_text': note.previewText,
      'content': markdownToPlainText(note.content),
      'is_pinned': note.isPinned,
      'updated_at': updatedAtMs,
    };
  }

  NoteMetaData mapToMetaData(Map<String, dynamic> map) {
    final updatedAtVal = map['updated_at'];
    final updatedAtMs = updatedAtVal is int
        ? updatedAtVal
        : (updatedAtVal is BigInt ? updatedAtVal.toInt() : 0);

    return NoteMetaData(
      id: map['id'] as String? ?? '',
      title: map['title'] as String? ?? '',
      previewText: map['preview_text'] as String? ?? '',
      updatedAt: DateTime.fromMillisecondsSinceEpoch(updatedAtMs),
      isPinned: map['is_pinned'] as bool? ?? false,
    );
  }

  /// The list entry for [note], built locally so a save never needs to read
  /// the index back. Static (pure conversion), so it also works when the
  /// service is mocked.
  static NoteMetaData noteModelToMetaData(NoteModel note) {
    return NoteMetaData(
      id: note.id,
      title: note.title,
      previewText: note.previewText,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        note.updatedAt.millisecondsSinceEpoch,
      ),
      isPinned: note.isPinned,
    );
  }

  Future<void> upsertNote(NoteModel note) async {
    try {
      if (!_initialized) {
        await initialize();
      }
      AppLogger.d('[IndexingService] Upsert: id=${note.id}');
      await _index!.upsertMaps([noteModelToMap(note)], commit: true);
    } catch (e) {
      AppLogger.e('[IndexingService] Upsert failed (${note.id}): $e');
      rethrow;
    }
  }

  Future<void> upsertNotesBatch(List<NoteModel> notes) async {
    if (notes.isEmpty) return;
    try {
      if (!_initialized) {
        await initialize();
      }
      AppLogger.d('[IndexingService] Batch upsert: ${notes.length} notes');
      final maps = notes.map(noteModelToMap).toList();
      await _index!.upsertMaps(maps, commit: true);
    } catch (e) {
      AppLogger.e('[IndexingService] Batch upsert failed: $e');
      rethrow;
    }
  }

  Future<void> deleteNotesBatch(List<String> ids) async {
    try {
      if (!_initialized) {
        await initialize();
      }
      AppLogger.d('[IndexingService] Delete: $ids');
      await _index!.delete(ids: ids, commit: true);
    } catch (e) {
      AppLogger.e('[IndexingService] Delete failed: $e');
    }
  }

  Future<List<NoteMetaData>> getNotes({
    required int skip,
    required int take,
  }) async {
    try {
      if (!_initialized) {
        await initialize();
      }
      final maps = await _index!.listMaps(
        orderBy: 'updated_at',
        descending: true,
        offset: skip,
        limit: take,
      );
      return maps.map(mapToMetaData).toList();
    } catch (e) {
      AppLogger.e('[IndexingService] getNotes failed: $e');
      return [];
    }
  }

  Future<NoteMetaData?> getDocument(String id) async {
    if (!_initialized || _index == null) return null;
    try {
      final map = await _index!.getMap(id);
      return map != null ? mapToMetaData(map) : null;
    } catch (e) {
      AppLogger.e('[IndexingService] getDocument failed ($id): $e');
      return null;
    }
  }

  Future<NoteMetaData?> getNoteMetaData(String id) {
    return getDocument(id);
  }

  Future<String?> getTitleById(String id) async {
    final doc = await getDocument(id);
    if (doc != null && doc.title.isNotEmpty) {
      return doc.title;
    }
    return null;
  }

  Future<bool> togglePin(String id) async {
    try {
      if (!_initialized || _index == null) {
        await initialize();
      }
      final map = await _index!.getMap(id);
      if (map == null) return false;

      final currentPinned = map['is_pinned'] as bool? ?? false;
      final newPinned = !currentPinned;
      map['is_pinned'] = newPinned;

      await _index!.upsertMaps([map], commit: true);
      return newPinned;
    } catch (e) {
      AppLogger.e('[IndexingService] togglePin failed ($id): $e');
      return false;
    }
  }

  Future<SearchPage> search(
    String query, {
    int offset = 0,
    int limit = Constants.pageSize,
  }) async {
    try {
      if (!_initialized || _index == null) {
        await initialize();
      }
      final cleanQuery = query.trim();
      if (cleanQuery.isEmpty) return const SearchPage();

      // One extra hit tells whether another page follows.
      final hits = await _index!.searchMaps(
        cleanQuery,
        fields: ['title', 'preview_text', 'content'],
        offset: offset,
        limit: limit + 1,
        fuzzy: const tantivy.FuzzyOptions(
          distance: Constants.searchFuzzyDistance,
          prefix: true,
          transpositionCostOne: true,
        ),
      );

      AppLogger.d(
        '[IndexingService] Search: "$cleanQuery" @$offset -> ${hits.length}',
      );

      return SearchPage(
        notes: await withSnippets([
          for (final hit in hits.take(limit)) hit.$2,
        ], cleanQuery),
        hasMore: hits.length > limit,
      );
    } catch (e) {
      AppLogger.e('[IndexingService] Search failed ($query): $e');
      return const SearchPage();
    }
  }

  @visibleForTesting
  Future<List<NoteMetaData>> withSnippets(
    List<Map<String, dynamic>> maps,
    String query,
  ) async {
    if (maps.isEmpty) return const [];
    final snippets = await compute(_buildSnippets, (
      [for (final map in maps) map['content'] as String? ?? ''],
      query,
    ));
    return [
      for (final (i, map) in maps.indexed)
        mapToMetaData(map).copyWith(snippet: snippets[i]),
    ];
  }

  static List<String?> _buildSnippets((List<String>, String) args) {
    final (contents, query) = args;
    return [
      for (final content in contents) SearchMatcher.snippet(content, query),
    ];
  }

  /// Fetches every indexed note, in pages.
  Future<List<NoteMetaData>> getAllMetadata({int batchSize = 500}) async {
    if (!_initialized || _index == null) {
      await initialize();
    }
    final all = <NoteMetaData>[];
    while (true) {
      final batch = await getNotes(skip: all.length, take: batchSize);
      all.addAll(batch);
      if (batch.length < batchSize) return all;
    }
  }
}
