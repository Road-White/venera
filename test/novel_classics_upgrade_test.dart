import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/pages/novel/online_page.dart';

// Descriptor snapshots from venera-novel-configs 7668abe4 and c24b8be7.
// Only the two overlapping catalog rows and their identical TOCs are needed.
const oldConfig = {
  "key": "classics_us",
  "name": "公版经典 · US public domain · 请核实当地法律",
  "version": "1.0.0",
  "catalogUrl":
      "https://raw.githubusercontent.com/Road-White/venera-novel-configs/ee04d06fc0800b8f804c67b70e600f9a2b7b92e7/classics/books.json",
  "format": "chapter-json",
  "rightsUrl":
      "https://github.com/Road-White/venera-novel-configs/blob/ee04d06fc0800b8f804c67b70e600f9a2b7b92e7/classics/README.md",
  "status": "active",
  "checkMode": "manual",
  "lastReviewed": "2026-12-30",
};
const newConfig = {
  "key": "classics_us",
  "name": "公版经典 · US public domain · 请核实当地法律",
  "version": "1.1.0",
  "catalogUrl":
      "https://raw.githubusercontent.com/Road-White/venera-novel-configs/c46e9778a500050bcc6490ae3a980451f172d15d/classics/books.json",
  "format": "chapter-json",
  "rightsUrl":
      "https://github.com/Road-White/venera-novel-configs/blob/c46e9778a500050bcc6490ae3a980451f172d15d/classics/README.md",
  "status": "active",
  "checkMode": "manual",
  "lastReviewed": "2027-01-01",
};
final today = DateTime(2027, 1, 2);
List<int> config(Map<String, String> value) => utf8.encode(
  jsonEncode({
    'schemaVersion': 1,
    'sources': [value],
  }),
);
final old = decodeNovelCatalog(config(oldConfig), today: today).single;
final current = decodeNovelCatalog(config(newConfig), today: today).single;
final books = utf8.encode(r'''{
  "schemaVersion": 1,
  "books": [
    {
      "id": "pg25332",
      "title": "阿Q正传（阿Ｑ正傳） · PG #25332",
      "author": "鲁迅",
      "chaptersUrl": "pg25332.json"
    },
    {
      "id": "pg11",
      "title": "Alice’s Adventures in Wonderland · PG #11",
      "author": "Lewis Carroll",
      "chaptersUrl": "pg11.json"
    }
  ]
}
''');
final alice = utf8.encode(r'''{
  "schemaVersion": 1,
  "chapters": [
    {
      "id": "complete",
      "title": "完整正文（含原许可证） · Full text with license · 美国公版，请核实当地法律 / US public domain, check local law",
      "textUrl": "https://raw.githubusercontent.com/GITenberg/Alice-s-Adventures-in-Wonderland_11/7f18748e114b994d5d9454d5793581bc0b9cf9d7/11-0.txt"
    }
  ]
}
''');
final lu = utf8.encode(r'''{
  "schemaVersion": 1,
  "chapters": [
    {
      "id": "complete",
      "title": "完整正文（含原许可证） · Full text with license · 美国公版，请核实当地法律 / US public domain, check local law",
      "textUrl": "https://raw.githubusercontent.com/GITenberg/----_25332/bb14b946cfc1fa12ce93f42619a848f24ffd058e/25332-0.txt"
    }
  ]
}
''');
void main() {
  late Directory dir;
  late OnlineShelfStore shelf;
  late NovelCatalogStore catalog;
  final before = decodeOnlineBooks(books, old.catalogUrl);
  final after = decodeOnlineBooks(books, current.catalogUrl);
  OnlineShelfEntry record(int i) => OnlineShelfEntry(
    sourceKey: old.key,
    origin: old.catalogUrl,
    book: before[i],
    favorite: true,
    chapterId: 'complete',
    page: 2,
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('classics-');
    shelf = OnlineShelfStore(dir);
    catalog = NovelCatalogStore(dir);
  });
  tearDown(() async => dir.delete(recursive: true));

  test(
    'same-key replacement strands the original; merge cannot resolve it',
    () async {
      await catalog.replace(config(oldConfig), today: today);
      await shelf.save(record(0));
      await expectLater(
        catalog.merge(config(newConfig), today: today),
        throwsFormatException,
      );
      await catalog.replace(config(newConfig), today: today);
      final sources = await catalog.load(today: today);
      final saved = (await shelf.list()).single;
      expect(
        () => saved.resolveSource(sources, today: today),
        throwsFormatException,
      );
      final fresh = await shelf.load(current, after.first);
      expect(fresh.id, isNot(saved.id));
      expect(fresh.page, 0);
      expect(fresh.favorite, isFalse);
      expect(saved.page, 2);
      expect(saved.favorite, isTrue);
    },
  );

  final client = OnlineNovelClient(current, today: today);
  List<OnlineChapter> toc(int i) =>
      decodeOnlineChapters(i == 0 ? lu : alice, after[i].chaptersUrl);
  Future<ClassicsRecovery?> preview(int i) =>
      ClassicsRecovery.preview(shelf, client, after[i], toc(i));
  Future<void> prepare() async {
    await catalog.replace(config(newConfig), today: today);
    await shelf.save(record(0));
  }

  test(
    'both reviewed pins copy progress without authorizing the old URL',
    () async {
      await prepare();
      await shelf.save(record(1));
      for (final i in [0, 1]) {
        final offer = (await preview(i))!;
        final copy = await offer.copy();
        expect(copy.origin, current.catalogUrl);
        expect(copy.id, isNot(record(i).id));
        expect(await preview(i), isNull);
        expect(
          () => offer.previous.resolveSource([current], today: today),
          throwsFormatException,
        );
      }
      final cold = OnlineShelfStore(dir);
      expect(await cold.list(), hasLength(4));
      for (final i in [0, 1]) {
        final entry = await cold.load(current, after[i]);
        expect(entry.chapterId, 'complete');
        expect(entry.page, 2);
        expect(entry.favorite, isTrue);
        expect((await cold.load(old, before[i])).toJson(), record(i).toJson());
      }
      await catalog.replace(config(oldConfig), today: today);
      expect(
        record(0)
            .resolveSource(await catalog.load(today: today), today: today)
            .catalogUrl,
        old.catalogUrl,
      );
    },
  );

  test('same name, key, host or chapter id alone never qualifies', () async {
    await prepare();
    final b = after.first;
    final c = toc(0).single;
    for (final changed in [
      OnlineNovel('other', b.title, b.author, b.chaptersUrl),
      OnlineNovel(b.id, b.title, 'other', b.chaptersUrl),
      OnlineNovel(
        b.id,
        b.title,
        b.author,
        b.chaptersUrl.resolve('../other/pg25332.json'),
      ),
    ]) {
      expect(
        await ClassicsRecovery.preview(shelf, client, changed, [c]),
        isNull,
      );
    }
    for (final list in [
      [c, c],
      [OnlineChapter('other', c.title, c.textUrl)],
      [OnlineChapter(c.id, 'another edition', c.textUrl)],
      [OnlineChapter(c.id, c.title, c.textUrl.resolve('changed.txt'))],
    ]) {
      expect(await ClassicsRecovery.preview(shelf, client, b, list), isNull);
    }
    for (final delta in [
      {'status': 'disabled'},
      {'key': 'other'},
      {
        'catalogUrl': current.catalogUrl
            .resolve('../other/books.json')
            .toString(),
      },
    ]) {
      final data = config({...newConfig, ...delta});
      await catalog.replace(data, today: today);
      final changed = decodeNovelCatalog(data, today: today).single;
      expect(
        await ClassicsRecovery.preview(
          shelf,
          OnlineNovelClient(changed, today: today),
          b,
          [c],
        ),
        isNull,
      );
    }
    await catalog.replace(config(newConfig), today: today);
    expect(
      await ClassicsRecovery.preview(
        shelf,
        OnlineNovelClient(current, today: DateTime(2027, 5)),
        b,
        [c],
      ),
      isNull,
    );
    await shelf.save(record(0).copyWith(chapterId: 'different'));
    expect(await preview(0), isNull);
    final oldBook = before.first;
    await shelf.save(
      OnlineShelfEntry(
        sourceKey: old.key,
        origin: old.catalogUrl,
        book: OnlineNovel(
          oldBook.id,
          oldBook.title,
          'changed',
          oldBook.chaptersUrl,
        ),
        chapterId: 'complete',
      ),
    );
    expect(await preview(0), isNull);
  });

  test(
    'recheck removal, concurrent favorite, empty destination and damaged file',
    () async {
      await prepare();
      final offer = (await preview(0))!;
      await catalog.replace(config(oldConfig), today: today);
      await expectLater(offer.copy(), throwsStateError);
      await prepare();
      await shelf.save(record(0).copyWith(page: 5));
      await expectLater(offer.copy(), throwsStateError);
      expect(await shelf.list(), hasLength(1));
      await prepare();
      final blank = await shelf.load(current, after.first);
      final other = OnlineShelfStore(dir);
      final saved = other.save(blank.copyWith(favorite: true));
      await expectLater(offer.copy(), throwsStateError);
      await saved;
      expect((await other.load(current, after.first)).chapterId, isNull);
      expect((await other.load(current, after.first)).favorite, isTrue);
      await other.save(blank);
      expect(await preview(0), isNull);
      final file = File('${other.directory.path}/${blank.id}.json');
      await file.writeAsString('damaged');
      await expectLater(offer.copy(), throwsStateError);
      expect(await file.readAsString(), 'damaged');
      expect(
        (await other.load(old, before.first)).toJson(),
        record(0).toJson(),
      );
    },
  );

  test('staging write failure preserves old record and allows retry', () async {
    await prepare();
    final offer = (await preview(0))!;
    final parent = Zone.current;
    await IOOverrides.runZoned(
      () async {
        await expectLater(offer.copy(), throwsA(isA<FileSystemException>()));
      },
      createFile: (path) {
        if (path.endsWith('${Platform.pathSeparator}data')) {
          throw const FileSystemException('synthetic staging failure');
        }
        return parent.run(() => File(path));
      },
      fseGetType: (path, follow) =>
          parent.run(() => FileSystemEntity.type(path, followLinks: follow)),
    );
    expect((await shelf.list()).single.toJson(), record(0).toJson());
    expect((await offer.copy()).page, 2);
  });

  test('a disabled or removed destination invalidates an open offer', () async {
    await prepare();
    final offer = (await preview(0))!;
    await catalog.replace(
      config({...newConfig, 'status': 'disabled'}),
      today: today,
    );
    expect(await preview(0), isNull);
    await expectLater(offer.copy(), throwsStateError);
    await catalog.replace(
      utf8.encode('{"schemaVersion":1,"sources":[]}'),
      today: today,
    );
    await expectLater(offer.copy(), throwsStateError);
    expect((await shelf.list()).single.toJson(), record(0).toJson());
  });

  testWidgets(
    'catalog → TOC → cancel or copy without requesting the old source or text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final calls = <Uri>[];
      final live = OnlineNovelClient(
        current,
        today: today,
        fetch: (url) async {
          calls.add(url);
          if (url == current.catalogUrl) return books;
          if (url == after.first.chaptersUrl) return lu;
          throw StateError('Unexpected request');
        },
      );
      await tester.runAsync(() async {
        await prepare();
        await tester.pumpWidget(
          MaterialApp(
            home: OnlineNovelPage(client: live, shelf: shelf),
          ),
        );
        Future<void> tap(String text) async {
          await tester.tap(find.text(text));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
        }

        Future<void> wait(String text) async {
          for (var i = 0; i < 60; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
            await tester.pump(const Duration(milliseconds: 100));
            if (find.text(text).evaluate().isNotEmpty) break;
          }
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.text(text), findsOneWidget);
        }

        await tap('Load online catalog');
        await tap('Continue');
        await wait(after.first.title);
        await tap(after.first.title);
        await tap('Continue');
        const action = 'Copy progress from Classics 1.0.0';
        await wait(action);
        await tap(action);
        await tap('Cancel');
        expect(await shelf.list(), hasLength(1));
        await tap(action);
        await tap('Copy');
        await wait('Continue at page 3');
        expect(find.byIcon(Icons.star), findsOneWidget);
        expect(calls, [current.catalogUrl, after.first.chaptersUrl]);
        expect(await OnlineShelfStore(dir).list(), hasLength(2));
      });
    },
  );
}
