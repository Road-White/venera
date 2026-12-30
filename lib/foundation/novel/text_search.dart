const novelQueryLimit = 128;
const novelResultLimit = 100;

typedef NovelHit = ({int first, int last, String excerpt});
typedef NovelResults = ({List<NovelHit> hits, bool truncated});

/// Literal, case-insensitive, non-overlapping matches in reading order.
/// Keep only a short unmatched suffix between pages, never a joined full book.
Future<NovelResults> searchNovelText(
  List<String> pages,
  String input, {
  bool Function()? cancelled,
}) async {
  final hits = <NovelHit>[];
  final query = input.trim();
  if (query.isEmpty || query.length > novelQueryLimit) {
    return (hits: hits, truncated: false);
  }
  final pattern = RegExp(
    RegExp.escape(query),
    caseSensitive: false,
    unicode: true,
  );
  var tail = '';
  for (var i = 0; i < pages.length; i++) {
    if (i > 0 && i % 64 == 0) {
      await Future<void>.delayed(Duration.zero);
      if (cancelled?.call() == true) break;
    }
    final window = tail + pages[i];
    var consumed = 0;
    for (final match in pattern.allMatches(window)) {
      if (hits.length == novelResultLimit) return (hits: hits, truncated: true);
      var first = i;
      var offset = match.start - tail.length;
      while (offset < 0 && first > 0) {
        offset += pages[--first].length;
      }
      var start = (match.start - 24).clamp(0, match.start);
      var end = (match.end + 24).clamp(match.end, window.length);
      if (_low(window, start)) start++;
      if (_low(window, end)) end--;
      final excerpt = window
          .substring(start, end)
          .replaceAll(RegExp(r'\s+'), ' ');
      hits.add((first: first, last: i, excerpt: excerpt));
      consumed = match.end;
    }
    var keep = (window.length - query.length + 1).clamp(
      consumed,
      window.length,
    );
    if (_low(window, keep)) keep++;
    tail = window.substring(keep);
  }
  return (hits: hits, truncated: false);
}

bool _low(String text, int index) =>
    index < text.length && (text.codeUnitAt(index) & 0xfc00) == 0xdc00;
