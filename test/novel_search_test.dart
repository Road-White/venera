import 'package:venera/foundation/novel/text_search.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/pages/novel/novel_page.dart';

void main() {
  for (final query in ['跨页', 'Start']) {
    testWidgets('Show selectable result for $query', (t) async {
      final writes = <int>[];
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: NovelReaderPage(
            title: 'Fixture',
            pages: const ['Start', '跨', '页'],
            initialPage: 0,
            onProgress: (i) async {
              writes.add(i);
            },
          ),
        ),
      );
      await t.tap(find.byTooltip('Find text'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), query);
      await t.pump();
      await t.tap(find.text('Find'));
      await t.pumpAndSettle();
      expect(
        find.text(query == 'Start' ? 'Page 1' : 'Pages 2–3'),
        findsOneWidget,
      );
      expect(writes, isEmpty);
    });
  }
  test('literal, Unicode, empty, multiple and bounded matches', () async {
    final data = await searchNovelText(['a.', 'B🌿', '中', '文', '🌿中文'], '🌿中文');
    expect(data.hits.map((e) => (e.first, e.last)), [(1, 3), (4, 4)]);
    expect((await searchNovelText(['a.', 'B axb'], 'A.b')).hits.single.last, 1);
    expect((await searchNovelText(['a'], '  ')).hits, isEmpty);
    expect((await searchNovelText(['a' * 129], 'a' * 129)).hits, isEmpty);
    expect((await searchNovelText(['a' * 100], 'a')).truncated, isFalse);
    final capped = await searchNovelText(['a' * 101], 'a');
    expect(capped.hits.length, 100);
    expect(capped.truncated, isTrue);
    final pages = List.filled(2900, 'a' * 1800);
    expect((await searchNovelText(pages, 'not found')).hits, isEmpty);
  });
  for (final fail in [false, true]) {
    testWidgets('narrow search, cancel and select with failure=$fail', (
      t,
    ) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final writes = <int>[];
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: NovelReaderPage(
            title: 'Fixture',
            pages: const ['one', 'tw', 'o two'],
            initialPage: 0,
            onProgress: (i) async {
              writes.add(i);
              if (fail) throw Exception('save failed');
            },
          ),
        ),
      );
      Future<void> search(String term) async {
        await t.tap(find.byTooltip('Find text'));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField), term);
        await t.testTextInput.receiveAction(TextInputAction.search);
        await t.pumpAndSettle();
      }

      await search('missing');
      expect(find.text('No matches'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      await search('two');
      expect(find.text('Matches · 2'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(writes, isEmpty);
      await search('two');
      await t.tap(find.text('Pages 2–3'));
      await t.pumpAndSettle();
      expect(writes, [1]);
      expect(find.text(fail ? '1 / 3' : '2 / 3'), findsOneWidget);
      if (fail) expect(find.textContaining('save failed'), findsOneWidget);
    });
  }
}
