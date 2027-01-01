import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/utils/cbz.dart';
import 'package:venera/utils/file_type.dart';

History syntheticHistory({
  required ComicType type,
  required String id,
  required String title,
  required int ep,
  required int page,
  int? group,
}) {
  final comic = LocalComic(
    id: id,
    title: title,
    subtitle: '原创测试',
    tags: const ['fixture'],
    directory: 'fixture',
    chapters: null,
    cover: 'cover.png',
    comicType: type,
    downloadedChapters: const [],
    createdAt: DateTime.utc(2026, 12, 31),
  );
  return History.fromModel(
    model: comic,
    ep: ep,
    page: page,
    group: group,
    readChapters: {'1', if (group != null) '$group-$ep'},
    time: DateTime.utc(2026, 12, 31),
  )..maxPage = 10;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('local single book chapter and page survive storage reopen', () async {
    final dir = Directory.systemTemp.createTempSync('comic-regression-');
    App.dataPath = dir.path;
    final manager = HistoryManager();
    await manager.init();
    try {
      final saved = syntheticHistory(
        type: ComicType.local,
        id: 'fixture-id',
        title: '原创漫画',
        ep: 2,
        page: 4,
        group: 3,
      );
      manager.addHistory(saved);
      expect(manager.find(saved.id, saved.type)?.page, 4);
      manager.close();
      // A newly constructed manager has no old in-memory history cache.
      final fresh = HistoryManager.create();
      HistoryManager.cache = fresh;
      await fresh.init();
      try {
        final reopened = fresh.find(saved.id, saved.type)!;
        expect(reopened.title, saved.title);
        expect(reopened.ep, 2);
        expect(reopened.page, 4);
        expect(reopened.group, 3);
        expect(reopened.maxPage, 10);
        expect(reopened.readEpisode, {'1', '3-2'});
      } finally {
        fresh.close();
      }
    } finally {
      if (manager.isInitialized) manager.close();
      HistoryManager.cache = null;
      dir.deleteSync(recursive: true);
    }
  });

  test('same comic ID from two sources preserves both histories', () async {
    final dir = Directory.systemTemp.createTempSync('comic-collision-');
    App.dataPath = dir.path;
    final manager = HistoryManager();
    await manager.init();
    try {
      final first = syntheticHistory(
        type: const ComicType(101),
        id: '1',
        title: '来源甲',
        ep: 1,
        page: 2,
      );
      final second = syntheticHistory(
        type: const ComicType(202),
        id: '1',
        title: '来源乙',
        ep: 3,
        page: 4,
      );
      manager.addHistory(first);
      manager.addHistory(second);
      // Compare both cache lookup and persisted rows, not only the row count.
      expect(manager.find('1', first.type)?.title, first.title);
      expect(manager.find('1', second.type)?.title, second.title);
      expect(manager.getAll(), unorderedEquals([first, second]));
      manager.close();
      final fresh = HistoryManager.create();
      HistoryManager.cache = fresh;
      await fresh.init();
      try {
        expect(fresh.find('1', first.type)?.page, 2);
        expect(fresh.find('1', second.type)?.page, 4);
      } finally {
        fresh.close();
      }
    } finally {
      if (manager.isInitialized) manager.close();
      HistoryManager.cache = null;
      dir.deleteSync(recursive: true);
    }
  });

  test('CBZ metadata preserves Unicode and explicit chapter page spans', () {
    final original = ComicMetaData(
      title: '原创 & 测试',
      author: '测试者',
      tags: ['原创', 'fixture'],
      chapters: [
        ComicChapter(title: '第一章', start: 1, end: 3),
        ComicChapter(title: '第二章', start: 4, end: 5),
      ],
    );
    final restored = ComicMetaData.fromJson(
      jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
    );
    expect(restored.toJson(), original.toJson());
    expect(restored.chapters!.map((c) => [c.start, c.end]), [
      [1, 3],
      [4, 5],
    ]);
  });

  test('flat and grouped comic chapters preserve navigation order', () {
    final grouped = ComicChapters.fromJson({
      '卷二': {'2-10': '十', '2-2': '二'},
      '卷一': {'1-1': '一'},
    });
    expect(grouped.isGrouped, isTrue);
    expect(grouped.groups, ['卷二', '卷一']);
    expect(grouped.getGroupByIndex(0).keys, ['2-10', '2-2']);
    expect(grouped.length, 3);
    expect(grouped.ids, ['2-10', '2-2', '1-1']);
    expect(grouped['missing'], isNull);
    expect(ComicChapters.fromJson(grouped.toJson()).ids, grouped.ids);
    final flat = ComicChapters.fromJson({'10': '十', '2': '二'});
    expect(flat.isGrouped, isFalse);
    expect(flat.ids, ['10', '2']);
    expect(ComicChapters.fromJson({}).length, 0);
  });

  test('identical source IDs compare by source and not by title', () {
    Comic comic(String source, String title) => Comic.fromJson({
      'id': '1',
      'title': title,
      'cover': 'file:///fixture/cover.png',
    }, source);
    final first = comic('fixture-one', '漫画甲');
    final second = comic('fixture-two', '漫画甲');
    expect(first, isNot(second));
    expect(first, comic('fixture-one', '更新标题'));
    expect({first, second}, hasLength(2));
    expect(first.tags, isEmpty);
    expect(first.description, isEmpty);
  });

  test('archive sniffing distinguishes ZIP, 7z and unknown data', () async {
    final dir = Directory.systemTemp.createTempSync('comic-format-');
    try {
      final zip = File('${dir.path}/fixture.cbz')
        ..writeAsBytesSync([0x50, 0x4b, 0x03, 0x04, ...List.filled(28, 0)]);
      expect((await CBZ.checkType(zip)).mime, 'application/zip');
      expect(
        detectFileType([0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c]).mime,
        'application/x-7z-compressed',
      );
      expect(detectFileType([0, 1, 2]).mime, 'application/octet-stream');
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
