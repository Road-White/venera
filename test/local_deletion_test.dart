import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/pages/local_comics_page.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/utils/io.dart' show overrideIO;

class _BlockedDirectory implements Directory {
  _BlockedDirectory(this.path, this.result);
  @override
  final String path;
  final Future<FileSystemEntity> result;
  @override
  bool existsSync() => true;
  @override
  String resolveSymbolicLinksSync() => path;
  @override
  Future<bool> exists() async => true;
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) => result;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);
  late Database db;
  late Directory temp;
  late String root;
  late LocalDeletion deletion;
  late List<String> cleaned;
  late bool busy;

  setUp(() {
    db = sqlite3.openInMemory();
    db.execute(
      'CREATE TABLE comics (id,title,subtitle,tags,directory,chapters,cover,comic_type,downloadedChapters,created_at,PRIMARY KEY(id,comic_type))',
    );
    temp = Directory.systemTemp.createTempSync('local-deletion-');
    root = (Directory(p.join(temp.path, 'library'))..createSync()).path;
    cleaned = [];
    busy = false;
    deletion = LocalDeletion(
      db,
      () => root,
      (_) => busy,
      (ids) => cleaned.addAll(ids.map((i) => i.id)),
    );
  });

  tearDown(() {
    db.dispose();
    temp.deleteSync(recursive: true);
  });

  LocalComic add(
    String id,
    String directory, {
    List<String> chapters = const [],
    int type = 0,
  }) {
    db.execute('INSERT INTO comics VALUES(?,?,?,?,?,?,?,?,?,?)', [
      id,
      id,
      '',
      '[]',
      directory,
      jsonEncode(chapters.isEmpty ? null : {for (final c in chapters) c: c}),
      'cover.png',
      type,
      jsonEncode(chapters),
      1,
    ]);
    return LocalComic.fromRow(
      db.select('SELECT * FROM comics WHERE id=?', [id]).single,
    );
  }

  List<String> rows() => [
    for (final row in db.select('SELECT id FROM comics ORDER BY id'))
      row['id'] as String,
  ];
  Directory folder(String name) =>
      Directory(p.join(root, name))..createSync(recursive: true);

  test('mixed results clean only requested successful entries', () async {
    final good = folder('managed');
    final external = temp.createTempSync('external');
    final copied = folder('copied');
    final result = await deletion.run(
      [
        add('a', 'managed', type: 5),
        add('b', external.path),
        add('c', copied.path),
      ],
      files: true,
      related: true,
    );
    expect(result.map((r) => r.issue), [
      null,
      DeleteIssue.unsafeDirectory,
      null,
    ]);
    expect(rows(), ['b']);
    expect(cleaned, ['a', 'c']);
    expect(good.existsSync() || copied.existsSync(), isFalse);
    expect(external.existsSync(), isTrue);
  });

  test('record-only leaves files and optional related data alone', () async {
    final dir = folder('untouched');
    await deletion.run([add('a', 'untouched')], files: false, related: false);
    expect(rows(), isEmpty);
    expect(dir.existsSync(), isTrue);
    expect(cleaned, isEmpty);
  });

  test('rejects root, parent, nested, link, shared and file targets', () async {
    final sentinel = File(p.join(root, 'sentinel'))
      ..writeAsStringSync('fixture');
    final dir = folder('shared');
    Link(p.join(root, 'shortcut')).createSync(dir.path);
    final paths = [
      '',
      '.',
      '..',
      root,
      temp.path,
      'nested/child',
      'shortcut',
      'shared',
      dir.path,
      'sentinel',
      'missing',
    ];
    final result = await deletion.run(
      [for (var i = 0; i < paths.length; i++) add('$i', paths[i])],
      files: true,
      related: true,
    );
    expect(result.every((r) => r.issue != null), isTrue);
    expect(rows(), hasLength(paths.length));
    expect(cleaned, isEmpty);
    expect(sentinel.readAsStringSync(), 'fixture');
    expect(dir.existsSync(), isTrue);
  });

  test(
    'waits for disk and keeps record after denied or ineffective delete',
    () async {
      final dir = folder('waiting');
      final c = add('a', 'waiting');
      for (final denied in [false, true]) {
        final pending = Completer<FileSystemEntity>();
        final op = IOOverrides.runZoned(
          () => deletion.run([c], files: true, related: true),
          createDirectory: (path) => _BlockedDirectory(path, pending.future),
        );
        await Future<void>.delayed(Duration.zero);
        expect(rows(), ['a']);
        expect(
          (await deletion.run([c], files: false, related: true)).single.issue,
          DeleteIssue.busy,
        );
        if (denied) {
          pending.completeError(const FileSystemException('fixture'));
        } else {
          pending.complete(dir);
        }
        expect((await op).single.issue, DeleteIssue.fileFailure);
        expect(rows(), ['a']);
        expect(cleaned, isEmpty);
      }
      expect(
        (await deletion.run([c], files: true, related: true)).single.issue,
        isNull,
      );
      expect(cleaned, ['a']);
    },
  );

  test(
    'reports SQL failure separately from disk success and permits record-only retry',
    () async {
      final c = add('a', 'book');
      final dir = folder('book');
      db.execute(
        "CREATE TRIGGER fail BEFORE DELETE ON comics BEGIN SELECT raise(abort,'fixture'); END",
      );
      expect(
        (await deletion.run([c], files: false, related: true)).single.issue,
        DeleteIssue.databaseFailure,
      );
      expect(dir.existsSync(), isTrue);
      expect(
        (await deletion.run([c], files: true, related: true)).single.issue,
        DeleteIssue.filesRemoved,
      );
      expect(dir.existsSync(), isFalse);
      expect(rows(), ['a']);
      expect(cleaned, isEmpty);
      db.execute('DROP TRIGGER fail');
      await deletion.run([c], files: false, related: true);
      expect(rows(), isEmpty);
      expect(cleaned, ['a']);
    },
  );

  test('busy or stale selections cannot delete a replacement', () async {
    final c = add('a', 'book');
    final dir = folder('book');
    busy = true;
    expect(
      (await deletion.run([c], files: true, related: true)).single.issue,
      DeleteIssue.busy,
    );
    busy = false;
    db.execute('UPDATE comics SET created_at=2');
    expect(
      (await deletion.run([c], files: true, related: true)).single.issue,
      DeleteIssue.changed,
    );
    expect(dir.existsSync(), isTrue);
    expect(cleaned, isEmpty);
  });

  test(
    'chapter deletion tracks partial failure and never deletes the book folder',
    () async {
      final c = add('a', 'book', chapters: ['one', 'two']);
      final dir = folder('book/one');
      final result = await deletion.run(
        [c],
        files: true,
        related: false,
        chapters: ['one', 'one', 'two'],
      );
      expect(result.map((r) => r.issue), [null, DeleteIssue.unsafeDirectory]);
      expect(dir.existsSync(), isFalse);
      expect(
        db.select('SELECT downloadedChapters FROM comics').first[0],
        '["two"]',
      );
      final keep = folder('book/two');
      await deletion.run([c], files: false, related: false, chapters: ['two']);
      expect(keep.existsSync(), isTrue);
      expect(rows(), isEmpty);
      expect(cleaned, isEmpty);
    },
  );

  test('unsafe and colliding chapter ids are rejected', () async {
    final ids = ['..', 'a/b', 'a:b'];
    final c = add('a', 'book', chapters: ids, type: 42);
    final dir = folder('book/a_b');
    final results = await deletion.run(
      [c],
      files: true,
      related: false,
      chapters: ids,
    );
    expect(
      results.every((r) => r.issue == DeleteIssue.unsafeDirectory),
      isTrue,
    );
    expect(dir.existsSync(), isTrue);
    expect(rows(), ['a']);
  });

  test('post-delete cleanup failure is explicit', () async {
    final service = LocalDeletion(
      db,
      () => root,
      (_) => false,
      (_) => throw StateError('cleanup fixture'),
    );
    final result = await service.run(
      [add('a', 'book')],
      files: false,
      related: true,
    );
    expect(result.single.issue, DeleteIssue.relatedData);
    expect(rows(), isEmpty);
  });

  test('ordinary managed folder under app IOOverrides', () async {
    final dir = folder('ordinary');
    final c = add('a', 'ordinary');
    final result = await overrideIO(
      () => deletion.run([c], files: true, related: false),
    );
    expect(result.single.issue, isNull);
    expect(dir.existsSync(), isFalse);
  });

  test(
    'shared absolute aliases and nested owners prevent recursive deletion',
    () async {
      final first = folder('shared');
      final second = folder('outer/nested');
      final third = folder('real');
      final alias = Link(p.join(root, 'alias'))..createSync(third.path);
      add('1', first.path);
      add('2', second.path);
      add('3', alias.path);
      final results = await deletion.run(
        [add('4', 'shared'), add('5', 'outer'), add('6', 'real')],
        files: true,
        related: true,
      );
      expect(
        results.map((r) => r.issue),
        List.filled(3, DeleteIssue.unsafeDirectory),
      );
      expect([first, second, third].every((d) => d.existsSync()), isTrue);
      expect(cleaned, isEmpty);
    },
  );

  testWidgets('chapter picker honors disk opt-out and cancellation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = add('a', 'book', chapters: ['first', 'second']);
    LocalDeleteChoice? choice;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                choice = await confirmLocalDeletion(context, [c]);
              },
              child: const Text('start'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      await tester.tap(find.text(label.tl));
      await tester.pumpAndSettle();
    }

    await tap('start');
    await tap('Delete Chapters');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(choice, isNull);
    await tap('start');
    await tap('Also remove files on disk');
    await tap('Delete Chapters');
    await tap('second');
    await tap('Submit');
    expect(choice?.files, isFalse);
    expect(choice?.related, isFalse);
    expect(choice?.chapters, ['second']);
  });

  testWidgets('confirmation preserves opt-outs and reports failed items', (
    tester,
  ) async {
    final c = add('a', 'book');
    LocalDeleteChoice? choice;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                choice = await confirmLocalDeletion(context, [c]);
                if (context.mounted && choice != null) {
                  await showLocalDeletionResults(context, [
                    (label: 'blocked item', issue: DeleteIssue.fileFailure),
                  ]);
                }
              },
              child: const Text('start'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('start'));
    await tester.pumpAndSettle();
    for (final key in [
      'Also remove files on disk',
      'Remove local favorite and history',
    ]) {
      await tester.tap(find.text(key.tl));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Confirm'.tl));
    await tester.pumpAndSettle();
    expect(choice, (files: false, related: false, chapters: null));
    expect(find.text('blocked item'), findsOneWidget);
    expect(find.text('${"Deleted".tl}: 0/1'), findsOneWidget);
  });
}
