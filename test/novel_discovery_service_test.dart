import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
import 'package:venera/foundation/novel/novel_search_service.dart';
import 'package:venera/foundation/novel/novel_search_history.dart';

NovelSourceDescriptor source(int i, {String format = 'chapter-json',
    String status = 'active'}) => NovelSourceDescriptor(
  key: 'source$i', name: 'Source $i', version: '1.0.0',
  catalogUrl: Uri.parse('https://example.com/catalog$i'),
  rightsUrl: Uri.parse('https://example.com/rights'),
  format: format, status: status,
  lastReviewed: DateTime.now().toIso8601String().substring(0, 10),
);

void main() {
  test('search history persists only submitted terms, deduplicates and bounds', () async {
    final dir = await Directory.systemTemp.createTemp('novel-history-test');
    addTearDown(() => dir.delete(recursive: true));
    final history = NovelSearchHistory(dir);
    expect(await history.load(), isEmpty);
    var items = NovelSearchHistory.withQuery([], '  星光  ');
    items = NovelSearchHistory.withQuery(items, '阅读');
    items = NovelSearchHistory.withQuery(items, '星光');
    await history.save(items);
    expect(await NovelSearchHistory(dir).load(), ['星光', '阅读']);
    for (var i = 0; i < 40; i++) {
      items = NovelSearchHistory.withQuery(items, 'Query $i');
    }
    expect(items.length, NovelSearchHistory.limit);
    await history.save([]);
    expect(await history.load(), isEmpty);
  });

  test('consent and eligible sources; partial failure and stable ordering', () async {
    var active = 0, peak = 0, calls = 0;
    final service = NovelDiscoveryService(booksLoader: (s) async {
      calls++;
      active++;
      if (active > peak) peak = active;
      await Future<void>.delayed(Duration(milliseconds: s.key == 'source0' ? 20 : 1));
      active--;
      if (s.key == 'source2') throw StateError('fixture failed');
      return [OnlineNovel('id', s.name, 'author', s.catalogUrl)];
    });
    final sources = [...List.generate(8, source), source(9, status: 'disabled'),
      source(10, format: 'opds1')];
    Future<List<NovelSourceBooks>> run(bool consent) => service.load(sources,
      consent: consent, isCurrent: () => true, stillPresent: (_) async => true);
    await expectLater(run(false), throwsFormatException);
    expect(calls, 0);
    final result = await run(true);
    expect(calls, 8);
    expect(peak, lessThanOrEqualTo(4));
    expect(result.map((r) => r.source.key), List.generate(8, (i) => 'source$i'));
    expect(result[2].failed, isTrue);
    expect(result[0].books.single.title, 'Source 0');
  });

  test('cancellation or removal prevents subsequent OPDS query', () async {
    var current = true;
    var searched = 0;
    final preview = Completer<OpdsPreview>();
    final service = NovelDiscoveryService(previewLoader: (_) => preview.future,
      remoteSearch: (_, __, ___) async { searched++; return const OpdsPreview([], false); });
    final pending = service.load([source(0, format: 'opds2')], consent: true,
      query: '星光', isCurrent: () => current, stillPresent: (_) async => true);
    await Future<void>.delayed(Duration.zero);
    current = false;
    preview.complete(OpdsPreview([], false, searchEndpoint: Uri.parse('https://example.com/search')));
    expect(await pending, isEmpty);
    expect(searched, 0);
  });

  test('OPDS remote result and truncated preview are retained', () async {
    final service = NovelDiscoveryService(
      previewLoader: (_) async => OpdsPreview([], false,
        searchEndpoint: Uri.parse('https://example.com/search')),
      remoteSearch: (_, __, query) async {
        expect(query, '星光');
        return const OpdsPreview([OpdsPublication('fixture', ['author'])], true);
      });
    final result = await service.load([source(0, format: 'opds2')], consent: true,
      query: '星光', isCurrent: () => true, stillPresent: (_) async => true);
    expect(result.single.remoteMatches, isTrue);
    expect(result.single.truncated, isTrue);
    expect(result.single.publications.single.title, 'fixture');
  });
}
