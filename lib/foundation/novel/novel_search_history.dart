import 'dart:convert';
import 'dart:io';

import 'package:venera/foundation/novel/novel_search_service.dart';
import 'package:venera/utils/io.dart' show FilePath, writeStringAtomic;

class NovelSearchHistory {
  NovelSearchHistory(Directory directory)
      : file = File(FilePath.join(directory.path, 'search-history', 'queries.json'));

  final File file;
  static const limit = 30;
  // Kept outside the book metadata scan directory. No history is transmitted.
  Future<List<String>> load() async {
    final kind = await FileSystemEntity.type(file.path, followLinks: false);
    if (kind == FileSystemEntityType.notFound) return [];
    if (kind != FileSystemEntityType.file || await file.length() > 32768) {
      throw const FormatException('Invalid search history file');
    }
    final data = jsonDecode(await file.readAsString());
    if (data is! List || data.length > limit ||
        data.any((item) => item is! String || !validNovelQuery(item))) {
      throw const FormatException('Invalid search history');
    }
    return data.cast<String>().toList();
  }

  Future<void> save(List<String> queries) async {
    if (queries.length > limit || queries.any((q) => !validNovelQuery(q))) {
      throw const FormatException('Invalid search history');
    }
    final parentKind = await FileSystemEntity.type(file.parent.path, followLinks: false);
    if (parentKind != FileSystemEntityType.notFound &&
        parentKind != FileSystemEntityType.directory) {
      throw const FormatException('Invalid search history directory');
    }
    final kind = await FileSystemEntity.type(file.path, followLinks: false);
    if (kind != FileSystemEntityType.notFound && kind != FileSystemEntityType.file) {
      throw const FormatException('Invalid search history file');
    }
    await file.parent.create(recursive: true);
    await writeStringAtomic(file.path, jsonEncode(queries));
  }

  static List<String> withQuery(List<String> queries, String query) {
    if (!validNovelQuery(query)) throw const FormatException('Invalid novel search query');
    final trimmed = query.trim();
    return [trimmed, ...queries.where((q) => q != trimmed)].take(limit).toList();
  }
}
