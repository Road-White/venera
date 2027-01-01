import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/pages/main_page.dart';
import 'package:venera/pages/novel/novel_page.dart';
import 'package:venera/utils/translations.dart';

Future<void> _settleFiles(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

OnlineShelfEntry _online(String id, String title, {bool favorite = true}) =>
    OnlineShelfEntry(
      sourceKey: 'fixture',
      origin: Uri.parse('https://example.org/books.json'),
      book: OnlineNovel(id, title, 'Original author',
        Uri.parse('https://example.org/toc.json')),
      chapterId: favorite ? 'first' : null,
      page: favorite ? 2 : 0,
      favorite: favorite,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);

  testWidgets('both shelves retain healthy items and refresh after explicit repair',
      (tester) async {
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('novel-shelf-ui-');
      addTearDown(() => dir.delete(recursive: true));
      final store = NovelStore(dir);
      final local = await store.importBook('Healthy local', utf8.encode('星' * 2200));
      await store.save(local.copyWith(favorite: true, page: 1));
      final damagedLocal = await store.importBook('Repaired local', utf8.encode('Second original'));
      final shelf = OnlineShelfStore(dir);
      final online = _online('one', 'Healthy online');
      final damagedOnline = _online('two', 'Repaired online', favorite: false);
      await shelf.save(online);
      await shelf.save(damagedOnline);
      final localFile = File('${dir.path}/${damagedLocal.id}.json');
      final onlineFile = File('${shelf.directory.path}/${damagedOnline.id}.json');
      final localOriginal = await localFile.readAsBytes();
      final onlineOriginal = await onlineFile.readAsBytes();
      await localFile.writeAsString('{');
      await onlineFile.writeAsString('[invalid');
      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(home: NovelLibraryPage(store: store)));
      await _settleFiles(tester);
      expect(find.text('Local novel shelf: scan incomplete'), findsOneWidget);
      expect(find.text('Online novel shelf: scan incomplete'), findsOneWidget);
      expect(find.text('Healthy local'), findsOneWidget);
      expect(find.text('Healthy online'), findsOneWidget);
      expect(find.text('Repaired local'), findsNothing);
      expect(find.text('Repaired online'), findsNothing);
      expect(find.textContaining(dir.path), findsNothing);
      expect(await localFile.readAsString(), '{');
      expect(await onlineFile.readAsString(), '[invalid');

      await tester.enterText(find.byType(TextField), 'healthy');
      await _settleFiles(tester);
      await localFile.writeAsBytes(localOriginal); // Explicit fixture repair.
      await onlineFile.writeAsBytes(onlineOriginal);
      await tester.tap(find.text('Refresh shelf'));
      await _settleFiles(tester);
      expect(find.text('Local novel shelf: scan incomplete'), findsNothing);
      expect(find.text('Online novel shelf: scan incomplete'), findsNothing);
      expect(find.text('Healthy local'), findsOneWidget);
      expect(find.text('Healthy online'), findsOneWidget);
      expect(find.text('Repaired local'), findsNothing);
      await tester.enterText(find.byType(TextField), '');
      await _settleFiles(tester);
      expect(find.text('Repaired local'), findsOneWidget);
      expect(find.text('Repaired online'), findsOneWidget);
      expect((await store.listBooks()).first.favorite, isTrue);
      expect((await store.listBooks()).first.page, 1);
      expect((await shelf.list()).first.favorite, isTrue);
      expect((await shelf.list()).first.page, 2);
      expect(await localFile.readAsBytes(), localOriginal);
      expect(await onlineFile.readAsBytes(), onlineOriginal);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('corrupted local shelf does not block online favorites or mode switch',
      (tester) async {
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('novel-shelf-mode-');
      addTearDown(() => dir.delete(recursive: true));
      final store = NovelStore(dir);
      final kept = await store.importBook('Kept local', utf8.encode('星' * 2200));
      await store.save(kept.copyWith(page: 1, favorite: true));
      await store.importBook('Unread local', utf8.encode('Original local text'));
      final shelf = OnlineShelfStore(dir);
      await shelf.save(_online('kept', 'Kept online'));
      await shelf.save(_online('unread', 'Unread online', favorite: false));
      final damaged = File('${dir.path}/broken.json');
      await damaged.writeAsString('{damaged');
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        home: MainPage(novelStore: store, comicPages: const [
          Center(child: Text('Comics fixture')),
          Center(child: Text('Comic favorites fixture')),
          Center(child: Text('Comic explore fixture')),
          Center(child: Text('Comic categories fixture')),
        ]),
      ));
      await _settleFiles(tester);
      await tester.tap(find.text('Novels'));
      await _settleFiles(tester);
      expect(find.text('Novel home'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Bookshelf').hitTestable());
      await _settleFiles(tester);
      Future<void> assertKeptBooks() async {
        // The warning, filter controls and expanded online subtitle can put
        // the last local row below the lazy ListView viewport. Exercise the
        // actual shelf scroll rather than relying on off-screen widget builds.
        expect(find.text('Local novel shelf: scan incomplete'), findsOneWidget);
        expect(find.text('Online novel shelf: scan incomplete'), findsNothing);
        expect(find.text('Kept online'), findsOneWidget);
        expect(find.text('Unread online'), findsNothing);
        final shelfScroll = find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        );
        expect(shelfScroll, findsOneWidget);
        final local = find.text('Kept local');
        await tester.scrollUntilVisible(local, 160, scrollable: shelfScroll);
        await _settleFiles(tester);
        expect(local.hitTestable(), findsOneWidget);
        expect(find.text('Unread local'), findsNothing);
      }

      final favorites = find.widgetWithText(ChoiceChip, 'Favorites');
      expect(favorites.hitTestable(), findsOneWidget);
      await tester.tap(favorites);
      await _settleFiles(tester);
      expect(find.text('Novel favorites'), findsOneWidget);
      await assertKeptBooks();
      final progress = find.widgetWithText(ChoiceChip, 'Reading progress');
      expect(progress.hitTestable(), findsOneWidget);
      await tester.tap(progress);
      await _settleFiles(tester);
      expect(find.text('Novel reading progress'), findsOneWidget);
      await assertKeptBooks();
      await tester.tap(find.text('Comics'));
      await _settleFiles(tester);
      expect(find.text('Comics fixture'), findsOneWidget);
      await tester.tap(find.text('Novels'));
      await _settleFiles(tester);
      expect(find.text('Novel reading progress'), findsOneWidget);
      await assertKeptBooks();
      final savedLocal = (await store.scanBooks()).records;
      final savedOnline = (await shelf.scanEntries()).records;
      expect(savedLocal.length, 2);
      expect(savedOnline.length, 2);
      expect(savedLocal.singleWhere((book) => book.title == 'Kept local').page, 1);
      expect(savedLocal.singleWhere((book) => book.title == 'Kept local').favorite, isTrue);
      expect(savedOnline.singleWhere((entry) => entry.book.title == 'Kept online').page, 2);
      expect(savedOnline.singleWhere((entry) => entry.book.title == 'Kept online').favorite, isTrue);
      expect(await damaged.readAsString(), '{damaged');
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('online scan failure is independently visible on narrow large text',
      (tester) async {
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('novel-shelf-narrow-');
      addTearDown(() => dir.delete(recursive: true));
      final store = NovelStore(dir);
      await store.importBook('健康本地小说', utf8.encode('原创新文本'));
      final shelf = OnlineShelfStore(dir);
      await shelf.directory.create();
      final damaged = File('${shelf.directory.path}/broken.json');
      await damaged.writeAsString('{');
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: NovelLibraryPage(store: store),
      ));
      await _settleFiles(tester);
      expect(find.text('在线小说书架：扫描未完成'), findsOneWidget);
      expect(find.text('本地小说书架：扫描未完成'), findsNothing);
      await tester.scrollUntilVisible(find.text('健康本地小说'), 200,
        scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)));
      expect(find.text('健康本地小说').hitTestable(), findsOneWidget);
      expect(await damaged.readAsString(), '{');
      expect(tester.takeException(), isNull);
    });
  });
}
