import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/opds_preview.dart';

void main() {
  test('same-origin chapter reading uses the authorized Raw DNS retry', () async {
    final base = Uri.parse(
      'https://raw.githubusercontent.com/fixture/books.json',
    );
    final source = NovelSourceDescriptor(
      key: 'fixture',
      name: 'Synthetic fixture',
      version: '1.0.0',
      catalogUrl: base,
      format: 'chapter-json',
      rightsUrl: Uri.parse('https://example.org/terms'),
      status: 'active',
      lastReviewed: '2026-12-30',
    );
    final requests = <String>[];
    var dnsRetries = 0;
    final client = OnlineNovelClient(
      source,
      today: DateTime.utc(2027, 1, 1),
      resourceFetch:
          (
            url,
            mime,
            maxBytes, {
            required allowPlainJson,
            required allowGitHubRawDnsFallback,
          }) async {
            expect(url.origin, base.origin);
            final addresses = await resolveNovelResourceAddresses(
              url,
              allowGitHubRawDnsFallback: allowGitHubRawDnsFallback,
              lookup: (host) async {
                expect(host, 'raw.githubusercontent.com');
                return [InternetAddress('198.18.0.1')];
              },
              resolveGitHubRaw: () async {
                dnsRetries++;
                return [InternetAddress('185.199.108.133')];
              },
            );
            expect(addresses.single.address, '185.199.108.133');
            requests.add(url.path);
            if (url.path.endsWith('.json')) {
              expect(mime, 'application/json');
              expect(allowPlainJson, isTrue);
              expect(maxBytes, maxOnlineMetadata);
            } else {
              expect(mime, 'text/plain');
              expect(allowPlainJson, isFalse);
              expect(maxBytes, maxOnlineChapter);
            }
            // Synthetic transport only: the checked URL and DNS policy are real;
            // no TCP, TLS or public server is contacted in this test.
            return utf8.encode(switch (url.path) {
              '/fixture/books.json' =>
                '{"schemaVersion":1,"books":[{"id":"demo","title":"Demo","author":"Original author","chaptersUrl":"toc.json"}]}',
              '/fixture/toc.json' =>
                '{"schemaVersion":1,"chapters":[{"id":"c1","title":"Chapter one","textUrl":"chapter1.txt"}]}',
              '/fixture/chapter1.txt' => 'A small original story.',
              _ => throw StateError('Unexpected fixture request'),
            });
          },
    );
    await expectLater(client.books(consent: false), throwsFormatException);
    expect(requests, isEmpty);
    final book = (await client.books(consent: true)).single;
    await expectLater(
      client.chapters(book, consent: false),
      throwsFormatException,
    );
    await expectLater(
      client.chapters(
        OnlineNovel(
          'bad',
          'Bad',
          'Original',
          Uri.parse('https://example.org/toc.json'),
        ),
        consent: true,
      ),
      throwsFormatException,
    );
    final chapter = (await client.chapters(book, consent: true)).single;
    await expectLater(
      client.readChapter(chapter, consent: false),
      throwsFormatException,
    );
    await expectLater(
      client.readChapter(
        OnlineChapter('bad', 'Bad', Uri.parse('https://example.org/text')),
        consent: true,
      ),
      throwsFormatException,
    );
    expect(
      (await client.readChapter(chapter, consent: true)).join(),
      'A small original story.',
    );
    expect(requests, [
      '/fixture/books.json',
      '/fixture/toc.json',
      '/fixture/chapter1.txt',
    ]);
    expect(dnsRetries, 3);
  });
}
