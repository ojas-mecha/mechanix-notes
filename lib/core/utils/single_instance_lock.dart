import 'dart:io';

/// Ensures only one instance of Mechanix Notes runs at a time.
///
/// Uses a non-blocking [flock](https://man7.org/linux/man-pages/man2/flock.2.html)
/// on a lock file under the runtime/config directory. The kernel releases the
/// lock automatically when the process exits or crashes, so there are no
/// stale locks to clean up (unlike a PID file).
class SingleInstanceLock {
  static RandomAccessFile? _raf;

  /// Returns [true] if this process acquired the lock, [false] if another
  /// instance already holds it.
  static Future<bool> acquire() async {
    final lockDir = Directory(
      Platform.environment['XDG_RUNTIME_DIR'] != null
          ? '${Platform.environment['XDG_RUNTIME_DIR']}/mechanix/notes'
          : '${Platform.environment['HOME'] ?? Directory.current.path}'
              '/.config/mechanix_apps/notes',
    );

    if (!await lockDir.exists()) {
      await lockDir.create(recursive: true);
    }

    final lockFile = File('${lockDir.path}/mechanix-notes.lock');
    // To obtain an exclusive lock, the file must be opened for writing.
    _raf = lockFile.openSync(mode: FileMode.write);

    try {
      // FileLock.exclusive throws immediately if another process holds the lock.
      await _raf!.lock(FileLock.exclusive);
      return true;
    } catch (_) {
      await _raf!.close();
      _raf = null;
      return false;
    }
  }

  /// Releases the lock explicitly. The OS also releases it on process exit.
  static void release() {
    _raf?.close();
    _raf = null;
  }
}
