import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/discovery.dart';
import 'package:venera/foundation/novel/novel_search_service.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
import 'package:venera/foundation/novel/opds_shelf.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/pages/novel/novel_detail_page.dart';
import 'package:venera/pages/novel/novel_home_page.dart';

NovelSourceDescriptor source(
  String key, {
  String format = 'chapter-json',
  String path = 'books',
}) => NovelSourceDescriptor(
  key: key,
  name: key,
  version: '1.0.0',
  catalogUrl: Uri.parse('https://example.org/$path.json'),
  format: format,
  rightsUrl: Uri.parse('https://example.org/rights'),
  status: 'active',
  lastReviewed: DateTime.now().toIso8601String().substring(0, 10),
);

class FixtureCatalog extends NovelCatalogStore {
  FixtureCatalog(super.novelDirectory, this.item, {this.read = false});
  final NovelSourceDescriptor item;
  bool read;
  @override
  Future<NovelAccess> access() async => NovelAccess(
    [item],
    {NovelAccess.fingerprint(item): read ? 'read:fixture' : 'metadata'},
  );
}

Future<void> waitFor(WidgetTester t, String label) async {
  for (var i = 0; i < 80; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 15));
    await t.pump(const Duration(milliseconds: 50));
    if (find.text(label).evaluate().isNotEmpty) break;
  }
  await t.pump(const Duration(milliseconds: 400));
  expect(find.text(label), findsOneWidget);
}

