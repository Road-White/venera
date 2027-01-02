import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/novel_search_history.dart';
import 'package:venera/foundation/novel/novel_search_service.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/pages/novel/catalog_page.dart';
import 'package:venera/pages/novel/novel_home_page.dart';

class FixtureCatalog extends NovelCatalogStore {
  FixtureCatalog(this.sources, {this.approved}) : super(Directory.systemTemp);
  final List<NovelSourceDescriptor> sources;
  final List<NovelSourceDescriptor>? approved;
  bool enabled = true;
  bool readingAllowed = false;
  int version = 1;
  @override
  Future<NovelAccess> access() async => NovelAccess(sources, {
    if (enabled) for (final s in approved ?? sources)
      NovelAccess.fingerprint(s): '${readingAllowed ? 'read:' : ''}${NovelAccess.fingerprint(s)}-$version',
  });
  @override
  Future<void> setEnabled(NovelSourceDescriptor source, bool value, {bool reading = false}) async {
    enabled = value;
    readingAllowed = reading;
    version++;
  }
  @override
  Future<List<NovelSourceDescriptor>> load({DateTime? today}) async => sources;
}

class FixtureHistory extends NovelSearchHistory {
  FixtureHistory() : super(Directory.systemTemp);
  List<String> saved = [];
  @override
  Future<List<String>> load() async => [...saved];
  @override
  Future<void> save(List<String> queries) async { saved = [...queries]; }
}

NovelSourceDescriptor descriptor(String key, {String format = 'chapter-json',
    String status = 'active', String? reviewed, String? path}) => NovelSourceDescriptor(
  key: key, name: key, version: '1.0.0',
  catalogUrl: Uri.parse('https://example.org/${path ?? key}'),
  rightsUrl: Uri.parse('https://example.org/rights'),
  format: format, status: status,
  lastReviewed: reviewed ?? DateTime.now().toIso8601String().substring(0, 10),
);

