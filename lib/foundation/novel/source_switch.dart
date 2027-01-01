import 'package:venera/foundation/novel/online.dart';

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
