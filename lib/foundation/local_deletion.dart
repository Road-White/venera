part of 'local.dart';

enum DeleteIssue {
  busy,
  changed,
  unsafeDirectory,
  fileFailure,
  databaseFailure,
  filesRemoved,
  relatedData,
}

typedef DeleteResult = ({String label, DeleteIssue? issue});

/// Serializes deletion for one library. Do not keep a SQLite transaction open
/// across a filesystem await: other operations use the same connection.
class LocalDeletion {
  LocalDeletion(this.db, this.root, this.inUse, this.removeRelated);

  final Database db;
  final String Function() root;
  final bool Function(LocalComic comic) inUse;
  final void Function(List<ComicID> ids) removeRelated;
  bool _busy = false;

  Future<List<DeleteResult>> run(
    List<LocalComic> comics, {
    required bool files,
    required bool related,
    List<String>? chapters,
  }) async {
    final results = <DeleteResult>[];
    final library = files ? root() : null;
    if (chapters != null && comics.length != 1) {
      throw ArgumentError("Select chapters from one comic at a time");
    }
    if (_busy) {
      return [
        for (final c in comics) (label: c.title, issue: DeleteIssue.busy),
      ];
    }
    _busy = true;
    try {
      for (final c in comics) {
        if (chapters != null) {
          for (final id in chapters.toSet()) {
            final issue = await _one(c, library, id);
            results.add((label: c.chapters?[id] ?? id, issue: issue));
          }
        } else {
          final issue = await _one(c, library, null);
          results.add((label: c.title, issue: issue));
        }
      }
      if (related && chapters == null) {
        try {
          // A local ID may have been reused while another item awaited disk I/O.
          final removed = <ComicID>[];
          for (var i = 0; i < results.length; i++) {
            if (results[i].issue != null) continue;
            final c = comics[i];
            if (db.select('SELECT 1 FROM comics WHERE id=? AND comic_type=?', [
              c.id,
              c.comicType.value,
            ]).isNotEmpty) {
              results[i] = (label: c.title, issue: DeleteIssue.changed);
            } else {
              removed.add(ComicID(c.comicType, c.id));
            }
          }
          if (removed.isNotEmpty) removeRelated(removed);
        } catch (e, s) {
          Log.error('Local deletion', e.runtimeType, s);
          for (var i = 0; i < results.length; i++) {
            if (results[i].issue == null) {
              results[i] = (
                label: results[i].label,
                issue: DeleteIssue.relatedData,
              );
            }
          }
        }
      }
      return results;
    } finally {
      _busy = false;
    }
  }

  Future<DeleteIssue?> _one(
    LocalComic selected,
    String? base,
    String? chapter,
  ) async {
    var failure = DeleteIssue.databaseFailure;
    try {
      final key = [selected.id, selected.comicType.value];
      final rows = db.select(
        'SELECT * FROM comics WHERE id=? AND comic_type=?',
        key,
      );
      if (rows.isEmpty) return DeleteIssue.changed;
      final row = rows.single;
      final c = LocalComic.fromRow(row);
      if (c.directory != selected.directory ||
          c.createdAt.millisecondsSinceEpoch !=
              selected.createdAt.millisecondsSinceEpoch ||
          c.title != selected.title ||
          (chapter == null &&
              jsonEncode(c.downloadedChapters) !=
                  jsonEncode(selected.downloadedChapters))) {
        return DeleteIssue.changed;
      }
      if (inUse(c)) return DeleteIssue.busy;
      final remaining = c.downloadedChapters.toList();
      if (chapter != null &&
          (c.chapters?[chapter] == null ||
              !selected.downloadedChapters.contains(chapter) ||
              !remaining.remove(chapter))) {
        return DeleteIssue.changed;
      }

      if (base != null) {
        if (root() != base) return DeleteIssue.changed;
        failure = DeleteIssue.unsafeDirectory;

        final target = _target(base, c, chapter);
        if (target == null) return DeleteIssue.unsafeDirectory;
        failure = DeleteIssue.fileFailure;
        // Keep the app's IOOverrides and SAF worker. A fresh lookup is needed
        // because AndroidDirectory caches the original descriptor.
        final dir = Directory(target);
        if (base.startsWith('android://') && dir is! AndroidDirectory) {
          return DeleteIssue.unsafeDirectory;
        }
        if (!dir.existsSync()) return failure;
        if (dir is AndroidDirectory) {
          // The SAF plugin can open a file as an AndroidDirectory. Check the
          // parent listing for the actual type before deleting a document.
          final revision = db.select("SELECT total_changes()").single[0];
          final parent = Directory(p.dirname(target));
          if (parent is! AndroidDirectory ||
              !await parent.list().any(
                (e) => e is Directory && e.path == target,
              )) {
            return DeleteIssue.unsafeDirectory;
          }
          if (root() != base ||
              db.select("SELECT total_changes()").single[0] != revision ||
              inUse(c) ||
              _target(base, c, chapter) != target) {
            return DeleteIssue.changed;
          }
        }
        await dir.delete(recursive: true);
        final fresh = Directory(target);
        if (fresh.existsSync() || !Directory(base).existsSync()) return failure;
        if (dir is AndroidDirectory) {
          if (fresh is! AndroidDirectory) return failure;
        } else if (FileSystemEntity.typeSync(target, followLinks: false) !=
            FileSystemEntityType.notFound) {
          return failure;
        }
        failure = DeleteIssue.filesRemoved;
      }

      // A download or import may have replaced this row during disk I/O.
      const where =
          'WHERE id=? AND comic_type=? AND directory=? AND created_at IS ? '
          'AND downloadedChapters=? AND chapters=?';
      final args = [
        ...key,
        c.directory,
        row['created_at'],
        row['downloadedChapters'],
        row['chapters'],
      ];
      if (chapter != null && remaining.isNotEmpty) {
        db.execute('UPDATE comics SET downloadedChapters=? $where', [
          jsonEncode(remaining),
          ...args,
        ]);
      } else {
        db.execute('DELETE FROM comics $where', args);
      }
      if (db.updatedRows != 1) return failure;
      return null;
    } catch (e, s) {
      Log.error('Local deletion', e.runtimeType, s);
      return failure;
    }
  }

