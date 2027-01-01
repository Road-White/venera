import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/utils/io.dart' show overrideIO;

void main() {
  test('actual Venera IO override preserves native type classification', () async {
    final temp = await Directory.systemTemp.createTemp('novel-type-fixture-');
    addTearDown(() => temp.delete(recursive: true));
    final dir = await Directory('${temp.path}/普通目录 空格').create();
    final file = await File('${dir.path}/原文 中文.json').writeAsString('{}');
    final missing = '${temp.path}/missing';
    final paths = <String>[dir.path, file.path, missing];
    if (Platform.isMacOS || Platform.isLinux) {
      paths.add((await Link('${temp.path}/ordinary-link').create(dir.path)).path);
      paths.add((await Link('${temp.path}/file-link').create(file.path)).path);
      paths.add((await Link('${temp.path}/dangling-link').create(missing)).path);
    }
    for (final path in paths) {
      for (final follow in [false, true]) {
        final expected = await FileSystemEntity.type(path, followLinks: follow);
        final expectedSync = FileSystemEntity.typeSync(path, followLinks: follow);
        await overrideIO(() async {
          // Several requests capture the asynchronous override path's issue,
          // not just the usually-correct synchronous classification.
          for (int i = 0; i < 10; i++) {
            expect(await FileSystemEntity.type(path, followLinks: follow), expected);
            expect(FileSystemEntity.typeSync(path, followLinks: follow), expectedSync);
          }
        });
      }
    }
    await overrideIO(() async {
      await expectLater(
        FileSystemEntity.type('${dir.path}\u0000suffix', followLinks: false),
        throwsArgumentError,
      );
      // A reserved pseudo-path, not an actual SAF document or directory.
      // Native fallback for this scheme is intentionally unchanged.
      expect(await FileSystemEntity.type('android://unregistered-test-fixture',
        followLinks: false), FileSystemEntityType.notFound);
    });
  });

  test('actual Venera override scan finds newly stored book', () async {
    final temp = await Directory.systemTemp.createTemp('novel-override-scan-');
    addTearDown(() => temp.delete(recursive: true));
    await overrideIO(() async {
      final store = NovelStore(Directory('${temp.path}/books'));
      final entry = await store.importBook('Fixture', utf8.encode('Original synthetic text'));
      expect((await store.listBooks()).single.id, entry.id);
      final scanned = await store.scanBooks();
      expect(scanned.records.single.id, entry.id);
      expect(scanned.issues, isEmpty);
      if (Platform.isMacOS || Platform.isLinux) {
        final linked = await Link('${temp.path}/linked-books').create(store.directory.path);
        final rejected = await NovelStore(Directory(linked.path)).scanBooks();
        expect(rejected.records, isEmpty);
        expect(rejected.issues, hasLength(1));
      }
      final absent = Directory('${temp.path}/absent-books');
      expect((await NovelStore(absent).scanBooks()).records, isEmpty);
      expect(await absent.exists(), isFalse);
    });
  });

  test('actual Venera override reimport retains metadata and original text', () async {
    final temp = await Directory.systemTemp.createTemp('novel-override-reimport-');
    addTearDown(() => temp.delete(recursive: true));
    await overrideIO(() async {
      final store = NovelStore(Directory('${temp.path}/books'));
      final bytes = utf8.encode('Original synthetic text ${'星' * 2200}');
      final book = await store.importBook('Original title', bytes);
      await store.save(book.copyWith(page: 1, favorite: true));
      final metadata = File('${store.directory.path}/${book.id}.json');
      final body = File('${store.directory.path}/${book.id}.txt');
      final original = await metadata.readAsBytes();
      final repeated = await NovelStore(store.directory).importBook('Different title', bytes);
      expect(repeated.id, book.id);
      expect(repeated.title, 'Original title');
      expect(repeated.favorite, isTrue);
      expect(repeated.page, 1);
      expect(await metadata.readAsBytes(), original);
      expect(await body.readAsBytes(), bytes);
      expect((await store.listBooks()).single.id, book.id);
    });
  });

  test('actual Venera override rejects conflicting body without overwriting', () async {
    final temp = await Directory.systemTemp.createTemp('novel-override-conflict-');
    addTearDown(() => temp.delete(recursive: true));
    await overrideIO(() async {
      final store = NovelStore(Directory('${temp.path}/books'));
      final bytes = utf8.encode('Original synthetic text');
      final book = await store.importBook('Original title', bytes);
      final metadata = File('${store.directory.path}/${book.id}.json');
      final body = File('${store.directory.path}/${book.id}.txt');
      final original = await metadata.readAsBytes();
      await body.writeAsString('Conflicting synthetic text');
      await expectLater(store.importBook('Repeat', bytes), throwsFormatException);
      expect(await body.readAsString(), 'Conflicting synthetic text');
      expect(await metadata.readAsBytes(), original);
    });
  });
}
