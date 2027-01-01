import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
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

  for (final withGroup in [false, true]) {
    test('legacy history migration preserves all fields (group=$withGroup)',
        () async {
      final dir = Directory.systemTemp.createTempSync('comic-migration-');
      App.dataPath = dir.path;
      final path = '${dir.path}/history.db';
      final db = sqlite3.open(path);
      db.execute("""
        create table history (
          id text primary key, title text, subtitle text, cover text,
          time int, type int, ep int, page int, readEpisode text,
          max_page int ${withGroup ? ', chapter_group int' : ''}
        );
      """);
      final previous = [
        'legacy', '原有记录', '作者', 'fixture.png', 1234, 101, 2, 4,
        '1,3-2', 6, if (withGroup) 3,
      ];
      db.execute(
        'insert into history values(${List.filled(previous.length, '?').join(',')});',
        previous,
      );
      db.execute('PRAGMA user_version = 7;');
      db.execute('create table unrelated_fixture (value text);');
      db.execute("insert into unrelated_fixture values ('preserved');");
      db.dispose();
      final manager = HistoryManager();
      try {
        await manager.init();
        final saved = manager.find('legacy', const ComicType(101))!;
        expect(saved.title, '原有记录');
        expect(saved.subtitle, '作者');
        expect(saved.cover, 'fixture.png');
        expect(saved.time.millisecondsSinceEpoch, 1234);
        expect(saved.ep, 2);
        expect(saved.page, 4);
        expect(saved.maxPage, 6);
        expect(saved.readEpisode, {'1', '3-2'});
        expect(saved.group, withGroup ? 3 : null);
        await manager.addHistoryAsync(syntheticHistory(
          type: const ComicType(202),
          id: 'legacy',
          title: '另一本',
          ep: 4,
          page: 5,
        ));
        expect(manager.getAll(), hasLength(2));
        manager.close();
        await manager.init();
        expect(manager.find('legacy', const ComicType(101))?.page, 4);
        expect(manager.find('legacy', const ComicType(202))?.page, 5);
        manager.remove('legacy', const ComicType(101));
        expect(manager.find('legacy', const ComicType(101)), isNull);
        expect(manager.find('legacy', const ComicType(202))?.page, 5);
        manager.close();
        final verified = sqlite3.open(path);
        try {
          final keys = verified.select('PRAGMA table_info(history);')
              .where((row) => (row['pk'] as int) > 0).map((r) => r['name']);
          expect(keys, ['id', 'type']);
          expect(verified.select('SELECT value FROM unrelated_fixture;').single[0],
              'preserved');
          expect(verified.select('SELECT count(*) FROM history;').single[0], 1);
          expect(verified.select('PRAGMA user_version;').single[0], 7);
        } finally {
          verified.dispose();
        }
      } finally {
        if (manager.isInitialized) manager.close();
        HistoryManager.cache = null;
        dir.deleteSync(recursive: true);
      }
    });
  }

  test('invalid legacy key rolls back without discarding old data', () async {
    final dir = Directory.systemTemp.createTempSync('comic-rollback-');
    App.dataPath = dir.path;
    final path = '${dir.path}/history.db';
    final db = sqlite3.open(path);
    db.execute("""
      create table history (
        id text primary key, title text, subtitle text, cover text,
        time int, type int, ep int, page int, readEpisode text, max_page int
      );
    """);
    db.execute("insert into history values('legacy','保留','','',1,NULL,1,1,'',1);");
    db.dispose();
    final manager = HistoryManager();
    try {
      await expectLater(manager.init(), throwsA(isA<SqliteException>()));
      expect(manager.isInitialized, isFalse);
      final reopened = sqlite3.open(path);
      try {
        expect(reopened.select("select title from history;").single[0], '保留');
        expect(reopened.select('PRAGMA table_info(history);')
          .where((row) => (row['pk'] as int) > 0).map((row) => row['name']),
          ['id']);
        expect(reopened.select("select name from sqlite_master where name='history_venera_type_migration';"), isEmpty);
      } finally {
        reopened.dispose();
      }
    } finally {
      if (manager.isInitialized) manager.close();
      HistoryManager.cache = null;
      dir.deleteSync(recursive: true);
    }
  });

  for (final extension in [
    'alter table history add column unknown_data text',
    'create index custom_history on history(type)',
    'create table dependent (id text references history(id))',
  ]) {
    test('unknown legacy schema refuses migration: $extension', () async {
      final dir = Directory.systemTemp.createTempSync('comic-schema-');
      App.dataPath = dir.path;
      final path = '${dir.path}/history.db';
      final db = sqlite3.open(path);
      db.execute("""
        create table history (
          id text primary key, title text, subtitle text, cover text,
          time int, type int, ep int, page int, readEpisode text, max_page int
        );
      """);
      db.execute("insert into history values('legacy','保留','','',1,101,1,1,'',1);");
      db.execute(extension);
      final before = db.select('select sql from sqlite_master where sql is not null order by name;')
          .map((r) => r['sql']).toList();
      db.dispose();
      final manager = HistoryManager();
      try {
        await expectLater(manager.init(), throwsStateError);
        expect(manager.isInitialized, isFalse);
        final reopened = sqlite3.open(path);
        try {
          expect(reopened.select('select title from history;').single[0], '保留');
          expect(reopened.select('select sql from sqlite_master where sql is not null order by name;')
            .map((r) => r['sql']).toList(), before);
        } finally {
          reopened.dispose();
        }
      } finally {
        if (manager.isInitialized) manager.close();
        HistoryManager.cache = null;
        dir.deleteSync(recursive: true);
      }
    });
  }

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
