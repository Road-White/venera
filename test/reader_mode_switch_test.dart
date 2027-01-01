import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/pages/main_page.dart';
import 'package:venera/pages/novel/novel_page.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/app_links.dart';
import 'package:venera/utils/translations.dart';

class _FixtureLinkSource implements ComicSource {
  @override
  String get key => 'reader_mode_fixture_link';

  @override
  LinkHandler get linkHandler =>
      LinkHandler(['example.org'], (url) => Uri.parse(url).pathSegments.last);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Wait on actual temporary-file I/O, rather than pretending fake time
/// advances asynchronous filesystem operations.
Future<void> settle(WidgetTester tester) async {
  for (int i = 0; i < 8; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);

  testWidgets('top selector changes workspace and restores independent tabs', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('venera-modes-');
      addTearDown(() => dir.delete(recursive: true));
      final store = NovelStore(dir);
      final a = await store.importBook('Fixture kept', utf8.encode('A' * 2200));
      await store.save(a.copyWith(page: 1, favorite: true));
      await store.importBook(
        'Fixture unread',
        utf8.encode('Second original text'),
      );
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: MainPage(
            novelStore: store,
            comicPages: const [
              Center(child: Text('Comic home fixture')),
              Center(child: Text('Comic favorites fixture')),
              Center(child: Text('Comic explore fixture')),
              Center(child: Text('Comic categories fixture')),
            ],
          ),
        ),
      );
      await settle(tester);
      expect(find.text('Comic home fixture'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.explore_outlined).hitTestable().first);
      await settle(tester);
      expect(find.text('Comic explore fixture'), findsOneWidget);
      await tester.tap(find.text('Novels'));
      await settle(tester);
      expect(find.text('Comic explore fixture'), findsNothing);
      expect(find.text('Novel home'), findsOneWidget);
      expect(find.bySemanticsLabel('Bookshelf').hitTestable(), findsOneWidget);
      expect(find.bySemanticsLabel('Source management').hitTestable(), findsOneWidget);
      expect(find.bySemanticsLabel('Favorites').hitTestable(), findsNothing);
      expect(find.bySemanticsLabel('Reading progress').hitTestable(), findsNothing);
      await tester.tap(find.bySemanticsLabel('Bookshelf').hitTestable());
      await settle(tester);
      expect(find.text('Fixture kept'), findsOneWidget);
      expect(find.text('Fixture unread'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'unread');
      await settle(tester);
      expect(find.text('Fixture kept'), findsNothing);
      expect(find.text('Fixture unread'), findsOneWidget);
      final favorites = find.widgetWithText(ChoiceChip, 'Favorites');
      expect(favorites.hitTestable(), findsOneWidget);
      await tester.tap(favorites);
      await settle(tester);
      expect(find.text('Novel favorites'), findsOneWidget);
      expect(find.text('Fixture unread'), findsNothing);
      expect(find.text('Fixture kept'), findsOneWidget);
      await tester.tap(find.text('Comics'));
      await settle(tester);
      expect(find.text('Comic explore fixture'), findsOneWidget);
      expect(find.byType(NovelLibraryPage), findsNothing);
      await tester.tap(find.text('Novels'));
      await settle(tester);
      expect(find.text('Novel favorites'), findsOneWidget);
      expect(find.text('Fixture kept'), findsOneWidget);
      await tester.tap(find.text('Fixture kept'));
      await settle(tester);
      expect(find.text('2 / 2'), findsOneWidget);
      expect(find.text('Novels'), findsNothing);
      await tester.pageBack();
      await settle(tester);
      expect(find.text('Novel favorites'), findsOneWidget);
      final progress = find.widgetWithText(ChoiceChip, 'Reading progress');
      expect(progress.hitTestable(), findsOneWidget);
      await tester.tap(progress);
      await settle(tester);
      expect(find.text('Novel reading progress'), findsOneWidget);
      expect(find.text('Fixture kept'), findsOneWidget);
      expect(find.text('Fixture unread'), findsNothing);
      await tester.tap(find.bySemanticsLabel('Source management').hitTestable().last);
      await settle(tester);
      expect(find.text('Novel sources'), findsOneWidget);
      expect(find.byTooltip('Import source URL'), findsOneWidget);
      await tester.tap(find.text('Comics'));
      await settle(tester);
      expect(find.text('Comic explore fixture'), findsOneWidget);
      await tester.tap(find.text('Novels'));
      await settle(tester);
      expect(find.text('Novel sources'), findsOneWidget);
      final saved = await store.listBooks();
      expect(saved.length, 2);
      expect(saved.singleWhere((book) => book.title == 'Fixture kept').page, 1);
      expect(
        saved.singleWhere((book) => book.title == 'Fixture kept').favorite,
        true,
      );
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('desktop nested routes and comic deep links respect novel mode', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('venera-mode-routes-');
      addTearDown(() => dir.delete(recursive: true));
      final store = NovelStore(dir);
      await store.importBook(
        'Original route book',
        utf8.encode('Test chapter'),
      );
      final source = _FixtureLinkSource();
      ComicSourceManager().add(source);
      addTearDown(() => ComicSourceManager().remove(source.key));
      tester.view.physicalSize = const Size(1440, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          home: MainPage(
            novelStore: store,
            comicPages: const [
              Text('Comic root fixture'),
              Text('Comic favorite fixture'),
              Text('Comic explore fixture'),
              Text('Comic category fixture'),
            ],
          ),
        ),
      );
      await settle(tester);
      await tester.tap(find.text('Novels'));
      await settle(tester);
      await tester.tap(find.text('Bookshelf').hitTestable());
      await settle(tester);
      await tester.tap(find.text('Original route book'));
      await settle(tester);
      expect(find.byType(NovelReaderPage), findsOneWidget);
      await tester.tap(find.text('Source management').hitTestable());
      await settle(tester);
      expect(find.byType(NovelReaderPage), findsOneWidget);
      await tester.tap(find.text('Settings').hitTestable());
      await settle(tester);
      expect(find.byType(SettingsPage), findsNothing);
      var linkPages = 0;
      Widget fakeComic(String id, String key) {
        linkPages++;
        expect(id, '42');
        expect(key, source.key);
        return const Scaffold(body: Text('Synthetic comic link page'));
      }

      final uri = Uri.parse('https://example.org/comic/42');
      expect(await handleAppLink(uri, comicPageBuilder: fakeComic), false);
      expect(linkPages, 0);
      expect(find.byType(NovelReaderPage), findsOneWidget);
      await tester.pageBack();
      await settle(tester);
      expect(find.text('Novel library'), findsOneWidget);
      await tester.tap(find.text('Settings').hitTestable());
      await settle(tester);
      expect(find.byType(SettingsPage), findsOneWidget);
      await tester.tap(find.text('Source management').hitTestable());
      await settle(tester);
      expect(find.byType(SettingsPage), findsOneWidget);
      App.mainNavigatorKey!.currentState!.maybePop();
      await settle(tester);
      expect(find.text('Novel library'), findsOneWidget);
      await tester.tap(find.text('Source management').hitTestable());
      await settle(tester);
      expect(find.text('Novel sources'), findsOneWidget);
      expect(find.byTooltip('Back'), findsNothing);
      await tester.tap(find.byTooltip('Import source URL'));
      await settle(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(await handleAppLink(uri, comicPageBuilder: fakeComic), false);
      expect(linkPages, 0);
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      final opened = handleAppLink(uri, comicPageBuilder: fakeComic);
      await settle(tester);
      expect(await opened, true);
      expect(linkPages, greaterThan(0));
      expect(find.text('Synthetic comic link page'), findsOneWidget);
      App.mainNavigatorKey!.currentState!.maybePop();
      await settle(tester);
      expect(find.text('Comic root fixture'), findsOneWidget);
      expect(find.text('Novel sources'), findsNothing);
      await tester.tap(find.text('Novels'));
      await settle(tester);
      expect(find.text('Novel sources'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets(
    'empty novel workspace stays usable at phone and desktop widths',
    (tester) async {
      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp(
          'venera-empty-modes-',
        );
        addTearDown(() => dir.delete(recursive: true));
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: const [Locale('zh', 'CN')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.6)),
              child: child!,
            ),
            home: MainPage(
              novelStore: NovelStore(dir),
              comicPages: const [
                Text('Comic fixture'),
                Text('Comic favorite fixture'),
                Text('Comic explore fixture'),
                Text('Comic category fixture'),
              ],
            ),
          ),
        );
        await settle(tester);
        await tester.tap(find.text('小说'));
        await settle(tester);
        expect(find.text('小说主页'), findsOneWidget);
        expect(find.text('主页面').hitTestable(), findsOneWidget);
        expect(find.text('书源管理').hitTestable(), findsOneWidget);
        await tester.tap(find.bySemanticsLabel('书架').hitTestable());
        await settle(tester);
        expect(find.text('小说书架'), findsOneWidget);
        expect(find.text('导入本地 TXT 或打开小说来源在线阅读。'), findsOneWidget);
        expect(find.byTooltip('导入 TXT'), findsOneWidget);
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = const Size(1200, 800);
        await settle(tester);
        expect(find.text('漫画').hitTestable(), findsOneWidget);
        expect(find.text('小说').hitTestable(), findsOneWidget);
        expect(find.text('小说书架'), findsOneWidget);
        await tester.tap(find.text('漫画'));
        await settle(tester);
        expect(find.text('Comic fixture'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    },
  );

  testWidgets(
    'selector is fully visible in Chinese on a narrow large-text phone',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final choices = <ReaderMode>[];
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!,
          ),
          home: Scaffold(
            body: ReaderModeSelector(
              mode: ReaderMode.comics,
              onChanged: choices.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('漫画').hitTestable(), findsOneWidget);
      expect(find.text('小说').hitTestable(), findsOneWidget);
      await tester.tap(find.text('小说'));
      expect(choices, [ReaderMode.novels]);
      expect(tester.takeException(), isNull);
    },
  );
}
