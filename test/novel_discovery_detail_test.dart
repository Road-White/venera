import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/discovery.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/foundation/novel/source_switch.dart';
import 'package:venera/pages/novel/online_page.dart';
import 'package:venera/pages/novel/novel_detail_page.dart';

NovelSourceDescriptor source(String key) => NovelSourceDescriptor(
  key: key, name: key, version: '1.0.0',
  catalogUrl: Uri.parse('https://example.org/$key/books.json'),
  format: 'chapter-json', rightsUrl: Uri.parse('https://example.org/terms'),
  status: 'active', lastReviewed: DateTime.now().toIso8601String().substring(0, 10));

Map<String, dynamic> book(String id, String title, String author) =>
  {'id': id, 'title': title, 'author': author, 'chaptersUrl': 'toc.json'};
List<int> encode(Map<String, dynamic> data) => utf8.encode(jsonEncode(data));

class GrantFixture extends NovelCatalogStore {
  GrantFixture(this.sources) : super(Directory.systemTemp);
  final List<NovelSourceDescriptor> sources;
  String revision = 'read:test';
  @override
  Future<NovelAccess> access() async => NovelAccess(sources, {
    for (final s in sources) NovelAccess.fingerprint(s): revision,
  });
}

class ShelfFixture extends OnlineShelfStore {
  ShelfFixture(this.entry) : super(Directory.systemTemp);
  OnlineShelfEntry entry;
  int writes = 0;
  @override
  Future<OnlineShelfEntry> loadExact(NovelSourceDescriptor source, OnlineNovel book) async => entry;
  @override
  Future<void> save(OnlineShelfEntry value) async {
    entry = value;
    writes++;
  }
}

