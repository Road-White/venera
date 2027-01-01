import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/book_metadata.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
import 'package:venera/foundation/novel/store.dart';

const maxOnlineMetadata = 2 * 1024 * 1024;
const maxOnlineChapter = 1024 * 1024;
final _id = RegExp(r'^[a-zA-Z0-9_-]{1,100}$');

/// Download a descriptor only; never connect to the listed sources.
Future<List<int>> fetchNovelCatalog(String address, {required bool consent,
    OpdsFetch? fetch, DateTime? today}) async {
  if (!consent) throw const FormatException('Explicit URL import consent required');
  final url = validateNovelUrl(address);
  final load = fetch ?? downloadNovelCatalog;
  final bytes = await load(url);
  decodeNovelCatalog(bytes, today: today);
  return List<int>.unmodifiable(bytes);
}

class OnlineNovel {
  const OnlineNovel(this.id, this.title, this.author, this.chaptersUrl,
    {this.metadata = const NovelBookMetadata()});
  final NovelBookMetadata metadata;
  String? get canonicalWorkId => metadata.canonicalWorkId;
  final String id;
  final String title;
  final String author;
  final Uri chaptersUrl;
}

class OnlineChapter {
  const OnlineChapter(this.id, this.title, this.textUrl);
  final String id;
  final String title;
  final Uri textUrl;
}

String _field(Map<String, dynamic> data, String key, int max) {
  final text = data[key];
  if (text is! String || text.trim().isEmpty || text.length > max ||
      text.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
    throw FormatException('Invalid online novel field: $key');
  }
  return text.trim();
}

List<dynamic> _records(List<int> bytes, String key, int maxItems) {
  if (bytes.length > maxOnlineMetadata) {
    throw const FormatException('Online catalog exceeds 2 MiB');
  }
  final data = jsonDecode(utf8.decode(bytes));
  if (data is! Map<String, dynamic> || data.length != 2 ||
      data['schemaVersion'] is! int || data['schemaVersion'] != 1 ||
      data[key] is! List || (data[key] as List).length > maxItems) {
    throw FormatException('Invalid online $key');
  }
  return data[key] as List;
}

Uri _link(Uri base, String href) {
  final url = sameOriginTextUrl(base, href);
  if (url == null) throw const FormatException('Online source links must use same-origin HTTPS');
  return validateNovelUrl(url.toString());
}

String _uniqueId(Map<String, dynamic> data, Set<String> seen) {
  final id = _field(data, 'id', 100);
  if (!_id.hasMatch(id) || !seen.add(id)) {
    throw const FormatException('Invalid or duplicate online ID');
  }
  return id;
}

List<OnlineNovel> _decodeBooks(List<dynamic> records, Uri base) {
  final seen = <String>{};
  return List<OnlineNovel>.unmodifiable(records.map((entry) {
    if (entry is! Map<String, dynamic> || entry.keys.any((key) => !const {'id', 'title', 'author', 'chaptersUrl', ...NovelBookMetadata.fields}.contains(key))) {
      throw const FormatException('Invalid online book');
    }
    return OnlineNovel(_uniqueId(entry, seen), _field(entry, 'title', 300),
      _field(entry, 'author', 200), _link(base, _field(entry, 'chaptersUrl', 2048)),
      metadata: NovelBookMetadata.decode(entry, base));
  }));
}

/// Optional ordered feed lists refer only to validated book IDs, not links.
class OnlineNovelCatalog {
  const OnlineNovelCatalog(this.books, {this.recommendations = const [],
    this.rankings = const [], this.updates = const []});
  final List<OnlineNovel> books;
  final List<OnlineNovel> recommendations;
  final List<OnlineNovel> rankings;
  final List<OnlineNovel> updates;
}

