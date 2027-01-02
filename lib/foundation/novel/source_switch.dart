import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/discovery.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/online_shelf.dart';

/// A title/author or source-local ID alone never identifies a cross-source work.
bool matchesNovelWork(OnlineNovel current, OnlineNovel candidate) {
  final identity = current.canonicalWorkId;
  return identity != null && identity.isNotEmpty &&
      identity == candidate.canonicalWorkId &&
      current.title == candidate.title && current.author == candidate.author;
}

/// Use an exactly matching chapter identifier and title only when unique.
/// Text pagination is source-specific and must not be copied across sources.
OnlineChapter? matchingNovelChapter(OnlineChapter current, List<OnlineChapter> target) {
  final matches = target.where((chapter) =>
      chapter.id == current.id && chapter.title == current.title).toList();
  return matches.length == 1 ? matches.single : null;
}

/// Only compare editions already returned in this search. Never query a
/// different source to guess a match, or transfer a chapter or page.
Future<NovelSearchResult> preferredEdition(NovelSearchResult selected,
    Iterable<NovelSearchResult> results, NovelAccess access, OnlineShelfStore shelf) async {
  final book = selected.book;
  if (book == null || book.canonicalWorkId == null || !access.canRead(selected.source)) {
    return selected;
  }
  final candidates = <String, NovelSearchResult>{};
  for (final result in results) {
    final candidate = result.book;
    if (candidate == null || !matchesNovelWork(book, candidate) ||
        !access.canRead(result.source)) {
      continue;
    }
    // More than one edition from a single source is ambiguous.
    if (candidates.containsKey(result.source.key)) return selected;
    candidates[result.source.key] = result;
  }
  if (candidates.length < 2 || !candidates.containsKey(selected.source.key)) return selected;
  final ordered = [
    for (final source in access.sources)
      if (candidates[source.key] case final result?) result,
  ];
  NovelSearchResult? saved;
  for (final result in ordered) {
    final entry = await shelf.loadExact(result.source, result.book!);
    if (entry.chapterId == null) continue;
    if (result.source.key == selected.source.key) return selected;
    saved ??= result;
  }
  return saved ?? ordered.first;
}