  String? _target(String base, LocalComic c, String? chapter) {
    final saf = base.startsWith('android://');
    if (saf) {
      if (base.endsWith(':') ||
          base
              .substring('android://'.length)
              .split('/')
              .any((part) => part.isEmpty || part == '.' || part == '..') ||
          Directory(base) is! AndroidDirectory) {
        return null;
      }
    } else if (!p.isAbsolute(base) ||
        p.dirname(base) == base ||
        p.normalize(base) != base ||
        FileSystemEntity.isLinkSync(base)) {
      return null;
    }
    // Downloads/CBZ store basenames. Copied imports may store an absolute
    // direct child. Never recurse through an external in-place import.
    final name = p.basename(c.directory);
    final book = p.join(base, name);
    if (!_safeName(name) || (c.directory != name && c.directory != book)) {
      return null;
    }
    if (!_directory(book, saf)) return null;

    final others = db.select(
      'SELECT directory FROM comics WHERE NOT (id=? AND comic_type=?)',
      [c.id, c.comicType.value],
    );
    final realBook = saf ? null : Directory(book).resolveSymbolicLinksSync();
    for (final other in others) {
      final stored = other['directory'] as String;
      final path = stored.startsWith('android://')
          ? stored
          : p.join(base, stored);
      if (_overlap(book, path)) return null;
      if (realBook != null &&
          !path.startsWith('android://') &&
          Directory(path).existsSync() &&
          _overlap(realBook, Directory(path).resolveSymbolicLinksSync())) {
        return null;
      }
    }
    if (chapter == null) return book;
    final folder = LocalManager.getChapterDirectoryName(chapter);
    if (!_safeName(folder) ||
        (c.comicType == ComicType.local && folder != chapter)) {
      return null;
    }
    final ids = {...c.chapters!.ids, ...c.downloadedChapters};
    for (final id in ids) {
      if (id != chapter &&
          LocalManager.getChapterDirectoryName(id).toLowerCase() ==
              folder.toLowerCase()) {
        return null;
      }
    }
    final target = p.join(book, folder);
    return _directory(target, saf) ? target : null;
  }

  bool _safeName(String name) =>
      name.trim().isNotEmpty &&
      !name.startsWith('.') &&
      !name.endsWith('.') &&
      name == name.trim() &&
      !RegExp(r'[\\/:|\x00-\x1f]').hasMatch(name);

  bool _directory(String path, bool saf) => saf
      ? Directory(path) is AndroidDirectory
      : FileSystemEntity.typeSync(path, followLinks: false) ==
            FileSystemEntityType.directory;

  static bool _overlap(String a, String b) {
    a = p.normalize(a).toLowerCase();
    b = p.normalize(b).toLowerCase();
    return p.equals(a, b) || p.isWithin(a, b) || p.isWithin(b, a);
  }
}
