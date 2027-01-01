import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/pages/main_page.dart';
import 'package:venera/pages/novel/novel_page.dart';
import 'package:venera/utils/translations.dart';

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
      expect(find.text('Fixture kept'), findsOneWidget);
      expect(find.text('Fixture unread'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'unread');
      await settle(tester);
      expect(find.text('Fixture kept'), findsNothing);
      expect(find.text('Fixture unread'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Favorites').hitTestable().last);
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
      await tester.tap(
        find.bySemanticsLabel('Reading progress').hitTestable().last,
      );
      await settle(tester);
      expect(find.text('Novel reading progress'), findsOneWidget);
      expect(find.text('Fixture kept'), findsOneWidget);
      expect(find.text('Fixture unread'), findsNothing);
      await tester.tap(find.bySemanticsLabel('Sources').hitTestable().last);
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
