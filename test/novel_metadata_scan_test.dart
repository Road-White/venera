import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/metadata_scan.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/foundation/novel/store.dart';

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('novel-scan-fixture-');
  });
  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('absent shelves return empty, without creating any directory', () async {
    final dir = Directory('${root.path}/absent');
    final local = await NovelStore(dir).scanBooks();
    final online = await OnlineShelfStore(dir).scanEntries();
    expect(local.records, isEmpty);
    expect(local.issues, isEmpty);
    expect(online.records, isEmpty);
    expect(online.issues, isEmpty);
    expect(await dir.exists(), isFalse);
  });

  test('local scan returns healthy favorite, preserves damage and can retry', () async {
    final store = NovelStore(root);
    final healthy = await store.importBook('Z', utf8.encode('Healthy local fixture'));
    await store.save(healthy.copyWith(favorite: true));
    final broken = await store.importBook('A', utf8.encode('Damaged metadata fixture'));
    final file = File('${root.path}/${broken.id}.json');
    final original = await file.readAsBytes();
    final damaged = utf8.encode('{');
    await file.writeAsBytes(damaged);
    final result = await store.scanBooks();
    expect(result.records.single.id, healthy.id);
    expect(result.records.single.favorite, isTrue);
    expect(result.issues.single.recordId, broken.id);
    expect(result.issues.single.kind, NovelScanIssueKind.invalidMetadata);
    expect(await file.readAsBytes(), damaged);
    await expectLater(store.listBooks(), throwsFormatException);
    expect((await store.readPages(healthy)).join(), 'Healthy local fixture');
    await file.writeAsBytes(original); // Simulate explicit external repair in fixture.
    final retried = await store.scanBooks();
    expect(retried.issues, isEmpty);
    expect(retried.records.map((book) => book.id), [healthy.id, broken.id]);
    expect(retried.records.map((book) => book.id),
      (await store.listBooks()).map((book) => book.id));
  });

  test('online scan rejects identity mismatch but preserves healthy record', () async {
    final shelf = OnlineShelfStore(root);
    OnlineShelfEntry entry(String id) => OnlineShelfEntry(
      sourceKey: 'fixture',
      origin: Uri.parse('https://example.org/catalog.json'),
      book: OnlineNovel(id, 'Original $id', 'Author', Uri.parse('https://example.org/toc.json')),
      chapterId: 'first',
      page: id == 'one' ? 2 : 0,
      favorite: id == 'one',
    );
    final one = entry('one'), two = entry('two');
    await shelf.save(one);
    await shelf.save(two);
    final bad = File('${shelf.directory.path}/${two.id}.json');
    final original = await bad.readAsBytes();
    await bad.writeAsString(jsonEncode(one.toJson()));
    final mismatched = await bad.readAsBytes();
    final result = await shelf.scanEntries();
    expect(result.records.single.id, one.id);
    expect(result.records.single.page, 2);
    expect(result.issues.single.recordId, two.id);
    expect(result.issues.single.kind, NovelScanIssueKind.invalidMetadata);
    expect(await bad.readAsBytes(), mismatched);
    await expectLater(shelf.list(), throwsFormatException);
    await bad.writeAsBytes(original);
    final retried = await shelf.scanEntries();
    expect(retried.issues, isEmpty);
    expect(retried.records.map((record) => record.id), [one.id, two.id]);
  });

  test('non-file metadata is reported without following a symlink', () async {
    final store = NovelStore(root);
    final sensitive = File('${root.path}/unrelated.txt');
    await sensitive.writeAsString('Synthetic private value');
    final link = Link('${root.path}/${'a' * 64}.json');
    await link.create(sensitive.path);
    await Directory('${root.path}/unexpected-private-name.json').create();
    final result = await store.scanBooks();
    expect(result.records, isEmpty);
    expect(result.issues.map((issue) => issue.kind),
      everyElement(NovelScanIssueKind.unexpectedEntry));
    expect(result.issues.map((issue) => issue.recordId),
      unorderedEquals(['a' * 64, null]));
    expect(await FileSystemEntity.type(link.path, followLinks: false),
      FileSystemEntityType.link);
    expect(await sensitive.readAsString(), 'Synthetic private value');
  }, skip: !(Platform.isLinux || Platform.isMacOS));

  test('oversized metadata is diagnosed before parsing and left intact', () async {
    final local = NovelStore(root);
    final healthy = await local.importBook('Healthy', utf8.encode('Healthy fixture'));
    final online = OnlineShelfStore(root);
    await online.directory.create();
    final localFile = File('${root.path}/${'b' * 64}.json');
    final onlineFile = File('${online.directory.path}/${'c' * 64}.json');
    for (final item in [(localFile, NovelStore.maxBytes + 1), (onlineFile, 16385)]) {
      final file = await item.$1.open(mode: FileMode.write);
      await file.writeString('Fixture prefix');
      await file.truncate(item.$2);
      await file.close();
    }
    final localResult = await local.scanBooks();
    expect(localResult.records.single.id, healthy.id);
    expect(localResult.issues.single.kind, NovelScanIssueKind.oversizedMetadata);
    expect(localResult.issues.single.recordId, 'b' * 64);
    final onlineResult = await online.scanEntries();
    expect(onlineResult.records, isEmpty);
    expect(onlineResult.issues.single.kind, NovelScanIssueKind.oversizedMetadata);
    expect(onlineResult.issues.single.recordId, 'c' * 64);
    expect(await localFile.length(), NovelStore.maxBytes + 1);
    expect(await onlineFile.length(), 16385);
    for (final file in [localFile, onlineFile]) {
      final stream = file.openRead(0, 14);
      expect(utf8.decode(await stream.expand((part) => part).toList()), 'Fixture prefix');
    }
  });

  test('presence probe distinguishes missing and exact metadata without reading it', () async {
    final dir = Directory('${root.path}/missing');
    final store = NovelStore(dir);
    final missing = await store.probeImportedMetadata('a' * 64);
    expect(missing.rootType, NovelProbeType.missing);
    expect(missing.rootExists, NovelProbeExists.no);
    expect(missing.entry, NovelProbeEntry.blocked);
    expect(await dir.exists(), isFalse);
    final absentScan = await store.scanBooks();
    expect(absentScan.phase, NovelScanPhase.rootAbsent);
    expect(absentScan.sawMetadataCandidate, isFalse);

    final book = await store.importBook('Fixture', utf8.encode('Original test text'));
    final file = File('${dir.path}/${book.id}.json');
    await file.writeAsString('{'); // Deliberately unreadable metadata.
    final present = await store.probeImportedMetadata(book.id);
    expect(present.rootType, NovelProbeType.directory);
    expect(present.rootExists, NovelProbeExists.yes);
    expect(present.metadataType, NovelProbeType.file);
    expect(present.entry, NovelProbeEntry.exactFile);
    expect(await file.readAsString(), '{');
    final scan = await store.scanBooks();
    expect(scan.phase, NovelScanPhase.listingComplete);
    expect(scan.sawMetadataCandidate, isTrue);
    expect(scan.records, isEmpty);
    expect(scan.issues.single.kind, NovelScanIssueKind.invalidMetadata);
    expect(await file.readAsString(), '{');
  });

  test('presence probe reports a linked root but will not enumerate it', () async {
    final target = await Directory('${root.path}/target').create();
    final original = File('${target.path}/${'a' * 64}.json');
    await original.writeAsString('Synthetic untouched file');
    final link = Link('${root.path}/link');
    await link.create(target.path);
    final store = NovelStore(Directory(link.path));
    final probe = await store.probeImportedMetadata('a' * 64);
    expect(probe.rootType, NovelProbeType.link);
    expect(probe.rootExists, NovelProbeExists.yes);
    expect(probe.metadataType, NovelProbeType.unavailable);
    expect(probe.entry, NovelProbeEntry.blocked);
    expect((await store.scanBooks()).phase, NovelScanPhase.rootRejected);
    expect(await original.readAsString(), 'Synthetic untouched file');
  }, skip: !(Platform.isLinux || Platform.isMacOS));

  test('bad directory path produces explicit, retryable directory issue', () async {
    final file = File('${root.path}/not-a-directory');
    await file.writeAsString('Keep this synthetic file');
    final store = NovelStore(Directory(file.path));
    final result = await store.scanBooks();
    expect(result.records, isEmpty);
    expect(result.issues.single.kind, NovelScanIssueKind.directoryUnreadable);
    expect(result.issues.single.recordId, isNull);
    expect(await file.readAsString(), 'Keep this synthetic file');
    await file.delete(); // Explicit fixture repair.
    expect((await store.scanBooks()).issues, isEmpty);
    expect(await file.exists(), isFalse);
  });
}
