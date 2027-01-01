import 'dart:convert';
import 'dart:io';

import 'package:venera/utils/io.dart' show FilePath, writeStringAtomic;

const maxNovelCatalogBytes = 256 * 1024;
const _maxSources = 200;
final _sourceKey = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$');
final _version = RegExp(r'^\d+\.\d+\.\d+$');
final _date = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final _dnsLabel = RegExp(r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$');
final _letters = RegExp(r'[a-zA-Z]');

/// A source descriptor is not executable code and never authorizes networking.
/// In particular, "active" describes the repository's review, not user consent.
class NovelSourceDescriptor {
  const NovelSourceDescriptor({
    required this.key,
    required this.name,
    required this.version,
    required this.catalogUrl,
    required this.format,
    required this.rightsUrl,
    required this.status,
    required this.lastReviewed,
  });

  final String key;
  final String name;
  final String version;
  final Uri catalogUrl;
  final String format;
  final Uri rightsUrl;
  final String status;
  final String lastReviewed;

  /// Stored descriptors remain visible after their review expires. Their
  /// network actions must stay disabled until a fresh catalog is imported.
  bool isReviewCurrent({DateTime? today}) {
    final now = today ?? DateTime.now();
    final day = DateTime.utc(now.year, now.month, now.day);
    final reviewed = _parseReview(lastReviewed);
    return !reviewed.isAfter(day) && day.difference(reviewed).inDays <= 90;
  }

  bool canAccess({DateTime? today}) =>
      status == 'active' && isReviewCurrent(today: today);

  Map<String, Object> toJson() => {
        'key': key,
        'name': name,
        'version': version,
        'catalogUrl': catalogUrl.toString(),
        'format': format,
        'rightsUrl': rightsUrl.toString(),
        'status': status,
        'checkMode': 'manual',
        'lastReviewed': lastReviewed,
      };
}

String _field(Map<String, dynamic> entry, String key, int limit) {
  final value = entry[key];
  if (value is! String || value.isEmpty || value.length > limit ||
      value != value.trim() || value.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
    throw FormatException('Invalid source field: $key');
  }
  return value;
}

Uri validateNovelUrl(String value) {
  final uri = Uri.tryParse(value);
  if (value.length > 2048 || value.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
      uri == null || uri.scheme != 'https' || !uri.hasAuthority ||
      uri.userInfo.isNotEmpty || uri.authority.contains('@') ||
      uri.hasFragment || uri.hasQuery || uri.port != 443 ||
      value.contains(RegExp(r'\s|\\'))) {
    throw const FormatException('Use HTTPS without credentials, query or fragment');
  }
  final labels = uri.host.split('.');
  if (labels.length < 2 || labels.any((label) => !_dnsLabel.hasMatch(label)) ||
      !_letters.hasMatch(labels.last) ||
      ['localhost', 'local', 'internal', 'test', 'invalid'].contains(labels.last.toLowerCase())) {
    throw const FormatException('Use a public DNS hostname, not a local name or IP');
  }
  return uri;
}

DateTime _parseReview(String value) {
  if (!_date.hasMatch(value)) throw const FormatException('Invalid review date');
  final parsed = DateTime.tryParse(value);
  if (parsed == null || parsed.year < 1 || parsed.toIso8601String().substring(0, 10) != value) {
    throw const FormatException('Invalid review date');
  }
  return DateTime.utc(parsed.year, parsed.month, parsed.day);
}

List<NovelSourceDescriptor> decodeNovelCatalog(List<int> bytes, {DateTime? today}) =>
    _decodeNovelCatalog(bytes, today: today, allowExpiredForDisplay: false);

List<NovelSourceDescriptor> _decodeNovelCatalog(List<int> bytes,
    {DateTime? today, required bool allowExpiredForDisplay}) {
  if (bytes.length > maxNovelCatalogBytes) {
    throw const FormatException('Catalog exceeds 256 KiB');
  }
  final data = jsonDecode(utf8.decode(bytes));
  if (data is! Map<String, dynamic> ||
      data.keys.any((key) => key != 'schemaVersion' && key != 'sources') ||
      data['schemaVersion'] is! int || data['schemaVersion'] != 1 ||
      data['sources'] is! List) {
    throw const FormatException('Expected novel catalog schema 1');
  }
  final entries = data['sources'] as List<dynamic>;
  if (entries.length > _maxSources) throw const FormatException('Too many sources');
  final now = today ?? DateTime.now();
  final day = DateTime.utc(now.year, now.month, now.day);
  final seen = <String>{};
  final sources = <NovelSourceDescriptor>[];
  const fields = {'key', 'name', 'version', 'catalogUrl', 'format',
    'rightsUrl', 'status', 'checkMode', 'lastReviewed'};
  for (final entry in entries) {
    if (entry is! Map<String, dynamic> ||
        entry.length != fields.length || entry.keys.any((key) => !fields.contains(key))) {
      throw const FormatException('Invalid source descriptor fields');
    }
    final key = _field(entry, 'key', 80);
    final name = _field(entry, 'name', 200);
    final version = _field(entry, 'version', 40);
    final format = _field(entry, 'format', 16);
    final status = _field(entry, 'status', 16);
    final reviewed = _field(entry, 'lastReviewed', 10);
    final date = _parseReview(reviewed);
    if (!_sourceKey.hasMatch(key) || !seen.add(key) ||
        !_version.hasMatch(version) ||
        !['opds1', 'opds2', 'chapter-json'].contains(format) ||
        !['active', 'disabled'].contains(status) ||
        entry['checkMode'] != 'manual' || date.isAfter(day) ||
        (!allowExpiredForDisplay && status == 'active' && day.difference(date).inDays > 90)) {
      throw const FormatException('Invalid or stale source descriptor');
    }
    sources.add(NovelSourceDescriptor(
      key: key, name: name, version: version,
      catalogUrl: validateNovelUrl(_field(entry, 'catalogUrl', 2048)),
      format: format, rightsUrl: validateNovelUrl(_field(entry, 'rightsUrl', 2048)),
      status: status, lastReviewed: reviewed,
    ));
  }
  return List.unmodifiable(sources);
}

/// Compare canonical descriptors, including review date and access status.
String? novelCatalogConflict(List<NovelSourceDescriptor> existing,
    List<NovelSourceDescriptor> incoming) {
  final byKey = {for (final source in existing) source.key: source};
  for (final source in incoming) {
    final old = byKey[source.key];
    if (old != null && jsonEncode(old.toJson()) != jsonEncode(source.toJson())) {
      return source.key;
    }
  }
  return null;
}

/// Catalog storage is separate from the book database. Replacement is atomic,
/// and rejected inputs leave the last successfully imported catalog unchanged.
class NovelCatalogStore {
  NovelCatalogStore(Directory novelDirectory)
      : file = File(FilePath.join(novelDirectory.path, 'catalog', 'index.json'));

  final File file;

  // Serialize writes across store instances in this isolate. A failed write
  // does not poison the queue, and completed paths are removed from it.
  static final _pending = <String, Future<void>>{};

  Future<T> _mutate<T>(Future<T> Function() operation) {
    final key = file.absolute.path;
    final previous = _pending[key] ?? Future<void>.value();
    final result = previous.then((_) => operation());
    final tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _pending[key] = tail;
    return result.whenComplete(() {
      if (identical(_pending[key], tail)) _pending.remove(key);
    });
  }

  Future<List<NovelSourceDescriptor>> load({DateTime? today}) async {
    if (!await file.exists()) return const [];
    if (await file.length() > maxNovelCatalogBytes) {
      throw const FormatException('Catalog exceeds 256 KiB');
    }
    // Local storage may have been valid when imported but expire later.
    // Keep its original metadata, including review dates; never treat an
    // expired source as reviewed or weaken the strict import/network decoder.
    return _decodeNovelCatalog(await file.readAsBytes(), today: today,
        allowExpiredForDisplay: true);
  }

  Future<void> replace(List<int> bytes, {DateTime? today}) => _mutate(() async {
    final sources = decodeNovelCatalog(bytes, today: today);
    await _save(sources, today: today, preserveExpired: false);
  });

  Future<void> merge(List<int> bytes, {DateTime? today}) => _mutate(() async {
    final incoming = decodeNovelCatalog(bytes, today: today);
    final existing = await load(today: today);
    final conflict = novelCatalogConflict(existing, incoming);
    if (conflict != null) {
      throw FormatException('Source conflict: $conflict. No sources added.');
    }
    final keys = existing.map((source) => source.key).toSet();
    final additions = incoming.where((source) => !keys.contains(source.key));
    if (additions.isEmpty) return;
    await _save([...existing, ...additions], today: today, preserveExpired: true);
  });

  /// Remove only the descriptor the user confirmed. If another action has
  /// replaced it with different data, require fresh confirmation instead of
  /// deleting the updated source. Book storage is deliberately untouched.
  Future<bool> remove(NovelSourceDescriptor selected, {DateTime? today}) =>
      _mutate(() async {
        final existing = await load(today: today);
        final matches = existing.where((source) => source.key == selected.key);
        if (matches.isEmpty) return false;
        if (novelCatalogConflict(existing, [selected]) != null) {
          throw const FormatException('Source has changed. Confirm removal again.');
        }
        await _save(existing.where((s) => s.key != selected.key).toList(),
            today: today, preserveExpired: true);
        return true;
      });

  Future<void> _save(List<NovelSourceDescriptor> sources,
      {DateTime? today, required bool preserveExpired}) async {
    final encoded = jsonEncode({
      'schemaVersion': 1,
      'sources': sources.map((source) => source.toJson()).toList(),
    });
    // Canonicalizing a malformed or unusual URI must not expand beyond limits.
    // Only the existing on-disk portion may be stale. Incoming bytes have
    // already passed the strict decoder. Check the combined size and count.
    _decodeNovelCatalog(utf8.encode(encoded), today: today,
        allowExpiredForDisplay: preserveExpired);
    await file.parent.create(recursive: true);
    await writeStringAtomic(file.path, encoded);
  }
}
