import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/utils/io.dart' show FilePath, writeStringAtomic;

/// A valid reservation without an active owner in the app isolate.
class InterruptedOpdsImport implements Exception {
  const InterruptedOpdsImport();
  @override
  String toString() => 'Import interrupted. Check Bookshelf before retrying.';
}

/// A URL is only a local lookup key. It never confers network permission.
/// Keep the index outside the metadata scan, and store no URLs or titles.
class OpdsShelf {
  OpdsShelf(this.store);
  final NovelStore store;
  static const _limit = 1024;
  static final _digest = RegExp(r'^[0-9a-f]{64}$');
  File get _file =>
      File(FilePath.join(store.directory.path, 'opds-links', 'index.json'));

  String _key(NovelSourceDescriptor source, OpdsPublication publication) {
    final url = publication.openTextUrl;
    if (source.format != 'opds2' ||
        url == null ||
        sameOriginTextUrl(source.catalogUrl, url.toString()) != url) {
      throw const FormatException('Invalid OPDS identity');
    }
    return sha256
        .convert(
          utf8.encode(
            jsonEncode([
              source.key,
              source.catalogUrl.toString(),
              url.toString(),
            ]),
          ),
        )
        .toString();
  }

  String _encode(Map<String, String> links) => jsonEncode({
    'version': 1,
    'links': links,
    'checksum': sha256.convert(utf8.encode(jsonEncode(links))).toString(),
  });

  Future<Map<String, String>> _read() async {
    final file = _file;
    final parent = await FileSystemEntity.type(
      file.parent.path,
      followLinks: false,
    );
    if (parent == FileSystemEntityType.notFound) return {};
    if (parent != FileSystemEntityType.directory) {
      throw const FormatException('Invalid OPDS folder');
    }
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return {};
    if (type != FileSystemEntityType.file || await file.length() > 160 * 1024) {
      throw const FormatException('Invalid OPDS index');
    }
    final text = await file.readAsString();
    final links = Map<String, String>.from(jsonDecode(text)['links'] as Map);
    if (links.length > _limit ||
        _encode(links) != text ||
        links.entries.any(
          (e) =>
              !_digest.hasMatch(e.key) ||
              (e.value != 'pending' && !_digest.hasMatch(e.value)),
        )) {
      throw const FormatException('Damaged OPDS index');
    }
    return links;
  }

  Future<NovelBook?> lookup(
    NovelSourceDescriptor source,
    OpdsPublication publication,
  ) async {
    if (publication.openTextUrl == null) return null;
    final key = _key(source, publication);
    final id = (await _read())[key];
    if (id == 'pending' && !_active.contains(key)) {
      throw const InterruptedOpdsImport();
    }
    if (id == null) return null;
    return _verified(id);
  }

  Future<NovelBook> _verified(String id) {
    if (id == 'pending') {
      throw const FormatException('Unconfirmed import. Check Bookshelf first.');
    }
    return store.verifiedBook(id);
  }

  // All stores in the app isolate share ownership, including while the
  // network callback runs outside the index write queue.
  static final _active = <String>{};
  static Future<void> _tail = Future.value();
  static Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _tail.then((_) => operation());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> _write(Map<String, String> links) async {
    await _file.parent.create(recursive: true);
    await writeStringAtomic(_file.path, _encode(links));
  }

  /// Reserve before fetching. A concurrent second tap or interrupted commit
  /// cannot silently download again. Network work runs outside the write queue.
  Future<({NovelBook book, bool linked})> obtain(
    NovelSourceDescriptor source,
    OpdsPublication publication,
    Future<NovelBook> Function() acquire, {
    bool retryInterrupted = false,
  }) async {
    final key = _key(source, publication);
    if (!_active.add(key)) throw const FormatException('Import already active');
    try {
      return await _obtain(key, acquire, retryInterrupted);
    } finally {
      _active.remove(key);
    }
  }

  Future<({NovelBook book, bool linked})> _obtain(
    String key,
    Future<NovelBook> Function() acquire,
    bool retryInterrupted,
  ) async {
    final existing = await _serialize(() async {
      final links = await _read();
      if (retryInterrupted) {
        // Never delete a reservation or turn a stale dialog into a new import.
        if (!links.containsKey(key)) {
          throw const FormatException('Reservation missing');
        }
        return links[key] == 'pending' ? null : links[key];
      }
      if (links.containsKey(key)) return links[key];
      if (links.length >= _limit) {
        throw const FormatException('OPDS index full');
      }
      await _write(links..[key] = 'pending');
      return null;
    });
    if (existing != null) {
      return (book: await _verified(existing), linked: true);
    }
    Future<void> finish(String? id) => _serialize(() async {
      final links = await _read();
      if (links[key] != 'pending') {
        throw const FormatException('OPDS reservation lost');
      }
      if (id == null) {
        links.remove(key);
      } else {
        links[key] = id;
      }
      await _write(links);
    });
    final NovelBook book;
    try {
      book = await acquire();
    } catch (_) {
      if (!retryInterrupted) await finish(null);
      rethrow;
    }
    try {
      await finish(book.id);
      return (book: book, linked: true);
    } catch (_) {
      // Import already committed. Do not report it as failed or retry it.
      return (book: book, linked: false);
    }
  }
}
