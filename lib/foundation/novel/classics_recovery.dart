part of 'online_shelf.dart';

/// Narrow, offline bridge between two reviewed immutable catalog snapshots.
/// A saved entry has no text URL. Only these two identical, pinned TOCs
/// establish that 'complete' still points at the same edition.
class ClassicsRecovery {
  static const _base =
      'https://raw.githubusercontent.com/Road-White/venera-novel-configs';
  static const _old = 'ee04d06fc0800b8f804c67b70e600f9a2b7b92e7';
  static const _new = 'c46e9778a500050bcc6490ae3a980451f172d15d';
  static final _original = Uri.parse('$_base/$_old/classics/books.json');
  static const _editions = {
    'pg25332': (
      '阿Q正传（阿Ｑ正傳） · PG #25332',
      '鲁迅',
      '----_25332/bb14b946cfc1fa12ce93f42619a848f24ffd058e/25332-0.txt',
    ),
    'pg11': (
      'Alice’s Adventures in Wonderland · PG #11',
      'Lewis Carroll',
      'Alice-s-Adventures-in-Wonderland_11/7f18748e114b994d5d9454d5793581bc0b9cf9d7/11-0.txt',
    ),
  };

  static bool _matches(OnlineNovel book, Uri catalog) {
    final edition = _editions[book.id];
    return edition != null &&
        book.title == edition.$1 &&
        book.author == edition.$2 &&
        book.chaptersUrl == catalog.resolve('${book.id}.json') &&
        book.metadata.toJson().isEmpty;
  }

  static bool _eligible(NovelSourceDescriptor source, DateTime? today) =>
      source.key == 'classics_us' &&
      source.format == 'chapter-json' &&
      source.version == '1.1.0' &&
      source.canAccess(today: today) &&
      source.catalogUrl.toString() == '$_base/$_new/classics/books.json' &&
      source.rightsUrl.toString() ==
          'https://github.com/Road-White/venera-novel-configs/blob/$_new/classics/README.md';

  static bool canGuide(
    OnlineShelfEntry entry,
    List<NovelSourceDescriptor> sources,
  ) =>
      entry.sourceKey == 'classics_us' &&
      entry.origin == _original &&
      entry.chapterId == 'complete' &&
      _matches(entry.book, _original) &&
      sources.any((s) => _eligible(s, null));

  final OnlineShelfEntry previous;
  final OnlineShelfEntry _target;
  final OnlineShelfStore _store;
  final OnlineNovelClient _client;

  ClassicsRecovery._(this.previous, this._target, this._store, this._client);

  static Future<ClassicsRecovery?> preview(
    OnlineShelfStore store,
    OnlineNovelClient client,
    OnlineNovel book,
    List<OnlineChapter> chapters,
  ) async {
    final source = client.source;
    if (!_eligible(source, client.today) ||
        !_matches(book, source.catalogUrl) ||
        chapters.length != 1 ||
        chapters.single.id != 'complete' ||
        chapters.single.title !=
            '完整正文（含原许可证） · Full text with license · 美国公版，请核实当地法律 / US public domain, check local law' ||
        chapters.single.textUrl.toString() !=
            'https://raw.githubusercontent.com/GITenberg/${_editions[book.id]!.$3}') {
      return null;
    }
    final target = OnlineShelfEntry(
      sourceKey: source.key,
      origin: source.catalogUrl,
      book: book,
    );
    final oldFile = store._file(
      OnlineShelfEntry(sourceKey: source.key, origin: _original, book: book),
    );
    if (await FileSystemEntity.type(oldFile.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await FileSystemEntity.type(
              store._file(target).path,
              followLinks: false,
            ) !=
            FileSystemEntityType.notFound) {
      return null;
    }
    final old = await store._read(oldFile);
    if (!_matches(old.book, _original) || old.chapterId != 'complete') {
      return null;
    }
    final result = ClassicsRecovery._(old, target, store, client);
    return await result._configured() ? result : null;
  }

  Future<bool> _configured() async {
    final sources = await NovelCatalogStore(
      _store.directory.parent,
    ).load(today: _client.today);
    return sources.where((s) => s.key == _target.sourceKey).length == 1 &&
        sources.any(
          (s) =>
              _eligible(s, _client.today) &&
              jsonEncode(s.toJson()) == jsonEncode(_client.source.toJson()),
        );
  }

  /// Called only after confirmation. Recheck both records and the currently
  /// installed descriptor inside the same write queue as normal progress saves.
  Future<OnlineShelfEntry> copy() => OnlineShelfStore._serialize(() async {
    final oldFile = _store._file(previous);
    if (!await _configured() ||
        await FileSystemEntity.type(oldFile.path, followLinks: false) !=
            FileSystemEntityType.file ||
        jsonEncode((await _store._read(oldFile)).toJson()) !=
            jsonEncode(previous.toJson()) ||
        await FileSystemEntity.type(
              _store._file(_target).path,
              followLinks: false,
            ) !=
            FileSystemEntityType.notFound) {
      throw StateError('Source or shelf changed');
    }
    final result = _target.copyWith(
      chapterId: previous.chapterId,
      page: previous.page,
      favorite: previous.favorite,
    );
    await _store._write(result);
    return result;
  });
}
