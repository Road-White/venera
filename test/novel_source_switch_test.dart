import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/book_metadata.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/foundation/novel/source_switch.dart';
import 'package:venera/pages/novel/online_page.dart';

final today = DateTime(2027, 1, 2);
NovelSourceDescriptor source(String key, String host, {String status = 'active'}) =>
  NovelSourceDescriptor(key: key, name: key, version: '1.0.0',
    catalogUrl: Uri.https(host, '/books.json'), format: 'chapter-json',
    rightsUrl: Uri.https(host, '/terms'), status: status, lastReviewed: '2027-01-01');

OnlineNovel book(NovelSourceDescriptor source, {String? work = 'fixture:work42',
  String author = 'Fixture author'}) => OnlineNovel('book', 'Fixture title',
    author, source.catalogUrl.resolve('toc.json'),
    metadata: NovelBookMetadata(canonicalWorkId: work));

OnlineChapter chapter(NovelSourceDescriptor source, {String id = 'one',
  String title = 'First chapter'}) =>
  OnlineChapter(id, title, source.catalogUrl.resolve('chapter.txt'));

class MemoryShelf extends OnlineShelfStore {
  MemoryShelf() : super(Directory.systemTemp);
  final records = <String, OnlineShelfEntry>{};
  @override
  Future<OnlineShelfEntry> load(NovelSourceDescriptor source, OnlineNovel book) async {
    final entry = OnlineShelfEntry(sourceKey: source.key, origin: source.catalogUrl, book: book);
    return records[entry.id] ?? entry;
  }
  @override
  Future<void> save(OnlineShelfEntry entry) async { records[entry.id] = entry; }
}

void main() {
  final original = source('original', 'original.example.org');
  final alternate = source('alternate', 'alternate.example.org');

  test('cross-source identity requires canonical ID plus exact author and title', () {
    expect(matchesNovelWork(book(original), book(alternate)), isTrue);
    expect(matchesNovelWork(book(original), book(alternate, work: null)), isFalse);
    expect(matchesNovelWork(book(original), book(alternate, work: 'fixture:other')), isFalse);
    expect(matchesNovelWork(book(original), book(alternate, author: 'Different')), isFalse);
    expect(matchesNovelWork(book(original, work: null), book(alternate, work: null)), isFalse);
  });

  test('chapter match requires exact ID and title and unique result', () {
    final current = chapter(original);
    final target = chapter(alternate);
    expect(matchingNovelChapter(current, [target]), same(target));
    expect(matchingNovelChapter(current, [chapter(alternate, id: 'other')]), isNull);
    expect(matchingNovelChapter(current, [chapter(alternate, title: 'Other')]), isNull);
    expect(matchingNovelChapter(current, [target, target]), isNull);
  });

  testWidgets('reader source lookup cancellation, failure and alternate preserve original',
    (tester) async {
      final shelf = MemoryShelf();
      final a = book(original);
      final saved = (await shelf.load(original, a)).copyWith(favorite: true);
      await shelf.save(saved);
      final requests = <String>[];
      var fail = true;
      final client = OnlineNovelClient(original, today: today,
        fetch: (url) async => utf8.encode('Original synthetic chapter'));
      final other = OnlineNovelClient(alternate, today: today, fetch: (url) async {
        requests.add(url.path);
        if (fail) throw const FormatException('Synthetic failure');
        if (url.path == '/books.json') return utf8.encode(jsonEncode({
          'schemaVersion': 1, 'books': [{
            'id': 'book', 'title': 'Fixture title', 'author': 'Fixture author',
            'chaptersUrl': 'toc.json', 'canonicalWorkId': 'fixture:work42',
          }],
        }));
        if (url.path == '/toc.json') return utf8.encode(jsonEncode({
          'schemaVersion': 1, 'chapters': [{
            'id': 'one', 'title': 'First chapter', 'textUrl': 'chapter.txt',
          }],
        }));
        return utf8.encode('Alternate synthetic chapter');
      });
      await tester.pumpWidget(MaterialApp(home: OnlineChaptersPage(
        client: client, book: a, chapters: [chapter(original)], shelf: shelf, entry: saved,
        loadSources: () async => [original, alternate, source('disabled', 'disabled.example.org', status: 'disabled')],
        createClient: (_) => other,
      )));
      // The consent modal overlays the intentionally indeterminate busy bar
      // in OnlineChaptersPage. Advance the modal transition, not every active
      // animation; waiting for global idle here can never complete.
      Future<void> showConsent() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        // A target route can schedule its consent prompt in a post-frame
        // callback. Advance that second transition as well.
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('Access online source?').hitTestable(), findsOneWidget);
        expect(find.text('Continue').hitTestable(), findsOneWidget);
      }
      await tester.tap(find.text('First chapter'));
      await showConsent();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Original synthetic chapter'), findsOneWidget);

      Future<void> choose() async {
        await tester.tap(find.text('Choose source'));
        await tester.pumpAndSettle();
        expect(find.textContaining('disabled.example.org'), findsNothing);
        await tester.tap(find.textContaining('alternate.example.org'));
        await showConsent();
      }
      await choose();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(requests, isEmpty);
      expect(find.text('Original synthetic chapter'), findsOneWidget);

      await choose();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(requests, ['/books.json']);
      expect(find.text('Original synthetic chapter'), findsOneWidget);
      expect(shelf.records[saved.id]!.favorite, isTrue);
      expect(shelf.records[saved.id]!.chapterId, 'one');
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      fail = false;
      await choose();
      // Catalog and TOC each require their own authorization. The target
      // chapter prompt is shown after a new route's entry animation.
      await tester.tap(find.text('Continue'));
      await showConsent();
      expect(requests, ['/books.json', '/books.json']);
      await tester.tap(find.text('Continue'));
      await showConsent();
      expect(requests, ['/books.json', '/books.json', '/toc.json']);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Alternate synthetic chapter'), findsOneWidget);
      expect(requests, ['/books.json', '/books.json', '/toc.json', '/chapter.txt']);
      expect(shelf.records.length, 2);
      expect(shelf.records[saved.id]!.favorite, isTrue);
      expect(shelf.records[saved.id]!.chapterId, 'one');
      expect(shelf.records[saved.id]!.page, 0);
      expect(tester.takeException(), isNull);
    });
}
