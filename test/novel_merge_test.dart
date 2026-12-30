import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/pages/novel/catalog_page.dart';
import 'novel_catalog_test.dart' show encode, fixture, today;
import 'novel_online_test.dart' show MemoryCatalog, source, config;

class _UiStore extends MemoryCatalog {
  @override
  Future<void> merge(List<int> bytes, {DateTime? today}) async {
    entries = [...entries, ...decodeNovelCatalog(bytes, today: today)];
  }
}

void main() {
  testWidgets(
    'URL preview allows adding without replacing or accessing sources',
    (t) async {
      final store = _UiStore()
        ..entries = decodeNovelCatalog(
          encode([
            {...fixture, 'status': 'disabled'},
          ]),
        );
      var calls = 0;
      var response = config(source());
      t.view.physicalSize = const Size(320, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: NovelCatalogPage(
            store: store,
            urlLoader: (_) async {
              calls++;
              return response;
            },
            onlineClient: (_) => throw StateError('Unexpected source request'),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> preview() async {
        await t.tap(find.byTooltip('Import source URL'));
        await t.pumpAndSettle();
        await t.enterText(
          find.byType(TextField),
          'https://example.org/config.json',
        );
        await t.tap(find.text('Fetch configuration'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
      }

      await preview();
      expect(find.text('Add new sources'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(store.entries.single.key, 'test_catalog');
      await preview();
      await t.tap(find.text('Add new sources'));
      await t.pumpAndSettle();
      expect(store.entries.map((s) => s.key), ['test_catalog', 'fixture']);
      expect(calls, 2);
      response = config(source(status: 'disabled'));
      await preview();
      expect(find.textContaining('Conflict: fixture'), findsOneWidget);
      expect(
        t
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Add new sources'),
            )
            .onPressed,
        isNull,
      );
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(store.entries.last.status, 'active');
    },
  );
  group('disk catalog', () {
    late Directory dir;
    late NovelCatalogStore store;
    final first = {...fixture, 'format': 'chapter-json'};
    final second = {
      ...first,
      'key': 'second',
      'catalogUrl': 'https://other.example.org/books',
    };
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('merge-test-');
      store = NovelCatalogStore(dir);
      await store.replace(encode([first]), today: today);
    });
    tearDown(() async {
      await dir.delete(recursive: true);
    });

    test(
      'append keeps order, favorites and page after reopen, ignores abandoned staging',
      () async {
        final original = (await store.load(today: today)).single;
        final shelf = OnlineShelfStore(dir);
        final book = OnlineNovel(
          'book',
          'Fixture',
          'Author',
          Uri.parse('https://example.org/toc'),
        );
        final item = await shelf.load(original, book);
        await shelf.save(
          item.copyWith(chapterId: 'chapter', page: 3, favorite: true),
        );
        await store.merge(encode([first, second]), today: today);
        final before = await store.file.readAsBytes();
        await store.merge(encode([second, first]), today: today);
        expect(await store.file.readAsBytes(), before);
        final staging = await store.file.parent.createTemp('.venera-write-');
        await File('${staging.path}/data').writeAsString('{');
        final reopened = await NovelCatalogStore(dir).load(today: today);
        expect(reopened.map((e) => e.key), ['test_catalog', 'second']);
        final saved = await OnlineShelfStore(dir).load(reopened.first, book);
        expect(saved.favorite, isTrue);
        expect(saved.page, 3);
        expect(saved.resolveSource(reopened, today: today).key, original.key);
      },
    );

    test(
      'expired local entry remains visible and inaccessible, expired imports rejected',
      () async {
        final later = today.add(const Duration(days: 95));
        await store.merge(
          encode([
            {
              ...second,
              'lastReviewed': later.toIso8601String().substring(0, 10),
            },
          ]),
          today: later,
        );
        final entries = await store.load(today: later);
        expect(entries.first.canAccess(today: later), isFalse);
        expect(entries.last.canAccess(today: later), isTrue);
        await expectLater(
          store.merge(encode([first]), today: later),
          throwsFormatException,
        );
      },
    );

    test(
      'conflict, invalid input and filesystem failure keep previous bytes',
      () async {
        final before = await store.file.readAsBytes();
        for (final patch in [
          {'version': '2.0.0'},
          {'catalogUrl': 'https://other.example.org/books'},
          {'status': 'disabled'},
          {'extra': 'x'},
        ]) {
          await expectLater(
            store.merge(
              encode([
                second,
                {...first, ...patch},
              ]),
              today: today,
            ),
            throwsFormatException,
          );
          expect(await store.file.readAsBytes(), before);
        }
        await expectLater(
          IOOverrides.runZoned(
            () => store.merge(encode([second]), today: today),
            createDirectory: (_) =>
                throw const FileSystemException('Synthetic write failure'),
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(await store.file.readAsBytes(), before);
      },
    );

    test('combined entry and canonical byte limits are enforced', () async {
      List<Map<String, dynamic>> batch(String key, int n, int width) =>
          List.generate(
            n,
            (i) => {
              ...first,
              'key': '$key$i',
              'rightsUrl': 'https://example.org/${'x' * width}',
            },
          );
      for (final width in [10, 1400]) {
        final count = width == 10 ? 100 : 90;
        await store.replace(encode(batch('a', count, width)), today: today);
        final before = await store.file.readAsBytes();
        final incoming = encode(batch('b', count + 1, width));
        expect(decodeNovelCatalog(incoming, today: today).length, count + 1);
        await expectLater(
          store.merge(incoming, today: today),
          throwsFormatException,
        );
        expect(await store.file.readAsBytes(), before);
      }
    });
  });
}
