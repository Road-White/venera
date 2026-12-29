import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/store.dart';

final today = DateTime.utc(2026, 12, 29);
const fixture = <String, dynamic>{
  'key': 'test_catalog',
  'name': 'Test catalog',
  'version': '1.0.0',
  'catalogUrl': 'https://example.org/catalog',
  'format': 'opds1',
  'rightsUrl': 'https://example.org/terms',
  'status': 'active',
  'checkMode': 'manual',
  'lastReviewed': '2026-12-28',
};

List<int> encode(List<Map<String, dynamic>> sources) =>
    utf8.encode(jsonEncode({'schemaVersion': 1, 'sources': sources}));

void main() {
  test('repository schema supports disabled and active descriptors', () {
    final sources = decodeNovelCatalog(encode([
      fixture,
      {...fixture, 'key': 'disabled', 'status': 'disabled',
        'format': 'opds2', 'lastReviewed': '2025-01-01'},
    ]), today: today);
    expect(sources.map((source) => source.status), ['active', 'disabled']);
    expect(sources.first.catalogUrl.host, 'example.org');
    expect(sources.last.format, 'opds2');
    expect(sources.first.toJson(), fixture);
    expect(decodeNovelCatalog(encode([]), today: today), isEmpty);
  });

  test('rejects schema mismatch, duplicates, malformed dates and stale active sources', () {
    for (final entries in [
      [fixture, fixture],
      [{...fixture, 'lastReviewed': '2025-01-01'}],
      [{...fixture, 'lastReviewed': '2026-02-30'}],
      [{...fixture, 'lastReviewed': '2026-12-30'}],
      [{...fixture, 'checkMode': 'head'}],
      [{...fixture, 'format': 'javascript'}],
      [{...fixture, 'token': 'secret'}],
    ]) {
      expect(() => decodeNovelCatalog(encode(entries), today: today),
        throwsFormatException);
    }
    expect(() => decodeNovelCatalog(utf8.encode('{"schemaVersion":2,"sources":[]}')),
      throwsFormatException);
    expect(() => decodeNovelCatalog(List.filled(maxNovelCatalogBytes + 1, 32)),
      throwsFormatException);
  });

  test('rejects credentials, query strings, fragments, local or non-HTTPS hosts', () {
    for (final url in [
      'http://example.org/feed',
      'https://user:pass@example.org/feed',
      'https://example.org/feed?token=secret',
      'https://example.org/feed#section',
      'https://127.0.0.1/feed',
      'https://[::1]/feed',
      'https://host.local/feed',
      'https://localhost/feed',
      'https://example.org:123/feed',
    ]) {
      expect(() => decodeNovelCatalog(encode([{...fixture, 'catalogUrl': url}]),
        today: today), throwsFormatException, reason: url);
    }
  });

  test('local catalog expiry retains fresh sources and blocks stale access', () async {
    final dir = await Directory.systemTemp.createTemp('novel-expiry-test-');
    addTearDown(() => dir.delete(recursive: true));
    final store = NovelCatalogStore(dir);
    final expiredDate = today.subtract(const Duration(days: 90))
        .toIso8601String().substring(0, 10);
    final input = encode([
      {...fixture, 'key': 'expiring', 'lastReviewed': expiredDate},
      fixture,
    ]);
    await store.replace(input, today: today);
    final bytes = await store.file.readAsBytes();
    expect((await store.load(today: today)).every((s) => s.canAccess(today: today)),
      isTrue);
    final later = today.add(const Duration(days: 1));
    final loaded = await store.load(today: later);
    expect(loaded.map((s) => s.key), ['expiring', 'test_catalog']);
    expect(loaded.first.status, 'active');
    expect(loaded.first.canAccess(today: later), isFalse);
    expect(loaded.last.canAccess(today: later), isTrue);
    expect(await store.file.readAsBytes(), bytes);
    expect(() => decodeNovelCatalog(input, today: later), throwsFormatException);
    await expectLater(store.replace(input, today: later), throwsFormatException);
    expect(await store.file.readAsBytes(), bytes);
    await store.replace(encode([fixture]), today: later);
    expect((await store.load(today: later)).single.canAccess(today: later), isTrue);
  });

  test('atomic replacement and separation from book storage', () async {
    final directory = await Directory.systemTemp.createTemp('novel-catalog-test-');
    addTearDown(() => directory.delete(recursive: true));
    final store = NovelCatalogStore(directory);
    expect(await store.load(today: today), isEmpty);
    final bookStore = NovelStore(directory);
    await bookStore.importBook('Novel', utf8.encode('Original sample'));
    await store.replace(encode([fixture]), today: today);
    final saved = NovelCatalogStore(directory);
    expect((await saved.load(today: today)).single.name, 'Test catalog');
    await expectLater(store.replace(encode([fixture, fixture]), today: today),
      throwsFormatException);
    expect((await saved.load(today: today)).single.name, 'Test catalog');
    expect((await bookStore.listBooks()).single.title, 'Novel');
    await store.replace(encode([]), today: today);
    expect(await saved.load(today: today), isEmpty);
    expect((await bookStore.listBooks()).single.title, 'Novel');
  });
}
