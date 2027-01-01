import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/discovery.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/pages/novel/novel_detail_page.dart';

NovelSourceDescriptor source(String key) => NovelSourceDescriptor(
  key: key, name: key, version: '1.0.0',
  catalogUrl: Uri.parse('https://example.org/$key/books.json'),
  format: 'chapter-json', rightsUrl: Uri.parse('https://example.org/terms'),
  status: 'active', lastReviewed: DateTime.now().toIso8601String().substring(0, 10));

Map<String, dynamic> book(String id, String title, String author) =>
  {'id': id, 'title': title, 'author': author, 'chaptersUrl': 'toc.json'};
List<int> encode(Map<String, dynamic> data) => utf8.encode(jsonEncode(data));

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

  testWidgets('details disclose unknown metadata and require consent to load TOC',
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
        result: NovelSearchResult.chapter(a,novel),store: NovelStore(directory),client:client)));
      expect(requests, isEmpty);
      expect(find.text('Unknown status · a'),findsOneWidget);
      expect(find.text('No description provided'), findsWidgets);
      expect(find.text('No tags provided'), findsOneWidget);
      expect(find.text('Latest chapter not provided'), findsOneWidget);
      await tester.ensureVisible(find.text('Table of contents'));
      await tester.tap(find.text('Table of contents'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Load chapters'));
      await tester.tap(find.text('Load chapters'));
      // The in-progress indicator deliberately animates behind the dialog;
      // pump only its transition instead of waiting for every frame to settle.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Access online source?'), findsOneWidget);
      expect(find.textContaining(novel.chaptersUrl.toString()), findsOneWidget);
      expect(requests, isEmpty);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(requests, isEmpty);
      // Cancel must leave the expanded TOC intact and ready to retry.
      expect(find.text('Load chapters'), findsOneWidget);
      await tester.ensureVisible(find.text('Load chapters'));
      await tester.tap(find.text('Load chapters'));
      // The in-progress indicator deliberately animates behind the dialog;
      // pump only its transition instead of waiting for every frame to settle.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Access online source?'), findsOneWidget);
      expect(find.textContaining(novel.chaptersUrl.toString()), findsOneWidget);
      expect(requests, isEmpty);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(requests, [novel.chaptersUrl]);
      expect(find.text('First chapter'),findsOneWidget);
      await tester.ensureVisible(find.text('First chapter'));
      expect(directory.listSync(), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });
}
