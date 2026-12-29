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
