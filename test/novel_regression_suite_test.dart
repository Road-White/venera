import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/pages/novel/novel_page.dart';
import 'package:venera/pages/novel/online_page.dart';

final _today = DateTime(2026, 12, 31);

NovelSourceDescriptor _source({
  String key = 'original',
  String host = 'raw.githubusercontent.com',
  String status = 'active',
}) => NovelSourceDescriptor(
  key: key,
  name: 'Synthetic reader fixture',
  version: '1.0.0',
  catalogUrl: Uri.https(host, '/fixture/books.json'),
  format: 'chapter-json',
  rightsUrl: Uri.https(host, '/fixture/terms'),
  status: status,
  lastReviewed: '2026-12-31',
);

OnlineNovel _book(NovelSourceDescriptor source) => OnlineNovel(
  'book', '原创测试书籍', 'Fixture author',
  source.catalogUrl.resolve('toc.json'),
);

class _MemoryShelf extends OnlineShelfStore {
  _MemoryShelf() : super(Directory.systemTemp);
  OnlineShelfEntry? saved;
  bool fail = false;

  @override
  Future<void> save(OnlineShelfEntry entry) async {
    if (fail) throw const FileSystemException('Fixture write failed');
    saved = entry;
  }
}

void main() {
  test('online shelf isolates same book ID by source and origin', () async {
    final dir = await Directory.systemTemp.createTemp('novel-regression-');
    addTearDown(() => dir.delete(recursive: true));
    final shelf = OnlineShelfStore(dir);
    final sources = [
      _source(),
      _source(key: 'another'),
      _source(host: 'example.org'),
    ];
    for (var i = 0; i < sources.length; i++) {
      final source = sources[i];
      final initial = await shelf.load(source, _book(source));
      await shelf.save(initial.copyWith(
        chapterId: 'chapter', page: i, favorite: i == 1,
      ));
    }
    final reopened = OnlineShelfStore(dir);
    final saved = await reopened.list();
    expect(saved.map((item) => item.id).toSet(), hasLength(3));
    expect(saved.first.favorite, isTrue);
    for (var i = 0; i < sources.length; i++) {
      final source = sources[i];
      final entry = await reopened.load(source, _book(source));
      expect(entry.page, i);
      expect(entry.favorite, i == 1);
    }
    final original = await reopened.load(sources.first, _book(sources.first));
    expect(() => original.resolveSource([sources.last], today: _today),
      throwsFormatException);
    final updatedBook = OnlineNovel('book', 'New title', 'New author',
      sources.first.catalogUrl.resolve('new-toc.json'));
    final refreshed = await reopened.load(sources.first, updatedBook);
    expect(refreshed.book.title, 'New title');
    expect(refreshed.book.chaptersUrl.path, '/fixture/new-toc.json');
    expect(refreshed.page, original.page);
    expect(refreshed.chapterId, original.chapterId);
  });

  test('invalid shelf save and synthetic write failure preserve bytes', () async {
    final dir = await Directory.systemTemp.createTemp('novel-regression-');
    addTearDown(() => dir.delete(recursive: true));
    final shelf = OnlineShelfStore(dir);
    final source = _source();
    final entry = (await shelf.load(source, _book(source)))
      .copyWith(chapterId: 'first', page: 2, favorite: true);
    await shelf.save(entry);
    final file = (await shelf.directory.list().toList()).whereType<File>().single;
    final before = await file.readAsBytes();
    await expectLater(shelf.save(entry.copyWith(page: -1)), throwsFormatException);
    expect(await file.readAsBytes(), before);
    await expectLater(
      IOOverrides.runZoned(
        () => shelf.save(entry.copyWith(page: 3)),
        createDirectory: (_) => throw const FileSystemException('Fixture write failed'),
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(await file.readAsBytes(), before);
    expect((await OnlineShelfStore(dir).list()).single.page, 2);
  });

  test('normalized TXT duplicate keeps original metadata and UTF-8 text', () async {
    final dir = await Directory.systemTemp.createTemp('novel-regression-');
    addTearDown(() => dir.delete(recursive: true));
    final store = NovelStore(dir);
    final text = '第一页📚\n${'星' * 2000}\n第二页';
    final book = await store.importBook('Original', utf8.encode(text));
    await store.save(book.copyWith(page: 1, favorite: true));
    final reopened = NovelStore(dir);
    final duplicate = await reopened.importBook('Different name',
      utf8.encode('\uFEFF${text.replaceAll('\n', '\r\n')}'));
    expect(duplicate.id, book.id);
    expect(duplicate.title, 'Original');
    expect(duplicate.favorite, isTrue);
    expect(duplicate.page, 1);
    expect((await reopened.readPages(duplicate)).join(), text);
    expect(await reopened.listBooks(), hasLength(1));
  });

  testWidgets('reader write failure keeps page and permits retry', (t) async {
    final attempts = <int>[];
    var fail = true;
    await t.pumpWidget(MaterialApp(home: NovelReaderPage(
      title: 'Fixture', pages: const ['First', 'Second'], initialPage: 0,
      onProgress: (page) async {
        attempts.add(page);
        if (fail) throw const FileSystemException('Fixture write failed');
      },
    )));
    await t.tap(find.byTooltip('Next page'));
    await t.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.text('First'), findsOneWidget);
    expect(find.textContaining('Fixture write failed'), findsOneWidget);
    // The failure SnackBar temporarily covers the navigation row. Wait for
    // its normal dismissal before retrying, just as a user would.
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(find.textContaining('Fixture write failed'), findsNothing);
    fail = false;
    await t.tap(find.byTooltip('Next page'));
    await t.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.text('Second'), findsOneWidget);
    expect(attempts, [1, 1]);
  });

  testWidgets('next chapter cancel and fetch failure preserve last read entry',
      (t) async {
    final source = _source();
    final book = _book(source);
    final shelf = _MemoryShelf();
    final toc = [
      OnlineChapter('first', 'First chapter', source.catalogUrl.resolve('first.txt')),
      OnlineChapter('second', 'Second chapter', source.catalogUrl.resolve('second.txt')),
    ];
    final requests = <String>[];
    var failSecond = true;
    final client = OnlineNovelClient(source, today: _today, fetch: (url) async {
      requests.add(url.path);
      if (url == toc.last.textUrl && failSecond) {
        throw const SocketException('Fixture chapter request failed');
      }
      return utf8.encode(url == toc.first.textUrl ? 'Original first' : 'Original second');
    });
    await t.pumpWidget(MaterialApp(home: OnlineChaptersPage(
      client: client, book: book, chapters: toc, shelf: shelf,
    )));
    await t.tap(find.byTooltip('Toggle online favorite'));
    await t.pumpAndSettle();
    expect(shelf.saved!.favorite, isTrue);
    Future<void> select(String name, String decision) async {
      await t.tap(find.text(name));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(find.text(decision));
      await t.pumpAndSettle();
    }
    await select('First chapter', 'Continue');
    expect(find.text('Original first'), findsOneWidget);
    await t.tap(find.byTooltip('Next chapter'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(requests, ['/fixture/first.txt']);
    expect(shelf.saved!.chapterId, 'first');
    await select('Second chapter', 'Continue');
    expect(find.textContaining('Fixture chapter request failed'), findsOneWidget);
    expect(shelf.saved!.chapterId, 'first');
    expect(shelf.saved!.favorite, isTrue);
    failSecond = false;
    await select('Second chapter', 'Continue');
    expect(find.text('Original second'), findsOneWidget);
    expect(shelf.saved!.chapterId, 'second');
    expect(shelf.saved!.page, 0);
    expect(shelf.saved!.favorite, isTrue);
    expect(requests, ['/fixture/first.txt', '/fixture/second.txt', '/fixture/second.txt']);
  });

  test('benchmark range rejected; imported index does not imply catalog access', () async {
    for (final address in ['198.18.0.1', '198.19.255.254']) {
      expect(isPublicPreviewAddress(InternetAddress(address)), isFalse);
    }
    final source = _source();
    final requests = <String>[];
    final config = utf8.encode(jsonEncode({
      'schemaVersion': 1, 'sources': [source.toJson()],
    }));
    final bytes = await fetchNovelCatalog(
      source.catalogUrl.resolve('index.json').toString(),
      consent: true, today: _today, fetch: (url) async {
        requests.add(url.path);
        return config;
      },
    );
    final imported = decodeNovelCatalog(bytes, today: _today).single;
    // Simulated DNS denial at the catalog transport boundary. This does not
    // exercise the real socket resolver or PR #18's GitHub Raw DoH fallback.
    final client = OnlineNovelClient(imported, today: _today, fetch: (url) async {
      requests.add(url.path);
      throw const SocketException('Catalog must resolve to public IPv4 addresses');
    });
    await expectLater(client.books(consent: true), throwsA(isA<SocketException>()));
    expect(requests, ['/fixture/index.json', '/fixture/books.json']);
  });
}
