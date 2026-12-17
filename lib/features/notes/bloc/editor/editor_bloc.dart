import 'dart:async';
import 'dart:io';

import 'package:bloc_concurrency/bloc_concurrency.dart';
import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:mechanix_notes/core/exceptions/storage_exception.dart';
import 'package:mechanix_notes/core/utils/app_logger.dart';
import 'package:mechanix_notes/core/utils/enums.dart';
import 'package:mechanix_notes/core/utils/helper.dart';
import 'package:mechanix_notes/features/notes/data/models/note_model.dart';
import 'package:mechanix_notes/features/notes/data/repository/note_repository.dart';
import 'package:uuid/uuid.dart';

part 'editor_event.dart';
part 'editor_state.dart';

class EditorBloc extends Bloc<EditorEvent, EditorState> {
  final NoteRepository _repository;

  StreamSubscription<NoteRenamed>? _renameSub;

  EditorBloc(this._repository) : super(const EditorInitial()) {
    on<EditorInitialised>(_onInitialised);
    on<EditorPersistEvent>(
      (event, emit) => switch (event) {
        EditorSaveRequested() => _onSaveRequested(event, emit),
        EditorAutoSaveRequested() => _onAutoSaveRequested(event, emit),
        EditorPinToggled() => _onPinToggled(event, emit),
        EditorTrashRequested() => _onTrashRequested(event, emit),
      },
      transformer: sequential(),
    );
    // Not queued: a rename must apply even while a save is in flight.
    on<_EditorNoteRenamed>(_onNoteRenamed);
    _renameSub = _repository.noteRenames.listen(
      (renamed) => add(_EditorNoteRenamed(renamed)),
    );
  }

  @override
  Future<void> close() async {
    await _renameSub?.cancel();
    return super.close();
  }

  void _onNoteRenamed(_EditorNoteRenamed event, Emitter<EditorState> emit) {
    final current = state;
    if (current is EditorLoaded && current.noteId == event.renamed.oldId) {
      AppLogger.i('EditorBloc: Following rename ${event.renamed}');
      emit(current.copyWith(noteId: event.renamed.newId));
    }
  }

  Future<String> _persist(NoteModel note) async {
    try {
      return await _repository.upsertNote(note);
    } on NoteFileMissingException catch (e) {
      AppLogger.i('EditorBloc: $e; re-creating note');
      note.fileName = null;
      return await _repository.upsertNote(note);
    }
  }

  // Event Handlers
  Future<void> _onInitialised(
    EditorInitialised event,
    Emitter<EditorState> emit,
  ) async {
    try {
      final isEditMode = event.noteId != null;

      if (isEditMode) {
        emit(
          EditorLoaded(
            noteId: event.noteId!,
            title: event.noteTitle ?? '',
            isContentLoading: true,
            isNewNote: false,
          ),
        );

        final note = await _repository.getNoteById(event.noteId!);

        if (note == null) {
          AppLogger.e('EditorBloc: Note not found for id ${event.noteId}');
          emit(const EditorFailure(ErrorCategory.noteNotFound));
          return;
        }

        final initialContent = note.content.trim().isEmpty
            ? '# '
            : note.content;

        AppLogger.i('EditorBloc: Content ready for ${event.noteId}');
        emit(
          EditorLoaded(
            noteId: note.fileName ?? note.id,
            title: event.noteTitle ?? note.title,
            markdownContent: initialContent,
            lastSavedContent: initialContent,
            lastSavedTitle: event.noteTitle ?? note.title,
            lastSavedIsPinned: note.isPinned,
            isContentLoading: false,
            isNewNote: false,
            isPinned: note.isPinned,
          ),
        );
      } else {
        final newId = const Uuid().v4();
        AppLogger.i('EditorBloc: Create mode — generated id $newId');

        emit(
          EditorLoaded(
            noteId: newId,
            title: '',
            markdownContent: '# ',
            lastSavedContent: '# ',
            lastSavedTitle: '',
            lastSavedIsPinned: false,
            isContentLoading: false,
            isNewNote: true,
          ),
        );
      }
    } catch (e) {
      AppLogger.e('EditorBloc: Failed to load note: $e');
      emit(const EditorFailure(ErrorCategory.somethingWentWrong));
    }
  }

