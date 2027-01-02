import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/pages/novel/catalog_page.dart';
import 'package:venera/pages/novel/online_page.dart';

final date = DateTime.now();
NovelSourceDescriptor source({String status = 'active', String? reviewed}) => NovelSourceDescriptor(
  key: 'fixture', name: 'Original fiction', version: '1.0.0',
  catalogUrl: Uri.parse('https://example.org/books.json'), format: 'chapter-json',
  rightsUrl: Uri.parse('https://example.org/terms'), status: status,
  lastReviewed: reviewed ?? date.toIso8601String().substring(0, 10),
);
List<int> config(NovelSourceDescriptor entry) => utf8.encode(jsonEncode({
  'schemaVersion': 1, 'sources': [entry.toJson()],
}));
List<int> books([String link = 'toc.json']) => utf8.encode(jsonEncode({
  'schemaVersion': 1,
  'books': [{'id': 'book1', 'title': 'Window at Dawn', 'author': 'Test Author', 'chaptersUrl': link}],
}));
List<int> chapters([String link = 'chapter1.txt']) => utf8.encode(jsonEncode({
  'schemaVersion': 1,
  'chapters': [{'id': 'c1', 'title': 'Chapter One', 'textUrl': link},
    {'id': 'c2', 'title': 'Chapter Two', 'textUrl': 'chapter2.txt'}],
}));

class MemoryCatalog extends NovelCatalogStore {
  MemoryCatalog(): super(Directory.systemTemp);
  List<NovelSourceDescriptor> entries = [];
  @override
  Future<List<NovelSourceDescriptor>> load({DateTime? today}) async => entries;
  @override
  Future<NovelAccess> access() async => NovelAccess(await load(), const {});
  @override
  Future<void> replace(List<int> bytes, {DateTime? today}) async {
    entries = decodeNovelCatalog(bytes, today: today ?? date);
  }
}