void main() {
  test('metadata and ordered feed IDs are optional and bounded', () {
    final base = source('a').catalogUrl;
    final data = {'schemaVersion': 1, 'books': [
      {...book('1','星河','甲'), 'description': '原创测试简介', 'tags': ['科幻'],
        'latestChapter': '第三章', 'status': 'completed',
        'canonicalWorkId': 'fixture:work1', 'coverUrl': 'https://elsewhere.example/img'},
      book('2','星河前传','乙'),
    ], 'recommendations': ['2','1'], 'rankings': ['1'], 'updates': ['2']};
    final catalog = decodeOnlineCatalog(encode(data), base);
    expect(catalog.recommendations.map((book) => book.id), ['2','1']);
    expect(catalog.rankings.single.id, '1');
    expect(catalog.updates.single.id, '2');
    expect(catalog.books.first.metadata.description, '原创测试简介');
    expect(catalog.books.first.metadata.coverUrl, isNull);
    expect(catalog.books.first.canonicalWorkId, 'fixture:work1');
    expect(catalog.books.last.metadata.status, isNull);
    expect(() => decodeOnlineCatalog(encode({...data,'rankings':['unknown']}), base),
      throwsFormatException);
  });

  test('rank exact, prefix and author with stable separate source identity', () {
    final a = source('a'), b = source('b');
    NovelSearchResult result(NovelSourceDescriptor source, String title, String author, String id) =>
      NovelSearchResult.chapter(source, OnlineNovel(id, title, author, source.catalogUrl));
    final list = [result(b,'星河','乙','1'), result(a,'星河前传','丙','2'),
      result(a,'星河','甲','1'), result(a,'月亮','星河','3'), result(a,'无关','丁','4')];
    final ranked = rankNovelResults(list, '　星河　');
    expect(ranked.map((r) => r.title), ['星河','星河','星河前传','月亮']);
    expect(rankNovelResults(list.reversed, '星河').map((r) => r.authors.single),
      ranked.map((r) => r.authors.single));
    expect(rankNovelResults([result(a,'ＡＢＣ','甲','5')], 'abc').single.title, 'ＡＢＣ');
  });

  test('existing shelf metadata round trips with progress and canonical ID', () async {
    final directory = await Directory.systemTemp.createTemp('detail-fixture');
    addTearDown(() => directory.delete(recursive: true));
    final a = source('a');
    final novel = decodeOnlineBooks(encode({'schemaVersion':1,'books':[
      {...book('1','星河','甲'),'canonicalWorkId':'fixture:work1','status':'ongoing'}
    ]}), a.catalogUrl).single;
    final shelf = OnlineShelfStore(directory);
    final entry = await shelf.load(a, novel);
    await shelf.save(entry.copyWith(chapterId: 'c1',page: 2,favorite: true));
    final reloaded = (await shelf.list()).single;
    expect(reloaded.book.canonicalWorkId,'fixture:work1');
    expect(reloaded.page,2);
    expect(reloaded.favorite,isTrue);
  });

  testWidgets('details load one TOC, disclose unknown fields and never prefetch text',
    (tester) async {
      // Widget tests run in fake async; do not await platform filesystem work
      // inside that zone before the widget is even mounted.
      final directory = Directory.systemTemp.createTempSync('detail-widget');
      addTearDown(() => directory.deleteSync(recursive: true));
      final a = source('a');
      final novel = OnlineNovel('1','星河','甲',a.catalogUrl.resolve('toc.json'));
      final requests = <Uri>[];
      final client = OnlineNovelClient(a,fetch: (url) async {
        requests.add(url);
        return encode({'schemaVersion':1,'chapters':[
          {'id':'c1','title':'First chapter','textUrl':'chapter.txt'}]});
      });
      await tester.pumpWidget(MaterialApp(home: NovelDetailPage(
        result: NovelSearchResult.chapter(a,novel),store: NovelStore(directory),client:client,catalog:GrantFixture([a]))));
      await tester.pumpAndSettle();
      expect(requests, [novel.chaptersUrl]);
      expect(find.text('Unknown status · a'),findsOneWidget);
      expect(find.text('No description provided'), findsWidgets);
      expect(find.text('No tags provided'), findsOneWidget);
      expect(find.text('Latest chapter not provided'), findsOneWidget);
      await tester.ensureVisible(find.text('Table of contents'));
      await tester.tap(find.text('Table of contents'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(requests, [novel.chaptersUrl]);
      expect(find.text('First chapter'),findsOneWidget);
      await tester.ensureVisible(find.text('First chapter'));
      expect(directory.listSync(), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });

  test('reading grants require opt-in and retain only the same revision across restart', () async {
    final dir = await Directory.systemTemp.createTemp('reading-grant-');
    addTearDown(() => dir.delete(recursive: true));
    final catalog = NovelCatalogStore(dir);
    final a = source('a');
    final b = source('b');
    final data = encode({'schemaVersion': 1, 'sources': [a.toJson(), b.toJson()]});
    await catalog.replace(data);
    await catalog.setEnabled(a, true);
    expect((await catalog.access()).allows(a), isTrue);
    await expectLater(ReadingGrant.open(catalog, a), throwsA(isA<ReadingAccessRequired>()));
    await catalog.setEnabled(a, true, reading: true);
    final grant = await ReadingGrant.open(NovelCatalogStore(dir), a);
    await grant.check(a);
    await expectLater(grant.check(b), throwsA(isA<ReadingAccessRequired>()));
    await catalog.setEnabled(a, false);
    await catalog.setEnabled(a, true, reading: true);
    var calls = 0;
    await expectLater(grant.request(a, () => true, () async => ++calls),
      throwsA(isA<ReadingAccessRequired>()));
    expect(calls, 0);
    final fresh = await ReadingGrant.open(catalog, a);
    await catalog.remove(a);
    await catalog.replace(data);
    await expectLater(fresh.check(a), throwsA(isA<ReadingAccessRequired>()));
    await catalog.setEnabled(a, true, reading: true);
    await File('${catalog.file.parent.path}/access-v1.json').writeAsString('{');
    await expectLater(ReadingGrant.open(catalog, a), throwsA(isA<ReadingAccessRequired>()));
  });

  test('default uses catalog order then exact saved edition, never a title alone', () async {
    final dir = await Directory.systemTemp.createTemp('reading-order-');
    addTearDown(() => dir.delete(recursive: true));
    final shelf = OnlineShelfStore(dir);
    final a = source('a'), b = source('b'), c = source('c');
    NovelSearchResult edition(NovelSourceDescriptor s, String work) =>
      NovelSearchResult.chapter(s, decodeOnlineBooks(encode({'schemaVersion':1,'books':[
        {...book('1','星河','甲'),'canonicalWorkId':work}
      ]}), s.catalogUrl).single);
    final first = edition(a, 'fixture:work1'), second = edition(b, 'fixture:work1');
    final wrong = edition(c, 'fixture:other');
    final access = await GrantFixture([c, a, b]).access();
    final results = [wrong, second, first];
    expect(await preferredEdition(second, results, access, shelf), same(first));
    expect(await preferredEdition(second, [wrong, second], access, shelf), same(second));
    final entry = await shelf.load(b, second.book!);
    await shelf.save(entry.copyWith(chapterId: 'two', page: 1));
    expect(await preferredEdition(first, results, access, shelf), same(second));
    expect(await preferredEdition(first, [first], access, shelf), same(first));
    expect((await shelf.list()).single.page, 1);
    await expectLater(shelf.loadExact(b, OnlineNovel('1','Other','甲', second.book!.chaptersUrl)),
      throwsFormatException);
  });

  testWidgets('metadata grant stays offline and a revoked in-flight TOC is discarded', (tester) async {
    final a = source('a');
    final catalog = GrantFixture([a])..revision = 'metadata';
    final novel = OnlineNovel('1','星河','甲',a.catalogUrl.resolve('toc.json'));
    final pending = Completer<List<int>>();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: NovelDetailPage(
      result: NovelSearchResult.chapter(a, novel), store: NovelStore(Directory.systemTemp),
      catalog: catalog, client: OnlineNovelClient(a, fetch: (_) { calls++; return pending.future; }))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enable reading'), findsOneWidget);
    expect(calls, 0);
    catalog.revision = 'read:accepted';
    await tester.tap(find.text('Table of contents'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Retry chapters'));
    await tester.tap(find.text('Retry chapters'));
    await tester.pump();
    expect(calls, 1);
    catalog.revision = 'metadata';
    pending.complete(encode({'schemaVersion':1,'chapters':[
      {'id':'c1','title':'Late chapter','textUrl':'chapter.txt'}]}));
    await tester.pumpAndSettle();
    expect(find.text('Late chapter'), findsNothing);
    expect(find.textContaining('Enable reading'), findsOneWidget);
  });

  testWidgets('OPDS detail does not invent a TOC or import before a granted action', (tester) async {
    final a = NovelSourceDescriptor(key: 'opds', name: 'OPDS', version: '1.0.0',
      catalogUrl: Uri.parse('https://example.org/books.json'), format: 'opds2',
      rightsUrl: source('a').rightsUrl, status: 'active', lastReviewed: source('a').lastReviewed);
    final catalog = GrantFixture([a])..revision = 'metadata';
    final dir = Directory.systemTemp.createTempSync('opds-detail-');
    addTearDown(() => dir.deleteSync(recursive: true));
    await tester.pumpWidget(MaterialApp(home: NovelDetailPage(
      result: NovelSearchResult.opds(a, OpdsPublication('Fixture', const ['Author'],
        openTextUrl: a.catalogUrl.resolve('book.txt'))),
      store: NovelStore(dir), catalog: catalog)));
    await tester.pumpAndSettle();
    expect(find.text('Table of contents'), findsNothing);
    expect(find.textContaining('No chapter list'), findsOneWidget);
    expect(find.textContaining('Enable reading'), findsNothing);
    await tester.tap(find.text('Start reading'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enable reading'), findsOneWidget);
    expect(dir.listSync(), isEmpty);
  });

  for (final missing in [false, true]) {
    testWidgets('shelf action validates edition and exact saved chapter (missing: $missing)', (tester) async {
      final a = source('a');
      final grant = await ReadingGrant.open(GrantFixture([a]), a);
      final novel = OnlineNovel('1','星河','甲',a.catalogUrl.resolve('toc.json'));
      final shelf = ShelfFixture(OnlineShelfEntry(sourceKey: a.key, origin: a.catalogUrl,
        book: novel, chapterId: 'two', page: 1, favorite: true));
      final paths = <String>[];
      final client = OnlineNovelClient(a, fetch: (url) async {
        paths.add(url.path);
        if (url == a.catalogUrl) return encode({'schemaVersion':1,'books':[book('1','星河','甲')]});
        if (url == novel.chaptersUrl) {
          return encode({'schemaVersion':1,'chapters':[
          {'id':'one','title':'First','textUrl':'one.txt'},
          if (!missing) {'id':'two','title':'Second','textUrl':'two.txt'},
          ]});
        }
        return utf8.encode('${"x" * 1800}Saved page');
      });
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (ctx) =>
        TextButton(onPressed: () => openOnlineBook(ctx, client, novel, shelf: shelf,
          grant: grant, resume: true), child: const Text('Open saved'))))));
      await tester.tap(find.text('Open saved'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(paths, ['/a/books.json', '/a/toc.json', if (!missing) '/a/two.txt']);
      expect(shelf.writes, missing ? 0 : 1);
      expect(shelf.entry.page, 1);
      expect(shelf.entry.favorite, isTrue);
      if (missing) {
        expect(find.textContaining('Saved chapter missing'), findsOneWidget);
      } else {
        expect(find.text('2 / 2'), findsOneWidget);
        expect(find.text('Saved page'), findsOneWidget);
      }
    });
  }
}