  void _emitSaveFailure(ErrorCategory error, Emitter<EditorState> emit) {
    final latest = state;
    emit(EditorFailure(error));
    if (latest is EditorLoaded) emit(latest.copyWith(isSaving: false));
  }

  Future<void> _onSaveRequested(
    EditorSaveRequested event,
    Emitter<EditorState> emit,
  ) async {
    final current = state;
    if (current is! EditorLoaded) return;

    try {
      final markdown = event.content;
      final plainText = _plainTextOf(markdown, event.plainText);

      NoteModel? existing;
      if (current.lastSavedContent.isEmpty) {
        existing = await _repository.getNoteById(current.noteId);
      }

      final note = buildNote(
        current: current,
        content: markdown,
        plainText: plainText,
        existing: existing,
      );

      final isEmpty = note.title.trim().isEmpty && plainText.isEmpty;

      if (isEmpty) {
        if (current.isNewNote) {
          AppLogger.i('EditorBloc: Discarding empty new note');
          emit(const EditorDiscarded());
        } else {
          AppLogger.i('EditorBloc: Deleting existing note because it is empty');
          emit(EditorDeleteRequest(current.noteId));
        }
        return;
      }

      // Check if content is unchanged using in-memory baseline
      if (!current.isNewNote) {
        final lastSavedContent = existing != null
            ? existing.content
            : current.lastSavedContent;
        final lastSavedTitle = existing != null
            ? existing.title
            : current.lastSavedTitle;
        final lastSavedIsPinned = existing != null
            ? existing.isPinned
            : current.lastSavedIsPinned;

        final isContentUnchanged = lastSavedContent == markdown;
        final isTitleUnchanged =
            lastSavedTitle == note.title ||
            (isContentUnchanged && lastSavedTitle == current.title);
        final isPinUnchanged = lastSavedIsPinned == note.isPinned;

        if (isContentUnchanged && isTitleUnchanged && isPinUnchanged) {
          AppLogger.i('EditorBloc: Discarding unchanged edit');
          emit(
            EditorDiscarded(noteId: current.isDirty ? current.noteId : null),
          );
          return;
        }
      }

      emit(current.copyWith(isSaving: true, title: note.title));

      final savedId = await _persist(note);

      AppLogger.i('EditorBloc: Manual save success for $savedId');
      emit(EditorSaveSuccess(savedId));
    } on DbFullException catch (e) {
      AppLogger.e('EditorBloc: Manual save failed due to full database: $e');
      _emitSaveFailure(ErrorCategory.storageFull, emit);
    } on FileSystemException catch (e) {
      if (e.osError?.errorCode == 28 || e.message.contains('No space left')) {
        _emitSaveFailure(ErrorCategory.storageFull, emit);
      } else {
        AppLogger.e('EditorBloc: Manual save failed: $e');
        _emitSaveFailure(ErrorCategory.failedToSaveNote, emit);
      }
    } catch (e) {
      AppLogger.e('EditorBloc: Manual save failed: $e');
      _emitSaveFailure(ErrorCategory.failedToSaveNote, emit);
    }
  }

  /// Plain text of [markdown], with a lone `#` (an untyped heading) counted
  /// as empty so a note cleared down to it is treated as empty.
  static String _plainTextOf(String markdown, String? plainText) {
    if (markdown.trim() == '#') return '';
    return (plainText ?? markdownToPlainText(markdown)).trim();
  }

  (String title, String previewText) _extractTitleAndPreview(
    String currentTitle,
    String plainText, {
    String? content,
  }) {
    final trimmed = plainText.trim();
    if (trimmed.isEmpty) {
      // The title is derived from the content, so a cleared note has no title
      // left: return '' so the save path treats it as empty and deletes it.
      final hasNoContent =
          content == null || content.trim().isEmpty || content.trim() == '#';
      return (hasNoContent ? '' : currentTitle, '');
    }

    if (content != null && content.isNotEmpty) {
      final trimmedContent = content.trimLeft();
      final firstContentLine = trimmedContent.split('\n').first.trim();
      final isH1 =
          firstContentLine.startsWith('#') &&
          !firstContentLine.startsWith('##');
      if (isH1) {
        return extractTitleAndPreviewFromMarkdown(
          content,
          fallbackTitle: currentTitle,
        );
      }
    }

    return extractTitleAndPreviewFromMarkdown(
      plainText,
      fallbackTitle: currentTitle,
    );
  }

