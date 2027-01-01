import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:venera/foundation/novel/metadata_scan.dart';
import 'package:venera/utils/io.dart' show FilePath, writeStringAtomic;

/// A bounded, stable logical page. It is independent of font size and device
/// width, so a saved page remains meaningful when the reader layout changes.
List<String> paginateNovel(String text, {int pageSize = 1800}) {
  if (pageSize < 2) throw ArgumentError.value(pageSize, 'pageSize');
  if (text.isEmpty) return const [];
  final pages = <String>[];
  var start = 0;
  while (start < text.length) {
    var end = start + pageSize;
    if (end >= text.length) {
      pages.add(text.substring(start));
      break;
    }
    final newline = text.lastIndexOf('\n', end - 1);
    if (newline >= start + pageSize ~/ 2) {
      end = newline + 1;
    } else {
      // Do not split a UTF-16 surrogate pair.
      final unit = text.codeUnitAt(end);
      if (unit >= 0xdc00 && unit <= 0xdfff) end--;
    }
    pages.add(text.substring(start, end));
    start = end;
  }
  return pages;
}

String decodeNovel(List<int> bytes) {
  if (bytes.length > NovelStore.maxBytes) {
    throw const FormatException('TXT exceeds the 5 MiB import limit');
  }
  var text = utf8.decode(bytes);
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  text = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (text.trim().isEmpty || text.contains('\u0000')) {
    throw const FormatException('TXT is empty or contains binary data');
  }
  return text;
}

class NovelBook {
  const NovelBook({
    required this.id,
    required this.title,
    required this.page,
    required this.favorite,
  });
  final String id;
  final String title;
  final int page;
  final bool favorite;

  NovelBook copyWith({int? page, bool? favorite}) => NovelBook(
        id: id,
        title: title,
        page: page ?? this.page,
        favorite: favorite ?? this.favorite,
      );

  Map<String, Object> toJson() => {
        'id': id,
        'title': title,
        'page': page,
        'favorite': favorite,
      };

  factory NovelBook.fromJson(Map<String, dynamic> json) => NovelBook(
        id: json['id'] as String,
        title: json['title'] as String,
        page: json['page'] as int,
        favorite: json['favorite'] as bool,
      );
}

/// Fixed diagnostic values; no path, record ID, title, or file contents.
enum NovelProbeType { directory, file, link, missing, other, unavailable }
enum NovelProbeExists { yes, no, unavailable }
enum NovelProbeEntry { exactFile, exactNonFile, nameOnly, absent, blocked, unavailable }

class NovelMetadataProbe {
  const NovelMetadataProbe(this.rootType, this.rootExists, this.metadataType, this.entry);
  final NovelProbeType rootType;
  final NovelProbeExists rootExists;
  final NovelProbeType metadataType;
  final NovelProbeEntry entry;
}

Future<NovelProbeType> _probeType(String path) async {
  try {
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.directory) return NovelProbeType.directory;
    if (type == FileSystemEntityType.file) return NovelProbeType.file;
    if (type == FileSystemEntityType.link) return NovelProbeType.link;
    if (type == FileSystemEntityType.notFound) return NovelProbeType.missing;
    return NovelProbeType.other;
  } catch (_) {
    return NovelProbeType.unavailable;
  }
}

/// Local-only storage, isolated from comic history, plugin scripts and sync.
/// Updating progress rewrites only metadata, not the entire novel text.
class NovelStore {
  NovelStore(this.directory);
  final Directory directory;
  // Serialize same-ID imports across stores using this app-managed path in
  // the current isolate. This does not lock other processes or external edits.
  static final _importTails = <String, Future<void>>{};
  static const maxBytes = 5 * 1024 * 1024;
  static final _validId = RegExp(r'^[0-9a-f]{64}$');

  File _file(String id, String extension) {
    if (!_validId.hasMatch(id)) throw const FormatException('Invalid book ID');
    return File(FilePath.join(directory.path, '$id.$extension'));
  }

