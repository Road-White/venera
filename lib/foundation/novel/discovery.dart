import 'package:venera/foundation/novel/book_metadata.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/opds_preview.dart';

/// Keep source identity separate from the source-provided work identifier.
class NovelSearchResult {
  const NovelSearchResult.chapter(this.source, OnlineNovel book)
      : book = book, publication = null;
  const NovelSearchResult.opds(this.source, OpdsPublication publication)
      : publication = publication, book = null;

  final NovelSourceDescriptor source;
  final OnlineNovel? book;
  final OpdsPublication? publication;
  String get title => book?.title ?? publication!.title;
  List<String> get authors => book != null ? [book!.author] : publication!.authors;
  NovelBookMetadata get metadata => book?.metadata ?? publication!.metadata;
  String? get description => metadata.description;
  List<String> get tags => metadata.tags;
  String? get latestChapter => metadata.latestChapter;
  String? get status => metadata.status;
  Uri? get coverUrl => metadata.coverUrl;
}

String normalizeNovelQuery(String value) => String.fromCharCodes(
  value.runes.map((rune) => rune >= 0xff01 && rune <= 0xff5e
    ? rune - 0xfee0 : rune == 0x3000 ? 0x20 : rune))
  .toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');

int _score(NovelSearchResult result, String query) {
  final title = normalizeNovelQuery(result.title);
  final authors = normalizeNovelQuery(result.authors.join(' '));
  final labels = normalizeNovelQuery(result.tags.join(' '));
  if (query.isEmpty) return 0;
  if (title == query) return 100;
  if (title.startsWith(query)) return 90;
  if (title.contains(query)) return 80;
  if (authors == query) return 70;
  if (authors.contains(query)) return 60;
  if (labels.contains(query)) return 50;
  final corpus = '$title $authors $labels';
  if (query.split(' ').every(corpus.contains)) return 40;
  return -1;
}

List<NovelSearchResult> rankNovelResults(Iterable<NovelSearchResult> results,
    String query, {bool preserveRemoteMatches = false}) {
  final normalized = normalizeNovelQuery(query);
  final ranked = results.toList()
    .where((result) => _score(result, normalized) >= 0 ||
      (preserveRemoteMatches && result.publication != null)).toList();
  ranked.sort((a, b) {
    final score = _score(b, normalized).compareTo(_score(a, normalized));
    if (score != 0) return score;
    final keysA = [normalizeNovelQuery(a.title),
      normalizeNovelQuery(a.authors.join(' ')), a.source.key,
      a.source.catalogUrl.toString(), a.book?.id ?? a.publication?.openTextUrl?.toString() ?? '',
      a.title, a.authors.join(' ')];
    final keysB = [normalizeNovelQuery(b.title),
      normalizeNovelQuery(b.authors.join(' ')), b.source.key,
      b.source.catalogUrl.toString(), b.book?.id ?? b.publication?.openTextUrl?.toString() ?? '',
      b.title, b.authors.join(' ')];
    for (var i = 0; i < keysA.length; i++) {
      final order = keysA[i].compareTo(keysB[i]);
      if (order != 0) return order;
    }
    return 0;
  });
  return List.unmodifiable(ranked);
}
