import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/pages/novel/novel_page.dart';

void main() {
  test('logical pages preserve text including emoji and line breaks', () {
    final text = '第一章\n文字📚和换行\n第二章\n更多';
    final pages = paginateNovel(text, pageSize: 5);
    expect(pages.join(), text);
    for (final page in pages) {
      expect(utf8.decode(utf8.encode(page)), page);
    }
    expect(paginateNovel(''), isEmpty);
  });

  test('rejects invalid UTF-8, empty and binary files', () {
    expect(() => decodeNovel([0xff]), throwsFormatException);
    expect(() => decodeNovel(utf8.encode('  \n')), throwsFormatException);
    expect(() => decodeNovel([65, 0, 66]), throwsFormatException);
    expect(decodeNovel(utf8.encode('\uFEFF第一章\r\n文字')), '第一章\n文字');
  });

  test('deduplication, favorite and reading progress survive reopening', () async {
    final dir = await Directory.systemTemp.createTemp('novel-test-');
    addTearDown(() => dir.delete(recursive: true));
    final store = NovelStore(dir);
    final bytes = utf8.encode(List.filled(2200, '文').join());
    final book = await store.importBook('Test title', bytes);
    final pages = await store.readPages(book);
    expect(pages.length, 2);
    await store.save(book.copyWith(page: 1, favorite: true));
    final reloaded = (await NovelStore(dir).listBooks()).single;
    expect(reloaded.page, 1);
    expect(reloaded.favorite, isTrue);
    final duplicate = await store.importBook('Another title', bytes);
    expect(duplicate.id, reloaded.id);
    expect(duplicate.page, 1);
    expect(duplicate.favorite, isTrue);
    expect((await store.listBooks()).length, 1);
  });

  testWidgets('reader page navigation persists progress and supports font size',
      (tester) async {
    final progress = <int>[];
    await tester.pumpWidget(MaterialApp(home: NovelReaderPage(
      title: 'Novel',
      pages: const ['Beginning', 'Second page'],
      initialPage: 0,
      onProgress: (page) async { progress.add(page); },
    )));
    expect(find.text('1 / 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Next page'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(find.text('Second page'), findsOneWidget);
    expect(progress, [1]);
    await tester.tap(find.byTooltip('Larger text'));
    await tester.pumpAndSettle();
    final text = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(text.style?.fontSize, 22);
    await tester.tap(find.byTooltip('Previous page'));
    await tester.pumpAndSettle();
    expect(progress, [1, 0]);
  });
}