void main() {
  late Directory dir;
  late OnlineShelfStore shelf;
  late NovelStore store;
  final a = source('first');
  final book = OnlineNovel(
    'one',
    'Synthetic title',
    'Writer',
    Uri.parse('https://example.org/toc.json'),
  );
  setUp(() {
    dir = Directory.systemTemp.createTempSync('detail-test-');
    shelf = OnlineShelfStore(dir);
    store = NovelStore(dir);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'exact persistent existence and serialized add preserve favorite and page',
    () async {
      final initial = await shelf.loadExact(a, book);
      expect(await shelf.lookupExact(a, book), isNull);
      final other = OnlineShelfStore(dir);
      await Future.wait([
        shelf.ensureAdded(a, book),
        other.save(initial.copyWith(page: 5, favorite: true, chapterId: 'two')),
        shelf.ensureAdded(a, book),
      ]);
      final saved = (await other.lookupExact(a, book))!;
      expect(saved.favorite, isTrue);
      expect(saved.page, 5);
      expect(saved.chapterId, 'two');
      expect(await shelf.lookupExact(source('second'), book), isNull);
      expect(
        await shelf.lookupExact(source('first', path: 'updated'), book),
        isNull,
      );
      final file = File('${shelf.directory.path}/${saved.id}.json');
      final before = await file.stat();
      await other.ensureAdded(a, book);
      expect((await file.stat()).modified, before.modified);
      await expectLater(
        other.ensureAdded(
          a,
          OnlineNovel('one', 'Changed', 'Writer', book.chaptersUrl),
        ),
        throwsFormatException,
      );
      await file.writeAsString('{');
      await expectLater(other.ensureAdded(a, book), throwsA(anything));
      expect(await file.readAsString(), '{');
      await file.delete();
      await Directory(file.path).create();
      await expectLater(other.ensureAdded(a, book), throwsFormatException);
    },
  );

  final opds = source('catalog', format: 'opds2');
  final pub = OpdsPublication('Same title', const [
    'Writer',
  ], openTextUrl: Uri.parse('https://example.org/book.txt'));
  Future<File> interrupted() async {
    // Capture the actual on-disk reservation before any fetch, then replay
    // that exact crash image after the first store has gone out of scope.
    final file = File('${dir.path}/opds-links/index.json');
    late String image;
    await expectLater(
      OpdsShelf(store).obtain(opds, pub, () async {
        image = await file.readAsString();
        throw StateError('simulated interruption');
      }),
      throwsStateError,
    );
    await file.writeAsString(image, flush: true);
    return file;
  }

  test('active import cannot be taken over, even by another store', () async {
    final started = Completer<void>();
    final finish = Completer<NovelBook>();
    final pending = OpdsShelf(store).obtain(opds, pub, () {
      started.complete();
      return finish.future;
    });
    await started.future;
    final other = OpdsShelf(NovelStore(dir));
    await expectLater(other.lookup(opds, pub), throwsFormatException);
    for (final retry in [true, false]) {
      await expectLater(
        other.obtain(
          opds,
          pub,
          () async => fail('duplicate'),
          retryInterrupted: retry,
        ),
        throwsFormatException,
      );
    }
    finish.complete(await store.importBook(pub.title, utf8.encode('original')));
    final saved = await pending;
    expect(
      (await other.obtain(
        opds,
        pub,
        () async => fail('duplicate'),
        retryInterrupted: true,
      )).book.id,
      saved.book.id,
    );
  });

  test(
    'recovery isolates exact link, keeps progress, fails closed on errors and corruption',
    () async {
      final other = OpdsPublication(
        pub.title,
        pub.authors,
        openTextUrl: Uri.parse('https://example.org/different.txt'),
      );
      final links = OpdsShelf(store);
      final local = (await links.obtain(
        opds,
        other,
        () => store.importBook(pub.title, utf8.encode('x' * 2100)),
      )).book;
      await store.save(local.copyWith(page: 1, favorite: true));
      final file = await interrupted();
      final image = await file.readAsString();
      await expectLater(
        links.obtain(
          source('other', format: 'opds2'),
          pub,
          () async => fail('wrong source'),
          retryInterrupted: true,
        ),
        throwsFormatException,
      );
      await expectLater(
        links.obtain(
          opds,
          pub,
          () async => throw StateError('offline'),
          retryInterrupted: true,
        ),
        throwsStateError,
      );
      expect(await file.readAsString(), image);
      final saved = await links.obtain(
        opds,
        pub,
        () => store.importBook(pub.title, utf8.encode('x' * 2100)),
        retryInterrupted: true,
      );
      expect(saved.book.page, 1);
      expect(saved.book.favorite, isTrue);
      expect((await links.lookup(opds, other))!.id, local.id);
      await file.writeAsString('{');
      await expectLater(
        links.obtain(
          opds,
          pub,
          () async => fail('invalid'),
          retryInterrupted: true,
        ),
        throwsFormatException,
      );
      expect(await file.readAsString(), '{');
    },
  );

  for (final revoke in [false, true]) {
    testWidgets(
      'cold interrupted import requires confirmation (revoked: $revoke)',
      (t) async {
        await t.runAsync(() async {
          final file = await interrupted();
          final before = await file.readAsString();
          final reopened = NovelStore(dir);
          final catalog = FixtureCatalog(dir, opds, read: true);
          var calls = 0;
          expect(await reopened.listBooks(), isEmpty);
          await t.pumpWidget(
            MaterialApp(
              home: NovelDetailPage(
                result: NovelSearchResult.opds(opds, pub),
                store: reopened,
                catalog: catalog,
                opdsFetch: (url) async {
                  expect(url, pub.openTextUrl);
                  calls++;
                  return utf8.encode('new synthetic book');
                },
              ),
            ),
          );
          const retry = 'Interrupted import · Check Bookshelf or retry';
          await waitFor(t, retry);
          await t.tap(find.text(retry));
          await waitFor(t, 'Retry once');
          await t.tap(find.text('Cancel'));
          await t.pumpAndSettle();
          expect(calls, 0);
          expect(await file.readAsString(), before);
          await t.tap(find.text(retry));
          await waitFor(t, 'Retry once');
          if (revoke) catalog.read = false;
          await t.tap(find.text('Retry once'));
          if (revoke) {
            await waitFor(t, 'Enable reading in Source management.');
            expect(calls, 0);
            expect(await file.readAsString(), before);
            expect(await reopened.listBooks(), isEmpty);
          } else {
            await waitFor(t, 'Added to bookshelf');
            expect(calls, 1);
            expect(
              (await OpdsShelf(reopened).lookup(opds, pub))!.id,
              (await reopened.listBooks()).single.id,
            );
          }
        });
      },
    );
  }

  test(
    'OPDS association uses the exact link, verifies content and preserves progress',
    () async {
      final links = OpdsShelf(store);
      var calls = 0;
      Future<NovelBook> acquire() => importOpdsText(
        opds,
        pub,
        store,
        consent: true,
        fetch: (_) async {
          calls++;
          return utf8.encode('a' * 2100);
        },
      );
      expect(await links.lookup(opds, pub), isNull);
      final local = (await links.obtain(opds, pub, acquire)).book;
      await store.save(local.copyWith(page: 1, favorite: true));
      final reopened = OpdsShelf(NovelStore(dir));
      final saved = (await reopened.obtain(opds, pub, acquire)).book;
      expect(saved.favorite, isTrue);
      expect(saved.page, 1);
      expect(calls, 1);
      expect(
        await reopened.lookup(source('different', format: 'opds2'), pub),
        isNull,
      );
      expect(
        await reopened.lookup(
          source('catalog', format: 'opds2', path: 'new'),
          pub,
        ),
        isNull,
      );
      expect(
        await reopened.lookup(
          opds,
          OpdsPublication(
            pub.title,
            pub.authors,
            openTextUrl: Uri.parse('https://example.org/other.txt'),
          ),
        ),
        isNull,
      );
      expect(await store.listBooks(), hasLength(1));
      await File('${dir.path}/${saved.id}.txt').writeAsString('wrong');
      await expectLater(
        reopened.obtain(opds, pub, acquire),
        throwsFormatException,
      );
      await File('${dir.path}/opds-links/index.json').writeAsString('{');
      await expectLater(
        reopened.obtain(opds, pub, acquire),
        throwsFormatException,
      );
      expect(calls, 1);
    },
  );

  test(
    'failed OPDS link commit preserves imported book and prevents refetch',
    () async {
      final links = OpdsShelf(store);
      var calls = 0;
      Future<NovelBook> acquire() async {
        calls++;
        final local = await store.importBook('Book', utf8.encode('Text'));
        await File('${dir.path}/opds-links/index.json').writeAsString('{');
        return local;
      }

      final result = await links.obtain(opds, pub, acquire);
      expect(result.linked, isFalse);
      expect((await store.listBooks()).single.id, result.book.id);
      await expectLater(
        links.obtain(opds, pub, acquire),
        throwsFormatException,
      );
      expect(calls, 1);
    },
  );

  for (final search in [false, true]) {
    testWidgets(
      'full route, local return and reduced motion (search: $search)',
      (t) async {
        t.view.physicalSize = const Size(320, 720);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        await t.runAsync(() async {
          final catalog = FixtureCatalog(dir, a);
          final service = NovelDiscoveryService(
            booksLoader: (_) async => [book],
          );
          await t.pumpWidget(
            MaterialApp(
              theme: search ? ThemeData.dark() : ThemeData.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(disableAnimations: search),
                child: child!,
              ),
              home: NovelHomePage(
                store: store,
                catalog: catalog,
                service: service,
              ),
            ),
          );
          await waitFor(t, book.title);
          if (search) {
            await t.tap(find.text('Title, author or keyword'));
            await t.pumpAndSettle();
            expect(find.byType(NovelSearchPage), findsOneWidget);
            await t.enterText(find.byType(TextField), 'Synthetic');
            await t.testTextInput.receiveAction(TextInputAction.search);
            await waitFor(t, book.title);
          }
          await t.tap(find.text(book.title));
          await t.pump();
          await t.pump(const Duration(milliseconds: 80));
          final detail = find.byType(NovelDetailPage);
          expect(t.getSize(detail), const Size(320, 720));
          expect(
            t.getTopLeft(detail).dy,
            search ? equals(0) : inExclusiveRange(0, 720),
          );
          await waitFor(t, 'Book details');
          expect(t.getTopLeft(detail), Offset.zero);
          await t.pageBack();
          await t.pumpAndSettle();
          expect(find.byType(NovelDetailPage), findsNothing);
          expect(
            find.byType(NovelSearchPage),
            search ? findsOneWidget : findsNothing,
          );
        });
      },
    );
  }

  testWidgets('failed add retries after a blocked shelf path is repaired', (
    t,
  ) async {
    await t.runAsync(() async {
      await t.pumpWidget(
        MaterialApp(
          home: NovelDetailPage(
            result: NovelSearchResult.chapter(a, book),
            store: store,
            catalog: FixtureCatalog(dir, a, read: true),
            client: OnlineNovelClient(
              a,
              fetch: (_) async =>
                  utf8.encode('{"schemaVersion":1,"chapters":[]}'),
            ),
          ),
        ),
      );
      await waitFor(t, 'Add to bookshelf');
      final blocker = await File(shelf.directory.path).writeAsString('keep');
      await t.tap(find.text('Add to bookshelf'));
      await waitFor(t, 'Could not add to bookshelf. Please retry.');
      expect(await blocker.readAsString(), 'keep');
      await blocker.delete();
      await t.tap(find.text('Add to bookshelf'));
      await waitFor(t, 'Added to bookshelf');
      expect(await shelf.list(), hasLength(1));
    });
  });

  testWidgets(
    'OPDS detail reopens verified local content without a second download',
    (t) async {
      await t.runAsync(() async {
        await OpdsShelf(store).obtain(
          opds,
          pub,
          () => store.importBook('Fixture', utf8.encode('Local original')),
        );
        await t.pumpWidget(
          MaterialApp(
            home: NovelDetailPage(
              result: NovelSearchResult.opds(opds, pub),
              store: store,
              catalog: FixtureCatalog(dir, opds, read: true),
            ),
          ),
        );
        await waitFor(t, 'Added to bookshelf');
        await t.tap(find.text('Start reading'));
        await waitFor(t, 'Local original');
        expect(await store.listBooks(), hasLength(1));
      });
    },
  );

  for (final read in [false, true]) {
    testWidgets(
      'persistent button after ${read ? "reading" : "add"} and reopen',
      (t) async {
        await t.runAsync(() async {
          final requests = <Uri>[];
          final client = OnlineNovelClient(
            a,
            fetch: (url) async {
              requests.add(url);
              return url == book.chaptersUrl
                  ? utf8.encode(
                      jsonEncode({
                        'schemaVersion': 1,
                        'chapters': [
                          {'id': 'one', 'title': 'One', 'textUrl': 'one.txt'},
                        ],
                      }),
                    )
                  : utf8.encode('Synthetic chapter');
            },
          );
          Future<void> open() async {
            await t.pumpWidget(
              MaterialApp(
                home: NovelDetailPage(
                  key: UniqueKey(),
                  result: NovelSearchResult.chapter(a, book),
                  client: client,
                  catalog: FixtureCatalog(dir, a, read: true),
                  store: store,
                ),
              ),
            );
            await waitFor(t, 'Add to bookshelf');
          }

          await open();
          if (read) {
            await t.tap(find.text('Start reading'));
            await waitFor(t, 'Synthetic chapter');
            await t.pumpAndSettle();
            await t.pageBack();
            await t.pumpAndSettle();
            await t.pageBack();
          } else {
            await t.tap(find.text('Add to bookshelf'));
          }
          await waitFor(t, 'Added to bookshelf');
          expect(find.byIcon(Icons.check_circle), findsOneWidget);
          await t.pumpWidget(const SizedBox.shrink());
          await t.pumpWidget(
            MaterialApp(
              home: NovelDetailPage(
                result: NovelSearchResult.chapter(a, book),
                client: client,
                catalog: FixtureCatalog(dir, a, read: true),
                store: store,
              ),
            ),
          );
          await waitFor(t, 'Added to bookshelf');
          final button = find.ancestor(
            of: find.text('Added to bookshelf'),
            matching: find.byWidgetPredicate(
              (widget) => widget is OutlinedButton,
            ),
          );
          expect(t.widget<OutlinedButton>(button).onPressed, isNull);
          await t.tap(find.text('Added to bookshelf'));
          await t.pumpAndSettle();
          expect(await shelf.list(), hasLength(1));
          expect(requests.where((u) => u == book.chaptersUrl).length, 2);
          expect(requests.length, read ? 3 : 2);
        });
      },
    );
  }
}
