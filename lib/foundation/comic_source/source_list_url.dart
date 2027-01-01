/// Resolve an entry relative to the index URL that produced the entry,
/// not the saved preference or the text currently being edited.
String resolveComicSourceListEntryUrl(
  String loadedListUrl, {
  Object? explicitUrl,
  Object? fileName,
}) {
  bool isNetworkUrl(Uri? uri) =>
      uri != null &&
      const ['http', 'https', 'ftp'].contains(uri.scheme) &&
      uri.host.isNotEmpty;

  final explicit = explicitUrl is String ? Uri.tryParse(explicitUrl) : null;
  if (isNetworkUrl(explicit)) return explicitUrl as String;

  final base = Uri.tryParse(loadedListUrl);
  if (!isNetworkUrl(base) || fileName is! String || fileName.trim().isEmpty) {
    throw const FormatException('Invalid comic source list entry URL');
  }
  final resolved = base!.resolve(fileName);
  if (!isNetworkUrl(resolved)) {
    throw const FormatException('Invalid comic source list entry URL');
  }
  return resolved.toString();
}