void main() {
  test('local grants survive reopening but not replacement, removal or corruption', () async {
    final dir = await Directory.systemTemp.createTemp('novel-grant-');
    addTearDown(() => dir.delete(recursive: true));
    final store = NovelCatalogStore(dir);
    final reopened = NovelCatalogStore(dir);
    final a = descriptor('First');
    final b = descriptor('Other', format: 'opds2');
    final changed = descriptor('First', path: 'different');
    List<int> batch(List<NovelSourceDescriptor> sources) => utf8.encode(jsonEncode({
      'schemaVersion': 1, 'sources': sources.map((s) => s.toJson()).toList(),
    }));
    await store.replace(batch([a, b]));
    expect((await store.access()).enabled, isEmpty);
    await Future.wait([store.setEnabled(a, true), reopened.setEnabled(b, true)]);
    final before = await reopened.access();
    expect(before.enabled, hasLength(2));
    await store.setEnabled(a, false);
    expect((await reopened.access()).allows(a), isFalse);
    await store.setEnabled(a, true);
    expect((await reopened.access()).retains(before, a), isFalse);
    await store.replace(batch([changed, b]));
    expect((await reopened.access()).allows(changed), isFalse);
    await expectLater(store.setEnabled(a, true), throwsFormatException);
    await store.replace(batch([a, b]));
    expect((await reopened.access()).allows(a), isFalse);
    await store.remove(b);
    await store.merge(batch([b]));
    expect((await reopened.access()).enabled, isEmpty);
    await store.setEnabled(a, true);
    final file = File('${store.file.parent.path}/access-v1.json');
    final original = await file.readAsString();
    await file.writeAsString(original.replaceFirst('checksum', 'corrupt'));
    expect((await reopened.access()).enabled, isEmpty);
    await file.writeAsString('x' * 25000);
    expect((await reopened.access()).enabled, isEmpty);
    await file.writeAsString('{');
    expect((await reopened.access()).enabled, isEmpty);
    final disabled = descriptor('First', status: 'disabled');
    await store.replace(batch([disabled]));
    await expectLater(store.setEnabled(disabled, true), throwsFormatException);
    final old = descriptor('First', reviewed: '2000-01-01');
    await store.replace(batch([old]), today: DateTime(2000));
    await expectLater(store.setEnabled(old, true), throwsFormatException);
    await expectLater(store.replace(utf8.encode(jsonEncode({
      'schemaVersion': 1, 'sources': [{...a.toJson(), 'granted': true}],
    }))), throwsFormatException);
  });

  testWidgets('management shows scope, cancel stays offline, enable and revoke', (tester) async {
    final catalog = FixtureCatalog([descriptor('First')])..enabled = false;
    await tester.pumpWidget(MaterialApp(home: NovelCatalogPage(store: catalog)));
    await tester.pumpAndSettle();
    for (final action in ['Cancel', 'Enable']) {
      await tester.tap(find.text('Enable source: First'));
      await tester.pumpAndSettle();
      expect(find.textContaining('OPDS endpoints'), findsOneWidget);
      expect(find.textContaining('example.org/rights'), findsWidgets);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      expect(catalog.enabled, action == 'Enable');
    }
    await tester.tap(find.text('Revoke access: First'));
    await tester.pumpAndSettle();
    expect(catalog.enabled, isFalse);
  });

  testWidgets('legacy discovery requires an explicit upgrade for reading', (tester) async {
    final catalog = FixtureCatalog([descriptor('First')]);
    await tester.pumpWidget(MaterialApp(home: NovelCatalogPage(store: catalog)));
    await tester.pumpAndSettle();
    for (final action in ['Cancel', 'Enable']) {
      await tester.tap(find.text('Enable reading'));
      await tester.pumpAndSettle();
      expect(find.textContaining('open TXT'), findsOneWidget);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      expect(catalog.readingAllowed, action == 'Enable');
      expect(catalog.enabled, isTrue);
    }
    expect(find.text('Enable reading'), findsNothing);
  });

  testWidgets('ungranted discovery and submitted search stay offline', (tester) async {
    final catalog = FixtureCatalog([descriptor('First')])..enabled = false;
    var calls = 0;
    final history = FixtureHistory();
    await tester.pumpWidget(MaterialApp(home: NovelHomePage(
      store: NovelStore(Directory.systemTemp), catalog: catalog, history: history,
      service: NovelDiscoveryService(booksLoader: (_) async { calls++; return []; }))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enable a reviewed'), findsOneWidget);
    await tester.tap(find.text('Title, author or keyword'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'offline');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.textContaining('Enable a reviewed'), findsOneWidget);
    expect(history.saved, isEmpty);
    expect(calls, 0);
  });

  testWidgets('revoked search drops late replies even after re-enable', (tester) async {
    final a = descriptor('First');
    final catalog = FixtureCatalog([a]);
    final reply = Completer<List<OnlineNovel>>();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: NovelSearchPage(
      store: NovelStore(Directory.systemTemp), catalog: catalog, history: FixtureHistory(),
      service: NovelDiscoveryService(booksLoader: (_) { calls++; return reply.future; }))));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Late');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(calls, 1);
    await catalog.setEnabled(a, false);
    await catalog.setEnabled(a, true);
    reply.complete([OnlineNovel('late', 'Late book', 'Writer', a.catalogUrl)]);
    await tester.pumpAndSettle();
    expect(find.text('Late book'), findsNothing);
    expect(calls, 1);
  });

  testWidgets('home opens separate search, typing is offline; submit records and ranks',
      (tester) async {
    var calls = 0;
    final catalog = FixtureCatalog([descriptor('First'), descriptor('Second')]);
    final history = FixtureHistory();
    final store = NovelStore(Directory.systemTemp);
    final service = NovelDiscoveryService(booksLoader: (source) async {
      calls++;
      return [OnlineNovel(source.key, source.key == 'Second' ? '星光' : '星光故事',
        'Author', source.catalogUrl),
        OnlineNovel('irrelevant', 'Other', 'Author', source.catalogUrl)];
    });
    await tester.pumpWidget(MaterialApp(home: NovelHomePage(store: store,
      catalog: catalog, history: history, service: service)));
    await tester.pumpAndSettle();
    expect(calls, 1);
    await tester.tap(find.text('Title, author or keyword'));
    await tester.pumpAndSettle();
    expect(find.byType(NovelSearchPage), findsOneWidget);
    await tester.enterText(find.byType(TextField), '星光');
    expect(calls, 1);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(calls, 3);
    expect(history.saved, ['星光']);
    expect(find.text('星光故事'), findsOneWidget);
    final cards = find.byType(Card);
    expect(cards, findsNWidgets(2));
    expect(find.descendant(of: cards.first, matching: find.text('星光')), findsOneWidget);
    expect(find.text('Other'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(NovelHomePage), findsOneWidget);
    await tester.tap(find.text('Title, author or keyword'));
    await tester.pumpAndSettle();
    expect(find.text('星光'), findsOneWidget);
  });

  testWidgets('cancel drops the pending discovery until an explicit retry', (tester) async {
    final a = descriptor('First');
    final reply = Completer<List<OnlineNovel>>();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: NovelHomePage(
      store: NovelStore(Directory.systemTemp), catalog: FixtureCatalog([a]),
      service: NovelDiscoveryService(booksLoader: (_) async {
        if (++calls == 1) return reply.future;
        return [OnlineNovel('new', 'New book', 'Writer', a.catalogUrl)];
      }))));
    await tester.pump();
    await tester.tap(find.text('Cancel'));
    reply.complete([OnlineNovel('late', 'Late book', 'Writer', a.catalogUrl)]);
    await tester.pumpAndSettle();
    expect(find.text('Late book'), findsNothing);
    expect(calls, 1);
    await tester.tap(find.text('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('New book'), findsOneWidget);
    expect(calls, 2);
  });

  testWidgets('homepage loads enabled catalog automatically', (tester) async {
    var calls = 0;
    final catalog = FixtureCatalog([descriptor('First')]);
    await tester.pumpWidget(MaterialApp(home: NovelHomePage(
      store: NovelStore(Directory.systemTemp), catalog: catalog,
      service: NovelDiscoveryService(booksLoader: (s) async {
        calls++;
        return [OnlineNovel('book', 'Original book', 'Original author', s.catalogUrl)];
      }),
    )));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Source catalog'), findsOneWidget);
    expect(find.text('Original book'), findsOneWidget);
    expect(find.text('Recommendations, rankings and updates are not provided by this catalog.'),
      findsOneWidget);
  });

  testWidgets('homepage uses actual explicit feed fields, not invented rankings', (tester) async {
    final catalog = FixtureCatalog([descriptor('First')]);
    await tester.pumpWidget(MaterialApp(home: NovelHomePage(
      store: NovelStore(Directory.systemTemp), catalog: catalog,
      service: NovelDiscoveryService(catalogLoader: (s) async {
        final a = OnlineNovel('a', 'Recommended', 'Author', s.catalogUrl);
        final b = OnlineNovel('b', 'Ranked', 'Author', s.catalogUrl);
        return OnlineNovelCatalog([a, b], recommendations: [a], rankings: [b]);
      }),
    )));
    await tester.pumpAndSettle();
    expect(find.text('Source recommendations'), findsOneWidget);
    expect(find.text('Source rankings'), findsOneWidget);
    expect(find.text('Source updates'), findsNothing);
  });

  testWidgets('tab selection loads only selected source, late responses cannot replace the new source',
      (tester) async {
    final a = descriptor('First');
    final b = descriptor('Second', format: 'opds2');
    final pending = Completer<List<OnlineNovel>>();
    final calls = <String>[];
    final service = NovelDiscoveryService(
      booksLoader: (s) {
        calls.add(s.key);
        if (calls.length > 1) return Future.value(<OnlineNovel>[]);
        return pending.future;
      },
      previewLoader: (s) async {
        calls.add(s.key);
        return const OpdsPreview([OpdsPublication('Second book', ['Writer'])], false);
      },
    );
    await tester.pumpWidget(MaterialApp(home: NovelHomePage(
      store: NovelStore(Directory.systemTemp), catalog: FixtureCatalog([a, b]),
      service: service)));
    await tester.pump();
    expect(calls, ['First']);
    await tester.tap(find.text('Second'));
    await tester.pumpAndSettle();
    expect(calls, ['First', 'Second']);
    pending.complete([OnlineNovel('late', 'Late book', 'Writer', a.catalogUrl)]);
    await tester.pumpAndSettle();
    expect(find.text('Second book'), findsOneWidget);
    expect(find.text('Late book'), findsNothing);
    await tester.drag(find.byType(TabBarView), const Offset(650, 0));
    await tester.pumpAndSettle();
    expect(find.text('Second book'), findsNothing);
    expect(find.text('Late book'), findsNothing);
    await tester.tap(find.text('Second'));
    await tester.pumpAndSettle();
    expect(find.text('Second book'), findsOneWidget);
    expect(calls, ['First', 'Second', 'First']);
  });

  testWidgets('retain selected identity on reorder, purge replaced and unavailable catalogs',
      (tester) async {
    final store = NovelStore(Directory.systemTemp);
    final a = descriptor('First');
    final b = descriptor('Second');
    var calls = 0;
    final service = NovelDiscoveryService(booksLoader: (s) async {
      calls++;
      return [OnlineNovel('id', 'Book from ${s.key}', 'Writer', s.catalogUrl)];
    });
    Future<void> show(List<NovelSourceDescriptor> sources) async {
      await tester.pumpWidget(MaterialApp(home: NovelHomePage(
        store: store, catalog: FixtureCatalog(sources, approved: [a, b]), service: service)));
      await tester.pumpAndSettle();
    }
    await show([a, b]);
    await tester.tap(find.text('Second'));
    await tester.pumpAndSettle();
    await show([b, a, descriptor('Third')]);
    expect(find.text('Book from Second'), findsOneWidget);
    await show([descriptor('Second', path: 'changed'), a]);
    expect(find.text('Book from Second'), findsNothing);
    await show([a, descriptor('Disabled', status: 'disabled'),
      descriptor('Expired', reviewed: '2000-01-01'), descriptor('Legacy', format: 'opds1')]);
    expect(find.byType(Tab), findsOneWidget);
    expect(find.text('First'), findsOneWidget);
    expect(find.text('Book from First'), findsOneWidget);
    await show([]);
    expect(find.byType(TabBarView), findsNothing);
    expect(find.textContaining('No eligible sources'), findsOneWidget);
    expect(find.text('Title, author or keyword'), findsOneWidget);
    expect(calls, 2);
  });

  testWidgets('removing the source during a request drops its data and loads the enabled fallback',
      (tester) async {
    final a = descriptor('First');
    final catalog = FixtureCatalog([a, descriptor('Second')]);
    final pending = Completer<List<OnlineNovel>>();
    final calls = <String>[];
    await tester.pumpWidget(MaterialApp(home: NovelHomePage(
      store: NovelStore(Directory.systemTemp), catalog: catalog,
      service: NovelDiscoveryService(booksLoader: (s) {
        calls.add(s.key);
        if (s.key == 'Second') return Future.value(<OnlineNovel>[]);
        return pending.future;
      }))));
    await tester.pump();
    catalog.sources.removeAt(0);
    pending.complete([OnlineNovel('removed', 'Removed title', 'Author', a.catalogUrl)]);
    await tester.pumpAndSettle();
    expect(find.text('Removed title'), findsNothing);
    expect(find.text('First'), findsNothing);
    expect(find.text('Second'), findsOneWidget);
    expect(calls, ['First', 'Second']);
  });

  for (final brightness in Brightness.values) {
    testWidgets('scrollable narrow $brightness tabs keep error and empty states separate',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final sources = [for (var i = 0; i < 5; i++) descriptor('Catalog$i')];
      await tester.pumpWidget(MaterialApp(theme: ThemeData(brightness: brightness),
        home: NovelHomePage(store: NovelStore(Directory.systemTemp),
          catalog: FixtureCatalog(sources),
          service: NovelDiscoveryService(booksLoader: (s) async {
            if (s.key == 'Catalog0') throw StateError('private error');
            return [];
          }))));
      await tester.pumpAndSettle();
      expect(find.textContaining('Source unavailable'), findsOneWidget);
      expect(find.textContaining('private error'), findsNothing);
      await tester.tap(find.text('Refresh'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Source unavailable'), findsOneWidget);
      await tester.drag(find.text('Catalog0'), const Offset(-520, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Catalog4'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Source unavailable'), findsNothing);
      expect(find.text('No books returned'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
