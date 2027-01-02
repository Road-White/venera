import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/book_metadata.dart';
import 'package:venera/foundation/novel/metadata_scan.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
import 'package:venera/utils/io.dart' show FilePath, writeStringAtomic;

part 'classics_recovery.dart';

final _bookId = RegExp(r'^[a-zA-Z0-9_-]{1,100}$');
final _sourceKey = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,79}$');

class OnlineShelfEntry {
  const OnlineShelfEntry({required this.sourceKey, required this.origin,
    required this.book, this.chapterId, this.page = 0, this.favorite = false});
  final String sourceKey;
  final Uri origin;
  final OnlineNovel book;
  final String? chapterId;
  final int page;
  final bool favorite;

  String get id => sha256.convert(utf8.encode(jsonEncode([
    sourceKey, origin.toString(), book.id,
  ]))).toString();

  OnlineShelfEntry copyWith({String? chapterId, int? page, bool? favorite}) =>
    OnlineShelfEntry(sourceKey: sourceKey, origin: origin, book: book,
      chapterId: chapterId ?? this.chapterId, page: page ?? this.page,
      favorite: favorite ?? this.favorite);

  Map<String, Object?> toJson() => {
    'sourceKey': sourceKey, 'origin': origin.toString(), 'bookId': book.id,
    'title': book.title, 'author': book.author, 'chaptersUrl': book.chaptersUrl.toString(),
    'chapterId': chapterId, 'page': page, 'favorite': favorite,
    ...book.metadata.toJson(),
  };

  factory OnlineShelfEntry.fromJson(Map<String, dynamic> data) {
    final key = data['sourceKey'], id = data['bookId'], chapter = data['chapterId'];
    final title = data['title'], author = data['author'];
    final page = data['page'], favorite = data['favorite'];
    if (data.keys.any((key) => !const {'sourceKey', 'origin', 'bookId', 'title', 'author', 'chaptersUrl', 'chapterId', 'page', 'favorite', ...NovelBookMetadata.fields}.contains(key)) || !data.containsKey('chapterId') || key is! String || !_sourceKey.hasMatch(key) ||
        id is! String || !_bookId.hasMatch(id) ||
        (chapter != null && (chapter is! String || !_bookId.hasMatch(chapter))) ||
        title is! String || title.trim().isEmpty || title.length > 300 ||
        author is! String || author.trim().isEmpty || author.length > 200 ||
        page is! int || page < 0 || page > 100000 || favorite is! bool ||
        (chapter == null && page != 0) ||
        data['origin'] is! String || data['chaptersUrl'] is! String) {
      throw const FormatException('Invalid online shelf metadata');
    }
    final origin = validateNovelUrl(data['origin'] as String);
    final chapters = sameOriginTextUrl(origin, data['chaptersUrl'] as String);
    if (chapters == null) throw const FormatException('Invalid saved chapter URL');
    return OnlineShelfEntry(sourceKey: key, origin: origin,
      book: OnlineNovel(id, title, author, chapters,
        metadata: NovelBookMetadata.decode(data, origin)),
      chapterId: chapter as String?, page: page, favorite: favorite);
  }

  /// A saved title never grants access to a removed or differently configured source.
  NovelSourceDescriptor resolveSource(List<NovelSourceDescriptor> sources, {DateTime? today}) {
    for (final source in sources) {
      if (source.key == sourceKey && source.catalogUrl == origin &&
          source.canAccess(today: today) && source.format == 'chapter-json') return source;
    }
    throw const FormatException('Online book source is missing, disabled, expired or changed');
  }
}

/// An explicit chapter tap bypasses this default. A missing chapter is
/// never an instruction to restart the book and overwrite the saved page.
OnlineChapter? resumeChapter(OnlineShelfEntry entry, List<OnlineChapter> chapters) {
  if (entry.chapterId == null) return chapters.firstOrNull;
  return chapters.where((chapter) => chapter.id == entry.chapterId).singleOrNull;
}

bool sameOnlineEdition(OnlineNovel a, OnlineNovel b) =>
    a.id == b.id && a.title == b.title && a.author == b.author &&
    a.chaptersUrl == b.chaptersUrl && a.canonicalWorkId == b.canonicalWorkId;

/// Metadata only: no chapter text, token, or automatic requests are stored.
class OnlineShelfStore {
  OnlineShelfStore(Directory novelDirectory)
    : directory = Directory(FilePath.join(novelDirectory.path, 'online-shelf'));
  final Directory directory;
  static const _maxEntryBytes = 16384;