  NoteModel buildNote({
    required EditorLoaded current,
    required String content,
    required String plainText,
    NoteModel? existing,
  }) {
    final now = DateTime.now();

    final (title, previewText) = _extractTitleAndPreview(
      current.title,
      plainText,
      content: content,
    );

    return NoteModel(
      id: current.noteId,
      title: title,
      content: content,
      previewText: previewText,
      updatedAt: now,
      isPinned: current.isPinned,
      fileName: current.isNewNote ? null : current.noteId,
    );
  }

  Future<void> _onAutoSaveRequested(
    EditorAutoSaveRequested event,
    Emitter<EditorState> emit,
  ) async {
    final current = state;
    if (current is! EditorLoaded) return;

    try {
      final markdown = event.content;
      final plainText = _plainTextOf(markdown, event.plainText);

      NoteModel? existing;
      if (current.lastSavedContent.isEmpty) {
        existing = await _repository.getNoteById(current.noteId);
      }

      final note = buildNote(
        current: current,
        content: markdown,
        plainText: plainText,
        existing: existing,
      );

      // Don't auto-save if nothing changed
      if (!current.isNewNote) {
        final lastSavedContent = existing != null
            ? existing.content
            : current.lastSavedContent;
        final lastSavedTitle = existing != null
            ? existing.title
            : current.lastSavedTitle;
        final lastSavedIsPinned = existing != null
            ? existing.isPinned
            : current.lastSavedIsPinned;

        final isContentUnchanged = lastSavedContent == markdown;
        final isTitleUnchanged =
            lastSavedTitle == note.title ||
            (isContentUnchanged && lastSavedTitle == current.title);
        final isPinUnchanged = lastSavedIsPinned == note.isPinned;

        if (isContentUnchanged && isTitleUnchanged && isPinUnchanged) {
          return;
        }
      }

      // Don't auto-save an empty note. A new one is discarded on close and an
      // existing one is deleted on close; saving it here would rename the
      // existing file to the default untitled name first.
      if (note.title.trim().isEmpty && plainText.isEmpty) {
        return;
      }

      final savedId = await _persist(note);

      AppLogger.i('EditorBloc: Auto-save success for $savedId');
      final latestState = state;
      if (latestState is! EditorLoaded) return;

      emit(
        latestState.copyWith(
          noteId: savedId,
          title: note.title,
          lastSavedContent: markdown,
          lastSavedTitle: note.title,
          lastSavedIsPinned: latestState.isPinned,
          isDirty: true,
          isNewNote: false,
        ),
      );
    } on DbFullException catch (e) {
      AppLogger.e('EditorBloc: Auto-save failed due to full database: $e');
      _emitSaveFailure(ErrorCategory.storageFull, emit);
    } on FileSystemException catch (e) {
      if (e.osError?.errorCode == 28 || e.message.contains('No space left')) {
        _emitSaveFailure(ErrorCategory.storageFull, emit);
      } else {
        AppLogger.e('EditorBloc: Auto-save failed: $e');
      }
    } catch (e) {
      AppLogger.e('EditorBloc: Auto-save failed: $e');
    }
  }

  Future<void> _onPinToggled(
    EditorPinToggled event,
    Emitter<EditorState> emit,
  ) async {
    final current = state;
    if (current is! EditorLoaded) return;
    final nextPinned = !current.isPinned;

    emit(
      current.copyWith(
        isPinned: nextPinned,
        lastSavedIsPinned: nextPinned,
        isDirty: true,
      ),
    );

    if (!current.isNewNote) {
      final isPinned = await _repository.togglePinNote(current.noteId);
      final latest = state;
      if (isPinned != nextPinned && latest is EditorLoaded) {
        emit(latest.copyWith(isPinned: isPinned, lastSavedIsPinned: isPinned));
      }
    }
  }

  void _onTrashRequested(
    EditorTrashRequested event,
    Emitter<EditorState> emit,
  ) {
    final current = state;
    if (current is! EditorLoaded) return;
    emit(
      current.isNewNote
          ? const EditorDiscarded()
          : EditorDeleteRequest(current.noteId),
    );
  }
}