void main() {
  test('URL source fetch is explicit, strict and does not load novels', () async {
    var calls = 0;
    Future<List<int>> fetch(Uri url) async {
      calls++;
      expect(url.toString(), 'https://example.org/index.json');
      return config(source());
    }
    await expectLater(fetchNovelCatalog('https://example.org/index.json',
      consent: false, fetch: fetch), throwsFormatException);
    for (final bad in ['http://example.org/i', 'https://127.0.0.1/i',
      'https://example.org/i?secret=1', 'https://u@example.org/i']) {
      await expectLater(fetchNovelCatalog(bad, consent: true, fetch: fetch),
        throwsFormatException);
    }
    expect(calls, 0);
    final bytes = await fetchNovelCatalog('https://example.org/index.json',
      consent: true, fetch: fetch, today: date);
    expect(decodeNovelCatalog(bytes, today: date).single.format, 'chapter-json');
    expect(calls, 1);
  });

  test('one book catalog, one chapter list, only selected chapter fetched', () async {
    final urls = <String>[];
    final client = OnlineNovelClient(source(), today: date, fetch: (url) async {
      urls.add(url.path);
      switch (url.path) {
        case '/books.json': return books();
        case '/toc.json': return chapters();
        case '/chapter1.txt': return utf8.encode(List.filled(200, 'Original page. ').join());
        default: throw StateError('Unexpected request');
      }
    });
    await expectLater(client.books(consent: false), throwsFormatException);
    final book = (await client.books(consent: true)).single;
    final toc = await client.chapters(book, consent: true);
    expect(urls, ['/books.json', '/toc.json']);
    final pages = await client.readChapter(toc.first, consent: true);
    expect(pages.length, greaterThan(1));
    expect(pages.join(), 'Original page. ' * 200);
    expect(urls, ['/books.json', '/toc.json', '/chapter1.txt']);
  });

  test('reject cross-origin, unsafe links, disabled or stale sources, oversize text', () async {
    for (final bad in ['https://evil.example/toc', 'http://example.org/toc',
      'toc.json?key=secret', 'toc.json#x', '//evil.example/toc']) {
      expect(() => decodeOnlineBooks(books(bad), source().catalogUrl), throwsFormatException);
      expect(() => decodeOnlineChapters(chapters(bad), source().catalogUrl), throwsFormatException);
    }
    for (final c in [OnlineNovelClient(source(status: 'disabled'), today: date,
      fetch: (_) async => throw StateError('unexpected fetch')),
      OnlineNovelClient(source(), today: date.add(const Duration(days: 91)),
      fetch: (_) async => throw StateError('unexpected fetch'))]) {
      await expectLater(c.books(consent: true), throwsFormatException);
    }
    final client = OnlineNovelClient(source(), today: date,
      fetch: (_) async => List.filled(maxOnlineChapter + 1, 65));
    await expectLater(client.readChapter(OnlineChapter('c', 'Chapter',
      Uri.parse('https://example.org/c.txt')), consent: true), throwsFormatException);
  });

  testWidgets('URL import cancellation preserves catalog; explicit replacement saves', (tester) async {
    final store = MemoryCatalog();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: NovelCatalogPage(store: store,
      urlLoader: (_) async { calls++; return config(source()); })));
    await tester.pumpAndSettle();
    final button = find.byTooltip('Import source URL');
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'https://example.org/index.json');
    await tester.tap(find.text('Fetch configuration'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // confirmation stays busy behind dialog
    expect(calls, 1);
    expect(find.text('Replace source catalog?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await store.load(today: date), isEmpty);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'https://example.org/index.json');
    await tester.tap(find.text('Fetch configuration'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // confirmation stays busy behind dialog
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();
    expect((await store.load(today: date)).single.key, 'fixture');
  });

  testWidgets('URL failure remains visible and existing config survives', (tester) async {
    final store = MemoryCatalog()..entries = [source()];
    await tester.pumpWidget(MaterialApp(home: NovelCatalogPage(store: store,
      urlLoader: (_) async => throw const FormatException('Synthetic fetch failure'))));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Import source URL'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'https://example.org/index.json');
    await tester.tap(find.text('Fetch configuration'));
    await tester.pumpAndSettle();
    expect(find.text('Source import failed'), findsOneWidget);
    expect(find.textContaining('Synthetic fetch failure'), findsOneWidget);
    expect(store.entries.single.key, 'fixture');
    await tester.tap(find.byTooltip('Import source URL'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'https://example.org/index.json');
  });

  test('online shelf stores metadata and page, validates changed source', () async {
    final dir = await Directory.systemTemp.createTemp('online-shelf-test');
    addTearDown(() => dir.delete(recursive: true));
    final shelf = OnlineShelfStore(dir);
    final book = decodeOnlineBooks(books(), source().catalogUrl).single;
    final initial = await shelf.load(source(), book);
    expect(initial.chapterId, isNull);
    await shelf.save(initial.copyWith(chapterId: 'c1', page: 4, favorite: true));
    final reopened = OnlineShelfStore(dir);
    final entry = (await reopened.list()).single;
    expect(entry.page, 4);
    expect(entry.chapterId, 'c1');
    expect(entry.favorite, isTrue);
    expect(entry.resolveSource([source()], today: date).key, 'fixture');
    expect(() => entry.resolveSource([source(status: 'disabled')], today: date), throwsFormatException);
    expect(() => entry.resolveSource([source(reviewed: '2000-01-01')], today: date),
      throwsFormatException);
    final copy = await reopened.load(source(), book);
    expect(copy.page, 4);
    expect((await reopened.directory.list().toList()).length, 1);
    expect(await reopened.directory.list().every((entity) => entity.path.endsWith('.json')), isTrue);
  });

  testWidgets('themed navigation fits narrow light and dark layouts', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final brightness in [Brightness.light, Brightness.dark]) {
      final theme = ThemeData(brightness: brightness, useMaterial3: true);
      await tester.pumpWidget(MaterialApp(theme: theme, home: OnlineNovelPage(
        client: OnlineNovelClient(source(), today: date))));
      await tester.pumpAndSettle();
      expect(find.text('Original fiction'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.decoration?.fillColor, theme.colorScheme.surfaceContainer);
    }
  });

  testWidgets('online title search and chapter reading without local import', (tester) async {
    final urls = <String>[];
    final client = OnlineNovelClient(source(), today: date, fetch: (url) async {
      urls.add(url.path);
      switch (url.path) {
        case '/books.json': return books();
        case '/toc.json': return chapters();
        case '/chapter1.txt': return utf8.encode('The dawn arrived.');
        case '/chapter2.txt': return utf8.encode('The river glowed.');
        default: throw StateError('Unexpected fetch');
      }
    });
    await tester.pumpWidget(MaterialApp(home: OnlineNovelPage(client: client)));
    expect(urls, isEmpty);
    await tester.tap(find.text('Load online catalog'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(urls, isEmpty);
    await tester.tap(find.text('Load online catalog'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'not found');
    await tester.pumpAndSettle();
    expect(find.text('Window at Dawn'), findsNothing);
    await tester.enterText(find.byType(TextField), 'Test Author');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Window at Dawn'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Chapter Two'), findsOneWidget);
    expect(urls, ['/books.json', '/toc.json']);
    await tester.tap(find.text('Chapter One'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('The dawn arrived.'), findsOneWidget);
    expect(urls, ['/books.json', '/toc.json', '/chapter1.txt']);
    await tester.tap(find.byTooltip('Next chapter'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Access online source?'), findsOneWidget);
    expect(urls, ['/books.json', '/toc.json', '/chapter1.txt']);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('The river glowed.'), findsOneWidget);
    expect(urls, ['/books.json', '/toc.json', '/chapter1.txt', '/chapter2.txt']);
  });
}
