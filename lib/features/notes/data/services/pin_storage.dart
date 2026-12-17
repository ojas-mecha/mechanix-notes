import 'dart:convert';
import 'dart:io';

import 'package:mechanix_notes/core/utils/app_logger.dart';

class PinStorage {
  PinStorage({required Directory notesDirectory})
    : _file = File('${notesDirectory.path}/.mechanix/pins.json');

  final File _file;

  Set<String> _pinned = {};
  bool _loaded = false;
  Future<void>? _loading;

  /// Memory holds a change that could not be written yet.
  bool _unsaved = false;

  /// Changes run one at a time, so each starts from the result of the last.
  Future<void> _queue = Future.value();

  bool isPinned(String id) => _pinned.contains(id);

  Set<String> get pinnedIds => Set.of(_pinned);

  /// Reads the file, once. Never throws: if the file cannot be read there are
  /// no pins for now, nothing is written over it, and the next call retries.
  Future<void> load() {
    if (_loaded) return Future.value();
    return _loading ??= _read().whenComplete(() => _loading = null);
  }

  Future<void> _read() async {
    try {
      _pinned = _parse(await _file.readAsBytes());
      _loaded = true;
    } on PathNotFoundException {
      _loaded = true; // nothing pinned yet
    } on FormatException catch (e) {
      AppLogger.e('[PinStorage] Damaged file, starting without pins: $e');
      try {
        await _file.rename('${_file.path}.bak');
        _loaded = true;
      } on FileSystemException catch (e) {
        AppLogger.e('[PinStorage] Could not set the damaged file aside: $e');
      }
    } on FileSystemException catch (e) {
      AppLogger.e('[PinStorage] Could not read pins: $e');
    }
  }

  static Set<String> _parse(List<int> bytes) {
    final json = jsonDecode(utf8.decode(bytes));
    if (json case {'pinned': final List<dynamic> ids}) {
      return ids.whereType<String>().toSet();
    }
    throw const FormatException('no "pinned" list');
  }

  /// Pins or unpins [id] and returns its new state. Throws, changing nothing,
  /// if it cannot be saved.
  Future<bool> toggle(String id) => _enqueue(() async {
    await _ensureLoaded();
    final next = pinnedIds;
    final pinned = next.add(id);
    if (!pinned) next.remove(id);
    await _write(next);
    _pinned = next;
    return pinned;
  });

  Future<void> setPinned(String id, bool pinned) =>
      _update((ids) => pinned ? ids.add(id) : ids.remove(id));

  /// Moves the pin of a renamed note to its new name.
  Future<void> rename(String oldId, String newId) => _update((ids) {
    if (ids.remove(oldId)) {
      ids.add(newId);
    } else {
      ids.remove(newId);
    }
  });

  Future<void> remove(Iterable<String> ids) =>
      _update((pinned) => pinned.removeAll(ids));

  /// A change that follows from a note being saved, renamed or deleted. It
  /// must not make that fail, so an error is only logged; the change stays in
  /// memory and is written with the next one.
  Future<void> _update(void Function(Set<String> ids) change) =>
      _enqueue(() async {
        try {
          await _ensureLoaded();
          final next = pinnedIds;
          change(next);
          final unchanged =
              next.length == _pinned.length && next.containsAll(_pinned);
          if (unchanged && !_unsaved) return;
          _pinned = next;
          _unsaved = true;
          await _write(next);
        } on FileSystemException catch (e) {
          AppLogger.e('[PinStorage] Could not save pins: $e');
        }
      });

  Future<void> _ensureLoaded() async {
    await load();
    if (!_loaded) {
      throw FileSystemException('Pins could not be read', _file.path);
    }
  }

  Future<void> _write(Set<String> ids) async {
    await _file.parent.create(recursive: true);
    final temp = File('${_file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({'version': 1, 'pinned': ids.toList()..sort()}),
      flush: true,
    );
    await temp.rename(_file.path);
    _unsaved = false;
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }
}
