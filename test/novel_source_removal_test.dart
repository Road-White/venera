import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/pages/novel/catalog_page.dart';

import 'novel_catalog_test.dart' show encode, fixture, today;
import 'novel_online_test.dart' show MemoryCatalog, source;

class _RemovalStore extends MemoryCatalog {
  var removals = 0;
  var fail = false;

  @override
  Future<bool> remove(NovelSourceDescriptor selected, {DateTime? today}) async {
    removals++;
    if (fail) throw const FileSystemException('Synthetic write failure');
    final before = entries.length;
    entries = entries.where((entry) => entry.key != selected.key).toList();
    return before != entries.length;
  }
}

void main() {
  final first = {...fixture, 'format': 'chapter-json'};
  final second = {...first, 'key': 'second', 'status': 'disabled'};
  final third = {...first, 'key': 'third'};
  late Directory dir;
  late NovelCatalogStore store;

  group('remove novel source on disk', () {
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('catalog-remove-');
      store = NovelCatalogStore(dir);
      await store.replace(encode([first, second]), today: today);
    });
    tearDown(() async => dir.delete(recursive: true));

    test('removal preserves online shelf and local files; reimport restores identity',
        () async {
      final descriptor = (await store.load(today: today)).first;
      final shelf = OnlineShelfStore(dir);
      final book = OnlineNovel('b', 'Original', 'Author',
          Uri.parse('https://example.org/toc'));
      final entry = (await shelf.load(descriptor, book))
          .copyWith(chapterId: 'c', page: 2, favorite: true);
      await shelf.save(entry);
      final local = File('${dir.path}/local-sentinel.txt');
      await local.writeAsString('Original local content');
      expect(await store.remove(descriptor, today: today), isTrue);
      final reopened = NovelCatalogStore(dir);
      final retained = await reopened.load(today: today);
      expect(retained.map((s) => s.key), ['second']);
      final saved = await OnlineShelfStore(dir).load(descriptor, book);
      expect(saved.toJson(), entry.toJson());
      expect(() => saved.resolveSource(retained, today: today),
          throwsFormatException);
      expect(await local.readAsString(), 'Original local content');
      final bytes = await reopened.file.readAsBytes();
      expect(await reopened.remove(descriptor, today: today), isFalse);
      expect(await reopened.file.readAsBytes(), bytes);
      await reopened.merge(encode([first]), today: today);
      expect(saved.resolveSource(await reopened.load(today: today), today: today)
          .key, descriptor.key);
      expect((await shelf.load(descriptor, book)).toJson(), entry.toJson());
    });

    test('concurrent remove and append preserve other descriptors', () async {
      final selected = (await store.load(today: today)).first;
      final otherStore = NovelCatalogStore(dir);
      await Future.wait<void>([
        otherStore.merge(encode([third]), today: today),
        store.remove(selected, today: today).then<void>((removed) {
          expect(removed, isTrue);
        }),
      ]);
      expect((await store.load(today: today)).map((s) => s.key),
          ['second', 'third']);
    });

    test('a changed source requires fresh confirmation; failure keeps bytes',
        () async {
      final old = (await store.load(today: today)).first;
      await store.replace(encode([{...first, 'version': '2.0.0'}, second]),
          today: today);
      final before = await store.file.readAsBytes();
      await expectLater(store.remove(old, today: today), throwsFormatException);
      expect(await store.file.readAsBytes(), before);
      final selected = (await store.load(today: today)).first;
      await expectLater(
        IOOverrides.runZoned(
          () => store.remove(selected, today: today),
          createDirectory: (_) =>
              throw const FileSystemException('Synthetic write failure'),
        ), throwsA(isA<FileSystemException>()));
      expect(await store.file.readAsBytes(), before);
      expect(await store.remove(selected, today: today), isTrue);
    });

    test('expired and disabled sources can be removed, including last source',
        () async {
      final later = today.add(const Duration(days: 100));
      final expired = await store.load(today: later);
      expect(expired.every((s) => !s.canAccess(today: later)), isTrue);
      expect(await store.remove(expired.first, today: later), isTrue);
      expect(await store.remove(expired.last, today: later), isTrue);
      expect(await NovelCatalogStore(dir).load(today: later), isEmpty);
    });
  });

  testWidgets('narrow management UI cancels, reports failure, then removes only target',
      (tester) async {
    final catalog = _RemovalStore()
      ..entries = [source(status: 'disabled'),
        ...decodeNovelCatalog(encode([second]), today: today)];
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: NovelCatalogPage(
        store: catalog,
        urlLoader: (_) => throw StateError('Unexpected network'),
        onlineClient: (_) => throw StateError('Unexpected network'),
      ),
    ));
    await tester.pumpAndSettle();
    final remove = find.byTooltip('Remove source: Original fiction');
    Future<void> prompt() async {
      await tester.ensureVisible(remove);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(find.text('Remove source?'), findsOneWidget);
    }

    await prompt();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(catalog.removals, 0);
    catalog.fail = true;
    await prompt();
    await tester.tap(find.text('Remove source'));
    await tester.pumpAndSettle();
    expect(catalog.entries.length, 2);
    expect(find.text('Source removal failed'), findsOneWidget);
    catalog.fail = false;
    await prompt();
    await tester.tap(find.text('Remove source'));
    await tester.pumpAndSettle();
    expect(catalog.entries.single.key, 'second');
    expect(remove, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
