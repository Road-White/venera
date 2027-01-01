import 'comic_source.dart';

/// Keeps temporary search filter selections scoped to a single comic source.
/// A reloaded source uses new search metadata; never reuse old schema values.
class SearchOptionSelection {
  final _selections = <String, (SearchPageData, List<String>)>{};

  List<String> forSource(String key, SearchPageData data) {
    final entry = _selections[key];
    if (entry != null && identical(entry.$1, data)) return entry.$2;
    final values = (data.searchOptions ?? [])
        .map((option) => option.defaultValue)
        .toList();
    _selections[key] = (data, values);
    return values;
  }

  /// A result page gets its own copy, not the search page's mutable options.
  void seed(String key, SearchPageData data, List<String>? values) {
    final defaults = forSource(key, data);
    if (values != null && values.length == defaults.length) {
      _selections[key] = (data, List<String>.of(values));
    }
  }
}
