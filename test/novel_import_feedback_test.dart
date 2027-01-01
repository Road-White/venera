import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/novel/metadata_scan.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/pages/novel/novel_page.dart';

const _channel = MethodChannel('plugins.flutter.io/file_selector');

Future<void> _settle(WidgetTester t) async {
  for (int i = 0; i < 10; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    await t.pump(const Duration(milliseconds: 100));
  }
  await t.pumpAndSettle();
}

void _picker(Future<List<String>?> Function() open) {
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_channel, (call) async {
    expect(call.method, 'openFile');
    return open();
  });
  addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
}

({List<String> logs, VoidCallback restore}) _captureProbeLogs() {
  final logs = <String>[];
  final original = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    if (message != null && message.startsWith('novel-import:probe')) logs.add(message);
    original(message, wrapWidth: wrapWidth);
  };
  void restore() => debugPrint = original;
  addTearDown(restore);
  return (logs: logs, restore: restore);
}

class _DelayedListingStore extends NovelStore {
  _DelayedListingStore(super.directory);
  bool hide = true;

  @override
  Future<NovelScanResult<NovelBook>> scanBooks() async =>
    hide ? NovelScanResult([], []) : super.scanBooks();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('empty shelf imports a real fixture after deferred picker and resume', (t) async {
    final capture = _captureProbeLogs();
    try {
      await t.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('novel-import-fixture-');
      addTearDown(() => root.delete(recursive: true));
      App.cachePath = '${root.path}/cache';
      final dir = Directory('${root.path}/absent-novels');
      final store = NovelStore(dir);
      final selected = File('${root.path}/fixture.txt');
      await selected.writeAsBytes(utf8.encode('Original fixture text ${'星' * 1800}'));
      final selection = Completer<List<String>?>();
      _picker(() => selection.future);
      await t.pumpWidget(MaterialApp(home: NovelLibraryPage(store: store)));
      await _settle(t);
      expect(await dir.exists(), isFalse);
      expect(find.text('Import a local TXT or browse Novel sources to read online.'), findsOneWidget);
      await t.tap(find.byTooltip('Import TXT'));
      await t.pump();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pump();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      selection.complete([selected.path]);
      await _settle(t);
      expect(find.text('fixture'), findsOneWidget);
      final strict = await store.listBooks();
      final scanned = await store.scanBooks();
      expect(strict.single.title, 'fixture');
      expect(scanned.records.single.id, strict.single.id);
      expect(scanned.issues, isEmpty);
      expect(find.text('Dismiss import message'), findsNothing);
      expect(capture.logs, isEmpty);
      expect(t.takeException(), isNull);
      });
    } finally {
      capture.restore();
    }
  });

  testWidgets('cancel is normal; failed selection stays visible without paths', (t) async {
    await t.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('novel-import-fixture-');
      addTearDown(() => root.delete(recursive: true));
      App.cachePath = '${root.path}/cache';
      final store = NovelStore(Directory('${root.path}/books'));
      var attempts = 0;
      _picker(() async => ++attempts == 1 ? null : ['${root.path}/missing.txt']);
      await t.pumpWidget(MaterialApp(home: NovelLibraryPage(store: store)));
      await _settle(t);
      await t.tap(find.byTooltip('Import TXT'));
      await _settle(t);
      expect(find.text('Dismiss import message'), findsNothing);
      expect(find.text('Import a local TXT or browse Novel sources to read online.'), findsOneWidget);
      await t.tap(find.byTooltip('Import TXT'));
      await _settle(t);
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      expect(find.textContaining('Could not read the selected TXT'), findsOneWidget);
      expect(find.textContaining(root.path), findsNothing);
      expect(find.textContaining('missing.txt'), findsNothing);
      expect(find.text('Import a local TXT or browse Novel sources to read online.'), findsNothing);
      expect(await store.directory.exists(), isFalse);
      await t.tap(find.text('Dismiss import message'));
      await _settle(t);
      expect(find.textContaining('Could not read the selected TXT'), findsNothing);
      expect(find.text('Import a local TXT or browse Novel sources to read online.'), findsOneWidget);
    });
  });

  testWidgets('invalid TXT reports storage-stage failure and permits a corrected retry', (t) async {
    await t.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('novel-import-invalid-');
      addTearDown(() => root.delete(recursive: true));
      App.cachePath = '${root.path}/cache';
      final store = NovelStore(Directory('${root.path}/books'));
      final selected = File('${root.path}/fixture.txt');
      await selected.writeAsBytes([0xff]);
      _picker(() async => [selected.path]);
      await t.pumpWidget(MaterialApp(home: NovelLibraryPage(store: store)));
      await _settle(t);
      await t.tap(find.byTooltip('Import TXT'));
      await _settle(t);
      expect(find.textContaining('Could not import the selected TXT'), findsOneWidget);
      expect(await selected.readAsBytes(), [0xff]);
      expect(await store.directory.exists(), isFalse);
      await selected.writeAsString('Original corrected fixture');
      await t.tap(find.byTooltip('Import TXT'));
      await _settle(t);
      expect(find.textContaining('Could not import the selected TXT'), findsNothing);
      expect(find.text('fixture'), findsOneWidget);
      expect((await store.listBooks()).single.title, 'fixture');
    });
  });

  testWidgets('saved TXT missing from scan warns until explicit refresh sees it', (t) async {
    final capture = _captureProbeLogs();
    try {
      await t.runAsync(() async {
      final root = await Directory.systemTemp.createTemp('novel-import-missing-list-');
      addTearDown(() => root.delete(recursive: true));
      App.cachePath = '${root.path}/cache';
      final store = _DelayedListingStore(Directory('${root.path}/books'));
      final selected = File('${root.path}/fixture.txt');
      final content = utf8.encode('Original synthetic novel text');
      await selected.writeAsBytes(content);
      _picker(() async => [selected.path]);
      await t.pumpWidget(MaterialApp(home: NovelLibraryPage(store: store)));
      await _settle(t);
      await t.tap(find.byTooltip('Import TXT'));
      await _settle(t);
      expect(find.text('fixture'), findsNothing);
      expect(find.textContaining('TXT imported but not listed'), findsOneWidget);
      expect((await store.listBooks()).single.title, 'fixture');
      expect(await selected.readAsBytes(), content);
      expect(capture.logs, ['novel-import:probe scan=unknown candidates=none '
        'records=none issues=none root=directory exists=yes metadata=file entry=exactFile']);
      store.hide = false;
      await t.tap(find.text('Refresh shelf'));
      await _settle(t);
      expect(find.text('fixture'), findsOneWidget);
      expect(find.textContaining('TXT imported but not listed'), findsNothing);
      expect(find.text('Dismiss import message'), findsNothing);
      expect(t.takeException(), isNull);
      });
    } finally {
      capture.restore();
    }
  });
}
