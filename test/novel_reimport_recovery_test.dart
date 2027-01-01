import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/store.dart';

void main() {
  late Directory dir;
  late NovelStore store;
  final text = 'Original synthetic text: ${'星' * 2000}';
  final bytes = utf8.encode(text);
  late NovelBook book;
  late File metadata;
  late File body;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('novel-reimport-');
    store = NovelStore(dir);
    book = await store.importBook('Original title', bytes);
    await store.save(book.copyWith(page: 1, favorite: true));
    metadata = File('${dir.path}/${book.id}.json');
    body = File('${dir.path}/${book.id}.txt');
  });

  tearDown(() async {
    await dir.delete(recursive: true);
  });

  test('reimport of original bytes reconstructs missing text but retains metadata', () async {
    final before = await metadata.readAsBytes();
    await body.delete();
    final reopened = NovelStore(dir);
    final restored = await reopened.importBook('Unexpected new title', bytes);
    expect(restored.id, book.id);
    expect(restored.title, 'Original title');
    expect(restored.favorite, isTrue);
    expect(restored.page, 1);
    expect(await metadata.readAsBytes(), before);
    expect((await reopened.readPages(restored)).join(), text);
    expect((await reopened.listBooks()).single.id, book.id);
  });

  test('rejects mismatched metadata identity without returning another book', () async {
    final other = await store.importBook('Other', utf8.encode('Other original text'));
    final wrong = utf8.encode(jsonEncode(other.toJson()));
    await metadata.writeAsBytes(wrong);
    await expectLater(store.importBook('Repeat', bytes), throwsFormatException);
    expect(await metadata.readAsBytes(), wrong);
    expect(await body.readAsString(), text);
    expect((await store.readPages(other)).join(), 'Other original text');
  });

  test('rejects conflicting existing text and preserves bytes and progress', () async {
    final before = await metadata.readAsBytes();
    final conflicting = utf8.encode('Different synthetic text');
    await body.writeAsBytes(conflicting);
    await expectLater(store.importBook('Repeat', bytes), throwsFormatException);
    expect(await metadata.readAsBytes(), before);
    expect(await body.readAsBytes(), conflicting);
  });

  test('rejects existing directory at text path and retains metadata', () async {
    final before = await metadata.readAsBytes();
    await body.delete();
    await Directory(body.path).create();
    await expectLater(store.importBook('Repeat', bytes), throwsFormatException);
    expect(await metadata.readAsBytes(), before);
    expect(await Directory(body.path).exists(), isTrue);
  });

  test('same-ID concurrent imports share first metadata in one isolate', () async {
    final newBytes = utf8.encode('Another unique synthetic novel');
    final results = await Future.wait([
      store.importBook('First title', newBytes),
      NovelStore(dir).importBook('Second title', newBytes),
    ]);
    expect(results.first.id, results.last.id);
    expect(results.map((book) => book.title), ['First title', 'First title']);
    expect((await NovelStore(dir).listBooks()).length, 2);
    expect((await store.readPages(results.last)).join(),
      'Another unique synthetic novel');
  });

  test('rejects symlink and preserves target even when dangling', () async {
    final before = await metadata.readAsBytes();
    final outside = File('${dir.path}/guard-original.txt');
    await outside.writeAsString('Separate synthetic file');
    await body.delete();
    final link = Link(body.path);
    await link.create(outside.path);
    await expectLater(store.importBook('Repeat', bytes), throwsFormatException);
    expect(await outside.readAsString(), 'Separate synthetic file');
    expect(await metadata.readAsBytes(), before);
    await outside.delete();
    await expectLater(store.importBook('Repeat', bytes), throwsFormatException);
    expect(await outside.exists(), isFalse);
    expect(await FileSystemEntity.type(link.path, followLinks: false),
      FileSystemEntityType.link);
    expect(await metadata.readAsBytes(), before);
  }, skip: !(Platform.isLinux || Platform.isMacOS));

  test('failed restoration is retryable and does not rewrite metadata', () async {
    final before = await metadata.readAsBytes();
    await body.delete();
    await expectLater(
      IOOverrides.runZoned(
        () => store.importBook('Repeat', bytes),
        createDirectory: (_) => throw const FileSystemException('Fixture write failed'),
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(await metadata.readAsBytes(), before);
    expect(await body.exists(), isFalse);
    final restored = await store.importBook('Repeat', bytes);
    expect(restored.favorite, isTrue);
    expect(restored.page, 1);
    expect((await store.readPages(restored)).join(), text);
  });
}
