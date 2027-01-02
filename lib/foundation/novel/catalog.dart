import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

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

/// A local grant belongs to one canonical descriptor and one enable action.
/// Its random revision prevents a late result surviving revoke + re-enable.
class NovelAccess {
  const NovelAccess(this.sources, this.grants);
  final List<NovelSourceDescriptor> sources;
  final Map<String, String> grants;

  static String fingerprint(NovelSourceDescriptor source) =>
      sha256.convert(utf8.encode(jsonEncode(source.toJson()))).toString();

  String? revision(NovelSourceDescriptor source) =>
      source.canAccess() && (source.format == 'chapter-json' || source.format == 'opds2')
          ? grants[fingerprint(source)] : null;

  // Original 32-hex revisions remain metadata-only. The prefix is local,
  // checksummed and never accepted by the source JSON decoder.
  bool canRead(NovelSourceDescriptor source) =>
      revision(source)?.startsWith('read:') == true;

  bool allows(NovelSourceDescriptor source) => revision(source) != null;
  List<NovelSourceDescriptor> get enabled => sources.where(allows).toList();

  bool retains(NovelAccess previous, NovelSourceDescriptor source) =>
      allows(source) && revision(source) == previous.revision(source);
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

  File get _accessFile => File(FilePath.join(file.parent.path, 'access-v1.json'));
  static const _accessLimit = 24 * 1024;

  String _encode(Map<String, String> grants) => jsonEncode({
    'version': 1, 'grants': grants,
    'checksum': sha256.convert(utf8.encode(jsonEncode(grants))).toString(),
  });

  Future<Map<String, String>> _readGrants(List<NovelSourceDescriptor> sources) async {
    final access = _accessFile;
    if (!await access.exists() || await access.length() > _accessLimit) return {};
    try {
      final text = utf8.decode(await access.readAsBytes());
      final data = jsonDecode(text);
      if (data is! Map || data['grants'] is! Map) return {};
      final raw = data['grants'] as Map;
      if (raw.length > _maxSources || raw.values.any((v) =>
          v is! String || !RegExp(r'^(?:read:)?[a-f0-9]{32}$').hasMatch(v))) {
        return {};
      }
      final grants = Map<String, String>.from(raw);
      if (_encode(grants) != text) return {};
      final valid = sources.where((s) => s.canAccess()).map(NovelAccess.fingerprint).toSet();
      grants.removeWhere((key, _) => !valid.contains(key));
      return grants;
    } on FormatException {
      return {};
    }
  }

  Future<NovelAccess> access() => _mutate(() async {
    final sources = await load();
    return NovelAccess(sources, await _readGrants(sources));
  });

  Future<void> setEnabled(NovelSourceDescriptor selected, bool enabled, {bool reading = false}) => _mutate(() async {
    final sources = await load();
    final id = NovelAccess.fingerprint(selected);
    final grants = await _readGrants(sources);
    if (enabled) {
      if (!selected.canAccess() || !['chapter-json', 'opds2'].contains(selected.format) ||
          !sources.any((s) => NovelAccess.fingerprint(s) == id)) {
        throw const FormatException('Source changed or unavailable');
      }
      final random = Random.secure();
      grants[id] = (reading ? 'read:' : '') + List.generate(16, (_) =>
        random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    } else {
      grants.remove(id);
    }
    await writeStringAtomic(_accessFile.path, _encode(grants));
  });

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
    // Prune before committing the catalog. Even a crash between renames can
    // only lose consent, never transfer it to a removed/re-imported source.
    if (await _accessFile.exists()) {
      Map<String, String> grants;
      try {
        grants = await _readGrants(await load(today: today));
      } on FormatException {
        // A fresh replacement can repair a damaged catalog, never its consent.
        grants = {};
      }
      final retained = sources.map(NovelAccess.fingerprint).toSet();
      grants.removeWhere((id, _) => !retained.contains(id));
      await writeStringAtomic(_accessFile.path, _encode(grants));
    }
    await writeStringAtomic(file.path, encoded);
  }
}

/// A single reading session cannot silently inherit a later re-authorization.
class ReadingGrant {
  ReadingGrant._(this.store, this.source, this._snapshot);
  final NovelCatalogStore store;
  final NovelSourceDescriptor source;
  final NovelAccess _snapshot;

  static Future<ReadingGrant> open(NovelCatalogStore store, NovelSourceDescriptor source) async {
    final snapshot = await store.access();
    if (!snapshot.canRead(source)) throw const ReadingAccessRequired();
    return ReadingGrant._(store, source, snapshot);
  }

  Future<void> check(NovelSourceDescriptor target) async {
    if (NovelAccess.fingerprint(target) != NovelAccess.fingerprint(source) ||
        !(await store.access()).retains(_snapshot, source)) {
      throw const ReadingAccessRequired();
    }
  }

  Future<T> request<T>(NovelSourceDescriptor target, bool Function() active,
      Future<T> Function() fetch) async {
    await check(target);
    if (!active()) throw const ReadingAccessRequired();
    final result = await fetch();
    await check(target);
    if (!active()) throw const ReadingAccessRequired();
    return result;
  }
}

class ReadingAccessRequired implements Exception {
  const ReadingAccessRequired();
  @override
  String toString() => 'Enable reading in Source management. / 请在书源管理中启用阅读。';
}
