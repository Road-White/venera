import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/pages/novel/catalog_page.dart';

final today = DateTime.utc(2026, 12, 29);
final base = Uri.parse('https://example.org/catalog/index.json');

NovelSourceDescriptor source({String status = 'active'}) => NovelSourceDescriptor(
  key: 'fixture', name: 'Original fixture', version: '1.0.0', catalogUrl: base,
  format: 'opds2', rightsUrl: Uri.parse('https://example.org/terms'),
  status: status, lastReviewed: '2026-12-28',
);

OpdsPublication publication(Map<String, dynamic> link) => decodeOpdsPreview(
  utf8.encode(jsonEncode({
    'metadata': {'title': 'Fixture'},
    'publications': [{'metadata': {'title': 'Original fixture novel'}, 'links': [link]}],
  })), origin: base).publications.single;

const openLink = <String, dynamic>{'href': '../books/original.txt',
    'rel': 'http://opds-spec.org/acquisition/open-access', 'type': 'text/plain'};

void main() {
  test('retains only explicitly open same-origin plain text acquisition', () {
    expect(publication(openLink).openTextUrl, Uri.parse('https://example.org/books/original.txt'));
    expect(publication({...openLink, 'rel': ['download']}).openTextUrl, isNotNull);
    for (final link in [
      {...openLink, 'href': 'https://other.example.org/book.txt'},
      {...openLink, 'href': 'http://example.org/book.txt'},
      {...openLink, 'href': '//evil.example.org/book.txt'},
      {...openLink, 'href': 'https://user@example.org/book.txt'},
      {...openLink, 'href': '/book.txt?token=secret'},
      {...openLink, 'href': '/book.txt#section'},
      {...openLink, 'href': 'https://example.org:123/book.txt'},
      {...openLink, 'rel': 'buy'},
      {...openLink, 'rel': ['download', 'borrow']},
      {...openLink, 'type': 'application/epub+zip'},
      {...openLink, 'templated': true},
      {...openLink, 'properties': {'indirectAcquisition': []}},
    ]) {
      expect(publication(link).openTextUrl, isNull, reason: '$link');
    }
  });

  test('explicit original TXT import stores real book; invalid inputs do not fetch', () async {
    final dir = await Directory.systemTemp.createTemp('opds-acquisition-test-');
    addTearDown(() => dir.delete(recursive: true));
    final store = NovelStore(dir);
    var calls = 0;
    Future<List<int>> fetch(Uri url) async {
      calls++;
      expect(url, Uri.parse('https://example.org/books/original.txt'));
      return utf8.encode('Original chapter one\nOriginal chapter two');
    }
    final eligible = publication(openLink);
    await expectLater(importOpdsText(source(), eligible, store,
      consent: false, fetch: fetch, today: today), throwsFormatException);
    await expectLater(importOpdsText(source(status: 'disabled'), eligible, store,
      consent: true, fetch: fetch, today: today), throwsFormatException);
    await expectLater(importOpdsText(source(),
      publication({...openLink, 'rel': 'buy'}), store,
      consent: true, fetch: fetch, today: today), throwsFormatException);
    expect(calls, 0);
    expect(await store.listBooks(), isEmpty);

    final imported = await importOpdsText(source(), eligible, store,
      consent: true, fetch: fetch, today: today);
    expect(calls, 1);
    expect(imported.title, 'Original fixture novel');
    expect((await store.readPages(imported)).join(), 'Original chapter one\nOriginal chapter two');
    final duplicate = await importOpdsText(source(), eligible, store,
      consent: true, fetch: fetch, today: today);
    expect(duplicate.id, imported.id);
    expect((await store.listBooks()).length, 1);
    await expectLater(importOpdsText(source(), eligible, store,
      consent: true, fetch: (_) async => [0xff], today: today), throwsFormatException);
    expect((await store.listBooks()).length, 1);
  });

  testWidgets('import button requires its own confirmation, not preview consent', (tester) async {
    var calls = 0;
    final eligible = publication(openLink);
    final preview = OpdsPreview([eligible, const OpdsPublication('No open link', [])], false);
    await tester.pumpWidget(MaterialApp(home: OpdsPreviewPage(
      source: source(), preview: preview, bookStore: NovelStore(Directory.systemTemp),
      importLoader: (book) async {
        calls++;
        expect(book.openTextUrl, eligible.openTextUrl);
        return NovelBook(id: 'fixture', title: book.title, page: 0, favorite: false);
      },
    )));
    final button = find.byTooltip('Import open-access TXT');
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Import open-access TXT?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import once'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Imported Original fixture novel'), findsOneWidget);
  });
}