  Future<List<NovelBook>> listBooks() async {
    await directory.create(recursive: true);
    final books = <NovelBook>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      books.add(await _readMetadata(entity));
    }
    books.sort(_compareBooks);
    return books;
  }

  Future<NovelBook> _readMetadata(File file) async =>
      _parseMetadata(file, await file.readAsString());

  NovelBook _parseMetadata(File file, String text) {
    final book = NovelBook.fromJson(
      jsonDecode(text) as Map<String, dynamic>,
    );
    if (file.path != _file(book.id, 'json').path) {
      throw const FormatException('Book ID does not match metadata file');
    }
    return book;
  }

  int _compareBooks(NovelBook a, NovelBook b) {
    if (a.favorite != b.favorite) return a.favorite ? -1 : 1;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  /// Partial, read-only result for a shelf that can display item diagnostics.
  /// The existing listBooks API remains strict.
  Future<NovelScanResult<NovelBook>> scanBooks() =>
      // The recovery view bounds a single record read to the existing 5 MiB
      // TXT limit; strict listBooks and the persisted schema are unchanged.
      scanNovelMetadata(directory, _parseMetadata, _compareBooks,
        maxRecordBytes: maxBytes);

  /// Read-only presence check of a just-imported record. Never creates or
  /// reads a file, follows entry links, or enumerates a rejected root.
  Future<NovelMetadataProbe> probeImportedMetadata(String id) async {
    final expected = _file(id, 'json');
    final rootType = await _probeType(directory.path);
    var exists = NovelProbeExists.unavailable;
    try {
      exists = await directory.exists() ? NovelProbeExists.yes : NovelProbeExists.no;
    } catch (_) {
      // Fixed unavailable status only.
    }
    if (rootType != NovelProbeType.directory) {
      return NovelMetadataProbe(rootType, exists, NovelProbeType.unavailable,
        NovelProbeEntry.blocked);
    }
    final metadataType = await _probeType(expected.path);
    var entry = NovelProbeEntry.absent;
    try {
      await for (final candidate in directory.list(followLinks: false)) {
        if (!candidate.path.endsWith('.json')) continue;
        if (candidate.path == expected.path) {
          entry = candidate is File ? NovelProbeEntry.exactFile : NovelProbeEntry.exactNonFile;
          break;
        }
        if (candidate.uri.pathSegments.lastWhere(
          (segment) => segment.isNotEmpty, orElse: () => '',
        ) == '$id.json') {
          entry = NovelProbeEntry.nameOnly;
        }
      }
    } catch (_) {
      entry = NovelProbeEntry.unavailable;
    }
    return NovelMetadataProbe(rootType, exists, metadataType, entry);
  }

  Future<NovelBook> importBook(String title, List<int> bytes) async {
    final text = decodeNovel(bytes);
    final id = sha256.convert(utf8.encode(text)).toString();
    final key = _file(id, 'json').absolute.path;
    final previous = _importTails[key] ?? Future<void>.value();
    final done = Completer<void>();
    _importTails[key] = done.future;
    await previous;
    try {
      return await _importDecoded(title, text, id);
    } finally {
      done.complete();
      if (identical(_importTails[key], done.future)) _importTails.remove(key);
    }
  }

  Future<NovelBook> _importDecoded(String title, String text, String id) async {
    await directory.create(recursive: true);
    final metadata = _file(id, 'json');
    final metadataType =
        await FileSystemEntity.type(metadata.path, followLinks: false);
    if (metadataType != FileSystemEntityType.notFound &&
        metadataType != FileSystemEntityType.file) {
      throw const FormatException('Invalid book metadata file');
    }
    if (metadataType == FileSystemEntityType.file) {
      final saved = NovelBook.fromJson(
        jsonDecode(await metadata.readAsString()) as Map<String, dynamic>,
      );
      if (saved.id != id) {
        throw const FormatException('Book ID does not match metadata file');
      }
      // The original bytes supplied again can repair missing content without
      // rewriting metadata or changing the favorite/progress/title.
      await _ensureImportText(id, text);
      return saved;
    }
    final book = NovelBook(
      id: id,
      title: title.trim().isEmpty ? 'Untitled' : title.trim(),
      page: 0,
      favorite: false,
    );
    await _ensureImportText(id, text);
    await save(book);
    return book;
  }

  Future<void> _ensureImportText(String id, String text) async {
    final file = _file(id, 'txt');
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      await writeStringAtomic(file.path, text);
      return;
    }
    // Never silently replace an existing conflicting file, symlink or
    // unexpected directory. A user can recover such content independently.
    if (type != FileSystemEntityType.file ||
        await file.length() > maxBytes ||
        sha256.convert(await file.readAsBytes()).toString() != id) {
      throw const FormatException('Existing novel text does not match the import');
    }
  }

  Future<List<String>> readPages(NovelBook book) async =>
      paginateNovel(await _file(book.id, 'txt').readAsString());

  Future<void> save(NovelBook book) async {
    await directory.create(recursive: true);
    await writeStringAtomic(_file(book.id, 'json').path, jsonEncode(book.toJson()));
  }
}
