import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/opds_preview.dart';

final today = DateTime.utc(2026, 12, 29);

NovelSourceDescriptor descriptor({String status = 'active', String format = 'opds2',
    String reviewed = '2026-12-28'}) => NovelSourceDescriptor(
  key: 'fixture', name: 'Fixture', version: '1.0.0',
  catalogUrl: Uri.parse('https://example.org/catalog'),
  format: format, rightsUrl: Uri.parse('https://example.org/terms'),
  status: status, lastReviewed: reviewed,
);

List<int> feed(Map<String, dynamic> data) =>
    utf8.encode(jsonEncode({'metadata': {'title': 'Original fixture'}, ...data}));

Map<String, dynamic> book(String title) => {
  'metadata': {'title': title, 'author': [{'name': 'Original author'}]},
  'links': [{'href': 'https://example.org/never-fetched',
             'rel': 'http://opds-spec.org/acquisition/open-access'}],
};

void main() {
  test('reads top-level and grouped publication metadata, ignores links', () {
    final preview = decodeOpdsPreview(feed({
      'publications': [book('First book')],
      'groups': [{
        'metadata': {'title': 'Group'},
        'publications': [{
          'metadata': {'title': {'en': 'Second book'}, 'author': 'Second author'},
          'images': [{'href': 'https://example.org/never-fetched.png'}],
        }],
      }],
      'navigation': [{'href': 'https://example.org/never-followed'}],
    }));
    expect(preview.publications.map((p) => p.title), ['First book', 'Second book']);
    expect(preview.publications.first.authors, ['Original author']);
    expect(preview.publications.last.authors, ['Second author']);
    expect(preview.truncated, isFalse);
  });

  test('limits previews and rejects malformed or oversized feeds', () {
    final large = decodeOpdsPreview(feed({
      'publications': List.generate(201, (i) => book('Book $i')),
    }));
    expect(large.publications.length, 200);
    expect(large.truncated, isTrue);
    expect(() => decodeOpdsPreview(feed({'publications': 'bad'})), throwsFormatException);
    expect(() => decodeOpdsPreview(feed({'publications': [{'metadata': {}}]})),
      throwsFormatException);
    expect(() => decodeOpdsPreview(List.filled(maxOpdsBytes + 1, 32)), throwsFormatException);
  });

  test('disabled, stale, non-OPDS2 and unconsented descriptors never fetch', () async {
    var calls = 0;
    Future<List<int>> fetch(Uri _) async {
      calls++;
      return feed({});
    }
    await expectLater(previewOpds(descriptor(), consent: false, fetch: fetch, today: today),
      throwsFormatException);
    for (final source in [
      descriptor(status: 'disabled'),
      descriptor(format: 'opds1'),
      descriptor(reviewed: '2025-01-01'),
    ]) {
      await expectLater(previewOpds(source, consent: true, fetch: fetch, today: today),
        throwsFormatException);
    }
    expect(calls, 0);
    final result = await previewOpds(descriptor(), consent: true,
      fetch: (url) async {
        calls++;
        expect(url, Uri.parse('https://example.org/catalog'));
        return feed({'publications': [book('Allowed preview')]});
      }, today: today);
    expect(calls, 1);
    expect(result.publications.single.title, 'Allowed preview');
  });

  test('recognizes a single same-origin OPDS 2 query template only', () {
    Map<String, dynamic> link(String href) => {'rel': 'search',
      'type': 'application/opds+json', 'templated': true, 'href': href};
    final base = Uri.parse('https://example.org/opds/');
    final preview = decodeOpdsPreview(feed({'links': [link('search{?query}')]}),
      origin: base);
    expect(preview.searchEndpoint, Uri.parse('https://example.org/opds/search'));
    for (final href in ['https://elsewhere.example/search{?query}',
      'https://user:pass@example.org/search{?query}', 'http://example.org/search{?query}',
      'search?token=123{?query}', 'search#x{?query}', 'search{?query,page}',
      'search{?other}', '//example.org/search{?query}', 'search/{id}{?query}']) {
      expect(decodeOpdsPreview(feed({'links': [link(href)]}), origin: base)
        .searchEndpoint, isNull, reason: href);
    }
    expect(decodeOpdsPreview(feed({'links': [
      link('search{?query}'), link('other{?query}'),
    ]}), origin: base).searchEndpoint, isNull);
    expect(decodeOpdsPreview(feed({'links': [
      {...link('search{?query}'), 'templated': false},
    ]}), origin: base).searchEndpoint, isNull);
  });

  test('search constructs one encoded query after consent and never follows links', () async {
    final preview = OpdsPreview(const [], false,
      searchEndpoint: Uri.parse('https://example.org/search'));
    var calls = 0;
    Future<List<int>> fetch(Uri url) async {
      calls++;
      expect(url.origin, 'https://example.org');
      expect(url.path, '/search');
      expect(url.queryParametersAll, {'query': ['中文 & page=2 ? #']});
      return feed({'publications': [book('Matching book')],
        'navigation': [{'href': 'https://elsewhere.example/ignore'}]});
    }
    for (final terms in ['', '   ', 'a' * 129, 'a\nb']) {
      await expectLater(searchOpds(descriptor(), preview, terms,
        consent: true, fetch: fetch, today: today), throwsFormatException);
    }
    await expectLater(searchOpds(descriptor(), preview, 'hello',
      consent: false, fetch: fetch, today: today), throwsFormatException);
    for (final source in [descriptor(status: 'disabled'), descriptor(format: 'opds1'),
      descriptor(reviewed: '2025-01-01')]) {
      await expectLater(searchOpds(source, preview, 'hello',
        consent: true, fetch: fetch, today: today), throwsFormatException);
    }
    for (final endpoint in [Uri.parse('https://elsewhere.example/search'),
      Uri.parse('https://example.org/search?token=secret')]) {
      await expectLater(searchOpds(descriptor(), OpdsPreview(const [], false,
        searchEndpoint: endpoint), 'hello', consent: true, fetch: fetch, today: today),
        throwsFormatException);
    }
    expect(calls, 0);
    final result = await searchOpds(descriptor(), preview, ' 中文 & page=2 ? # ',
      consent: true, fetch: fetch, today: today);
    expect(calls, 1);
    expect(result.publications.single.title, 'Matching book');
  });

  test('GitHub Raw DNS accepts either form of the answer name', () {
    List<int> response(String name, String address) => utf8.encode(jsonEncode({
      'Status': 0,
      'TC': false,
      'Answer': [
        {'name': name, 'type': 1, 'data': address},
      ],
    }));

    const host = 'raw.githubusercontent.com';
    for (final name in [host, '$host.']) {
      expect(
        decodeGitHubRawDnsResponse(response(name, '185.199.108.133'))
            .single.address,
        '185.199.108.133',
      );
    }
    expect(decodeGitHubRawDnsResponse(response('other.example.', '8.8.8.8')),
      isEmpty);
    expect(() => decodeGitHubRawDnsResponse(response(host, '198.18.0.1')),
      throwsFormatException);
  });

  test('legacy reading transport rejects synthetic DNS after successful index resolution', () async {
    final index = Uri.parse('https://raw.githubusercontent.com/Road-White/venera-novel-configs/main/index.json');
    final urls = [
      index, index.resolve('books.json'), index.resolve('toc.json'),
      index.resolve('chapter1.txt'),
    ];
    final lookupHosts = <String>[];
    var retries = 0;
    Future<List<InternetAddress>> lookup(String host) async {
      lookupHosts.add(host);
      return [InternetAddress('198.18.0.1'), InternetAddress('198.19.255.254')];
    }
    Future<List<InternetAddress>> fallback() async {
      retries++;
      return [InternetAddress('185.199.108.133')];
    }
    // This is the actual shared connection-factory DNS gate. Before the
    // reading opt-in, only configuration import passed true.
    final address = await resolveNovelResourceAddresses(urls.first,
      allowGitHubRawDnsFallback: true,
      lookup: lookup, resolveGitHubRaw: fallback);
    expect(address.single.address, '185.199.108.133');
    for (final url in urls.skip(1)) {
      await expectLater(resolveNovelResourceAddresses(url,
        allowGitHubRawDnsFallback: false,
        lookup: lookup, resolveGitHubRaw: fallback), throwsA(isA<SocketException>()));
    }
    expect(retries, 1);
    expect(lookupHosts, List.filled(4, 'raw.githubusercontent.com'));
  });

  test('authorized chapter-json DNS retry handles each request independently', () async {
    final root = Uri.parse('https://raw.githubusercontent.com/Road-White/fixture/main/');
    var retries = 0;
    for (final path in ['books.json', 'toc.json', 'chapter1.txt']) {
      final resolved = await resolveNovelResourceAddresses(root.resolve(path),
        allowGitHubRawDnsFallback: true,
        lookup: (host) async {
          expect(host, 'raw.githubusercontent.com');
          return [InternetAddress('198.19.0.1')];
        },
        resolveGitHubRaw: () async {
          retries++;
          return [InternetAddress('185.199.108.133')];
        });
      expect(resolved.single.address, '185.199.108.133');
    }
    expect(retries, 3);
  });

  test('DNS retry remains fail closed and cannot extend to other hosts', () async {
    final github = Uri.parse('https://raw.githubusercontent.com/book');
    final other = Uri.parse('https://raw.githubusercontent.com.example.org/book');
    var retries = 0;
    Future<List<InternetAddress>> fallback() async {
      retries++;
      return [InternetAddress('185.199.108.133')];
    }
    for (final entry in [
      (other, ['198.18.0.1']),
      (github, <String>[]),
      (github, ['198.18.0.1', '185.199.108.133']),
      (github, ['10.1.2.3']),
      (github, ['::1']),
    ]) {
      await expectLater(resolveNovelResourceAddresses(entry.$1,
        allowGitHubRawDnsFallback: true,
        lookup: (_) async => entry.$2.map(InternetAddress.new).toList(),
        resolveGitHubRaw: fallback), throwsA(isA<SocketException>()));
    }
    final public = await resolveNovelResourceAddresses(github,
      allowGitHubRawDnsFallback: true,
      lookup: (_) async => [InternetAddress('185.199.108.133')],
      resolveGitHubRaw: fallback);
    expect(public.single.address, '185.199.108.133');
    expect(retries, 0);
    for (final values in [<String>[], ['198.18.0.1'],
      ['185.199.108.133', '127.0.0.1'], ['::1']]) {
      await expectLater(resolveNovelResourceAddresses(github,
        allowGitHubRawDnsFallback: true,
        lookup: (_) async => [InternetAddress('198.18.0.1')],
        resolveGitHubRaw: () async => values.map(InternetAddress.new).toList()),
        throwsA(isA<SocketException>()));
    }
    await expectLater(resolveNovelResourceAddresses(github,
      allowGitHubRawDnsFallback: true,
      lookup: (_) async => throw const SocketException('synthetic DNS failure'),
      resolveGitHubRaw: fallback), throwsA(isA<SocketException>()));
    expect(retries, 0);
  });

  test('public-address gate rejects special-use IPv4 and all IPv6', () {
    for (final value in [
      '0.0.0.1', '10.0.0.1', '100.64.0.1', '127.0.0.1',
      '169.254.169.254', '172.16.0.1', '192.0.0.1', '192.0.2.1',
      '192.168.0.1', '198.18.0.1', '198.51.100.1', '203.0.113.1',
      '224.0.0.1', '255.255.255.255', '::1', '::ffff:127.0.0.1',
      '2001:4860:4860::8888',
    ]) {
      expect(isPublicPreviewAddress(InternetAddress(value)), isFalse, reason: value);
    }
    expect(isPublicPreviewAddress(InternetAddress('8.8.8.8')), isTrue);
  });
}
