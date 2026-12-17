import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_notes/features/notes/data/services/pin_storage.dart';

void main() {
  late Directory dir;
  late File file;

  PinStorage open() => PinStorage(notesDirectory: dir);
  Future<Set<String>> reloaded() async {
    final pins = open();
    await pins.load();
    return pins.pinnedIds;
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('pin_storage_test_');
    file = File('${dir.path}/.mechanix/pins.json');
  });

  tearDown(() => dir.deleteSync(recursive: true));

  test('starts empty and writes nothing until a note is pinned', () async {
    final pins = open();
    await pins.load();
    await pins.setPinned('a.md', false);
    await pins.remove(['a.md']);
    await pins.rename('a.md', 'b.md');

    expect(pins.pinnedIds, isEmpty);
    expect(file.parent.existsSync(), isFalse);
  });

  test('toggle saves the new state and returns it', () async {
    final pins = open();

    expect(await pins.toggle('दुनिया "1".md'), isTrue);
    expect(await reloaded(), {'दुनिया "1".md'});
    expect(await pins.toggle('दुनिया "1".md'), isFalse);
    expect(await reloaded(), isEmpty);
  });

  test('toggling before load keeps the pins already saved', () async {
    await open().toggle('a.md');

    await open().toggle('b.md');

    expect(await reloaded(), {'a.md', 'b.md'});
  });

  test('changes made at the same time are all kept', () async {
    final pins = open();
    await Future.wait([
      for (var i = 0; i < 30; i++) pins.toggle('$i.md'),
      for (var i = 0; i < 5; i++) pins.toggle('same.md'),
    ]);

    expect(await reloaded(), {for (var i = 0; i < 30; i++) '$i.md', 'same.md'});
    expect(file.parent.listSync().map((f) => f.path), [file.path]);
  });

  test('rename moves the pin, and only the pin of that note', () async {
    final pins = open();
    await pins.toggle('old.md');
    await pins.toggle('taken.md');

    await pins.rename('old.md', 'new.md');
    await pins.rename('unpinned.md', 'taken.md');

    expect(await reloaded(), {'new.md'});
  });

  for (final (name, content) in [
    ('cut short', '{"version":1,"pinn'),
    ('empty', ''),
    ('of another shape', '["a.md"]'),
  ]) {
    test('a file that is $name is set aside, not lost', () async {
      file
        ..createSync(recursive: true)
        ..writeAsStringSync(content);

      final pins = open();
      await pins.toggle('b.md');

      expect(await reloaded(), {'b.md'});
      expect(File('${file.path}.bak').readAsStringSync(), content);
    });
  }

  test('a file that is not UTF-8 is treated as damaged', () async {
    file
      ..createSync(recursive: true)
      ..writeAsBytesSync([0xff, 0xfe, 0x00]);

    expect(await reloaded(), isEmpty);
    expect(File('${file.path}.bak').existsSync(), isTrue);
  });

  group('when the file cannot be read', () {
    // A folder in its place: reading fails, and not because it is missing.
    setUp(() => Directory(file.path).createSync(recursive: true));

    test('nothing is written and a later attempt works', () async {
      final pins = open();
      await pins.load();

      await expectLater(
        pins.toggle('b.md'),
        throwsA(isA<FileSystemException>()),
      );
      await pins.remove(['a.md']); // only logged
      expect(pins.isPinned('b.md'), isFalse);
      expect(Directory(file.path).existsSync(), isTrue);

      Directory(file.path).deleteSync();
      file.writeAsStringSync(
        jsonEncode({
          'version': 1,
          'pinned': ['a.md'],
        }),
      );
      await pins.toggle('b.md');
      expect(await reloaded(), {'a.md', 'b.md'});
    });
  });

  test('a failed write undoes a toggle but keeps a rename for later', () async {
    final pins = open();
    await pins.toggle('a.md');
    final blocker = Directory('${file.path}.tmp')..createSync();

    await expectLater(pins.toggle('b.md'), throwsA(isA<FileSystemException>()));
    await pins.rename('a.md', 'c.md');
    expect(pins.pinnedIds, {'c.md'});
    expect(await reloaded(), {'a.md'});

    blocker.deleteSync();
    await pins.remove(['unrelated.md']);
    expect(await reloaded(), {'c.md'});
  });
}