OnlineNovelCatalog decodeOnlineCatalog(List<int> bytes, Uri base) {
  if (bytes.length > maxOnlineMetadata) {
    throw const FormatException('Online catalog exceeds 2 MiB');
  }
  final data = jsonDecode(utf8.decode(bytes));
  if (data is! Map<String, dynamic> || data['schemaVersion'] is! int ||
      data['schemaVersion'] != 1 || data['books'] is! List ||
      (data['books'] as List).length > 200 ||
      data.keys.any((key) => !const {'schemaVersion', 'books',
        'recommendations', 'rankings', 'updates'}.contains(key))) {
    throw const FormatException('Invalid online books');
  }
  final books = _decodeBooks(data['books'] as List<dynamic>, base);
  final lookup = {for (final book in books) book.id: book};
  List<OnlineNovel> feed(String key) {
    if (!data.containsKey(key)) return const [];
    final references = data[key];
    if (references is! List || references.length > 200) {
      throw FormatException('Invalid online feed: $key');
    }
    final seen = <String>{};
    final entries = <OnlineNovel>[];
    for (final id in references) {
      if (id is! String || !seen.add(id) || !lookup.containsKey(id)) {
        throw FormatException('Invalid online feed item: $key');
      }
      entries.add(lookup[id]!);
    }
    return List.unmodifiable(entries);
  }
  return OnlineNovelCatalog(books, recommendations: feed('recommendations'),
    rankings: feed('rankings'), updates: feed('updates'));
}

List<OnlineNovel> decodeOnlineBooks(List<int> bytes, Uri base) =>
    decodeOnlineCatalog(bytes, base).books;

List<OnlineChapter> decodeOnlineChapters(List<int> bytes, Uri base) {
  final seen = <String>{};
  return List<OnlineChapter>.unmodifiable(_records(bytes, 'chapters', 2000).map((entry) {
    if (entry is! Map<String, dynamic> || entry.length != 3) {
      throw const FormatException('Invalid online chapter');
    }
    return OnlineChapter(_uniqueId(entry, seen), _field(entry, 'title', 300),
      _link(base, _field(entry, 'textUrl', 2048)));
  }));
}

typedef ChapterResourceFetch = Future<List<int>> Function(Uri url,
    String mimeType, int maxBytes, {required bool allowPlainJson,
    required bool allowGitHubRawDnsFallback});

/// This deliberately does not implement arbitrary site scraping, scripting,
/// credential forwarding, or acquisition/paywall bypass. Each request is
/// explicit, bounded and confined to the reviewed source's origin.
class OnlineNovelClient {
  const OnlineNovelClient(this.source, {this.fetch, this.today,
    this.resourceFetch = fetchNovelResource});
  final NovelSourceDescriptor source;
  final OpdsFetch? fetch;
  final DateTime? today;
  @visibleForTesting
  final ChapterResourceFetch resourceFetch;

  Uri _checked(Uri target, bool consent) {
    if (!consent) throw const FormatException('Explicit source consent required');
    final checked = decodeNovelCatalog(utf8.encode(jsonEncode({
      'schemaVersion': 1, 'sources': [source.toJson()],
    })), today: today).single;
    if (checked.status != 'active' || checked.format != 'chapter-json') {
      throw const FormatException('Only reviewed active chapter sources are supported');
    }
    return _link(checked.catalogUrl, target.toString());
  }

  Future<List<int>> _load(Uri target, bool consent, bool text) {
    final url = _checked(target, consent);
    final loader = fetch;
    // Only this consented chapter-json path opts into the exact-host retry.
    return loader != null ? loader(url) : resourceFetch(url,
      text ? 'text/plain' : 'application/json',
      text ? maxOnlineChapter : maxOnlineMetadata, allowPlainJson: !text,
      allowGitHubRawDnsFallback: true);
  }

  Future<OnlineNovelCatalog> catalog({required bool consent}) async =>
    decodeOnlineCatalog(await _load(source.catalogUrl, consent, false), source.catalogUrl);

  Future<List<OnlineNovel>> books({required bool consent}) async =>
    (await catalog(consent: consent)).books;

  Future<List<OnlineChapter>> chapters(OnlineNovel book, {required bool consent}) async =>
    decodeOnlineChapters(await _load(book.chaptersUrl, consent, false), book.chaptersUrl);

  Future<List<String>> readChapter(OnlineChapter chapter, {required bool consent}) async {
    final bytes = await _load(chapter.textUrl, consent, true);
    if (bytes.length > maxOnlineChapter) throw const FormatException('Chapter exceeds 1 MiB');
    return paginateNovel(decodeNovel(bytes));
  }
}