  File _file(OnlineShelfEntry entry) =>
    File(FilePath.join(directory.path, '${entry.id}.json'));

  Future<OnlineShelfEntry> load(NovelSourceDescriptor source, OnlineNovel book) =>
      _load(source, book, exact: false);

  /// Automatic access cannot silently apply saved progress to a new edition
  /// with a recycled ID. Keep the legacy metadata-refresh API independent.
  Future<OnlineShelfEntry> loadExact(NovelSourceDescriptor source, OnlineNovel book) =>
      _load(source, book, exact: true);

  Future<OnlineShelfEntry> _load(NovelSourceDescriptor source, OnlineNovel book,
      {required bool exact}) async {
    final initial = OnlineShelfEntry(sourceKey: source.key, origin: source.catalogUrl,
      book: book);
    final saved = exact ? await lookupExact(source, book) :
        (await _file(initial).exists() ? await _read(_file(initial)) : null);
    if (saved == null) return initial;
    if (saved.id != initial.id) throw const FormatException('Online shelf identity mismatch');
    return OnlineShelfEntry(sourceKey: initial.sourceKey, origin: initial.origin,
      book: book, chapterId: saved.chapterId, page: saved.page, favorite: saved.favorite);
  }

  Future<OnlineShelfEntry> _read(File file) async {
    if (await file.length() > _maxEntryBytes) throw const FormatException('Online shelf entry too large');
    return _parseMetadata(file, await file.readAsString());
  }

  OnlineShelfEntry _parseMetadata(File file, String text) {
    final entry = OnlineShelfEntry.fromJson(jsonDecode(text) as Map<String, dynamic>);
    if (_file(entry).path != file.path) throw const FormatException('Online shelf identity mismatch');
    return entry;
  }

  Future<List<OnlineShelfEntry>> list() async {
    if (!await directory.exists()) return [];
    final entries = <OnlineShelfEntry>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is File && entity.path.endsWith('.json')) entries.add(await _read(entity));
    }
    entries.sort(_compareEntries);
    return entries;
  }

  int _compareEntries(OnlineShelfEntry a, OnlineShelfEntry b) {
    if (a.favorite != b.favorite) return a.favorite ? -1 : 1;
    return a.book.title.toLowerCase().compareTo(b.book.title.toLowerCase());
  }

  /// Partial, read-only result; keep list() strict for existing callers.
  Future<NovelScanResult<OnlineShelfEntry>> scanEntries() =>
      scanNovelMetadata(directory, _parseMetadata, _compareEntries,
        maxRecordBytes: _maxEntryBytes);

  static Future<void> _pending = Future.value();

  static Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _pending.then((_) => operation());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  /// Unlike loadExact, absence never produces an unsaved placeholder.
  Future<OnlineShelfEntry?> lookupExact(NovelSourceDescriptor source, OnlineNovel book) =>
      _persisted(source, book);

  Future<OnlineShelfEntry?> _persisted(NovelSourceDescriptor source, OnlineNovel book) async {
    final parent = await FileSystemEntity.type(directory.path, followLinks: false);
    if (parent == FileSystemEntityType.notFound) return null;
    if (parent != FileSystemEntityType.directory) throw const FormatException('Invalid shelf');
    final file = _file(OnlineShelfEntry(sourceKey: source.key, origin: source.catalogUrl, book: book));
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file) throw const FormatException('Invalid shelf file');
    final saved = await _read(file);
    if (!sameOnlineEdition(saved.book, book)) throw const FormatException('Saved edition changed');
    return saved;
  }

  /// Serialize the check AND creation with progress/favorite writes. Never
  /// rewrite an existing entry using stale data held by a details page.
  Future<void> ensureAdded(NovelSourceDescriptor source, OnlineNovel book) =>
      _serialize(() async {
        if (await _persisted(source, book) != null) return;
        await _write(OnlineShelfEntry(sourceKey: source.key, origin: source.catalogUrl, book: book));
      });

  Future<void> save(OnlineShelfEntry entry) => _serialize(() => _write(entry));

  Future<void> _write(OnlineShelfEntry entry) async {
    final validated = OnlineShelfEntry.fromJson(entry.toJson());
    final data = jsonEncode(validated.toJson());
    if (utf8.encode(data).length > _maxEntryBytes) throw const FormatException('Online shelf entry too large');
    await directory.create(recursive: true);
    await writeStringAtomic(_file(validated).path, data);
  }
}
