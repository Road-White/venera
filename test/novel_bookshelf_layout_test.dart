import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/pages/novel/novel_page.dart';

Future<void> settleFiles(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('grid and list preserve titles, missing-source status and reading progress',
    (tester) async {
      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('novel-grid-fixture-');
        addTearDown(() => dir.delete(recursive: true));
        final store = NovelStore(dir);
        final local = await store.importBook('Local fixture', utf8.encode('星' * 2200));
        await store.save(local.copyWith(page: 1, favorite: true));
        final shelf = OnlineShelfStore(dir);
        final entry = OnlineShelfEntry(sourceKey: 'removed',
          origin: Uri.parse('https://example.org/books.json'),
          book: OnlineNovel('test', 'Online fixture', 'Fixture author',
            Uri.parse('https://example.org/toc.json')),
          chapterId: 'one', page: 2, favorite: true);
        await shelf.save(entry);
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(MaterialApp(home: NovelLibraryPage(store: store)));
        await settleFiles(tester);
        expect(find.text('Online fixture'), findsOneWidget);
        expect(find.textContaining('Source unavailable; record kept'), findsOneWidget);
        await tester.tap(find.byTooltip('Grid view'));
        await settleFiles(tester);
        expect(find.byType(GridView), findsWidgets);
        expect(find.text('Online fixture'), findsOneWidget);
        await tester.tap(find.byTooltip('List view'));
        await settleFiles(tester);
        expect(find.byType(GridView), findsNothing);
        expect(find.text('Local fixture'), findsOneWidget);
        expect((await shelf.list()).single.page, 2);
        expect((await store.listBooks()).single.page, 1);
        expect((await store.listBooks()).single.favorite, isTrue);
        expect(tester.takeException(), isNull);
      });
    });
}
