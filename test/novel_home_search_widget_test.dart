import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/novel_search_history.dart';
import 'package:venera/foundation/novel/novel_search_service.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/pages/novel/novel_home_page.dart';

class FixtureCatalog extends NovelCatalogStore {
  FixtureCatalog(this.sources) : super(Directory.systemTemp);
  final List<NovelSourceDescriptor> sources;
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

/// The confirmation route keeps the loading indicator alive until the user
/// answers. Wait only for the finite dialog-entry animation, not all app frames.
Future<void> pumpConsentDialog(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  expect(find.byType(AlertDialog), findsOneWidget);
  expect(find.text('Access online sources?'), findsOneWidget);
}

Finder consentAction(String label) => find.descendant(
  of: find.byType(AlertDialog), matching: find.text(label));

void main() {
  testWidgets('home opens separate search, cancel is offline; submit records and ranks',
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
    expect(calls, 0);
    await tester.tap(find.text('Title, author or keyword'));
    await tester.pumpAndSettle();
    expect(find.byType(NovelSearchPage), findsOneWidget);
    await tester.enterText(find.byType(TextField), '星光');
    expect(calls, 0);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await pumpConsentDialog(tester);
    expect(calls, 0);
    await tester.tap(consentAction('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(history.saved, isEmpty);
    await tester.tap(find.byTooltip('Search'));
    await pumpConsentDialog(tester);
    expect(calls, 0);
    await tester.tap(consentAction('Continue once'));
    await tester.pumpAndSettle();
    expect(calls, 2);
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

  testWidgets('homepage loads catalog only after explicit consent', (tester) async {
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
    expect(calls, 0);
    await tester.tap(find.text('Load catalog'));
    await pumpConsentDialog(tester);
    await tester.tap(consentAction('Continue once'));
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
    await tester.tap(find.text('Load catalog'));
    await pumpConsentDialog(tester);
    await tester.tap(consentAction('Continue once'));
    await tester.pumpAndSettle();
    expect(find.text('Source recommendations'), findsOneWidget);
    expect(find.text('Source rankings'), findsOneWidget);
    expect(find.text('Source updates'), findsNothing);
  });

  Future<void> loadTab(WidgetTester tester, String key) async {
    await tester.tap(find.text('Load catalog'));
    await pumpConsentDialog(tester);
    expect(find.descendant(of: find.byType(AlertDialog),
      matching: find.textContaining('https://example.org/$key')), findsOneWidget);
    await tester.tap(consentAction('Continue once'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('tab selection is offline, late responses cannot replace the new source',
      (tester) async {
    final a = descriptor('First');
    final b = descriptor('Second', format: 'opds2');
    final pending = Completer<List<OnlineNovel>>();
    final calls = <String>[];
    final service = NovelDiscoveryService(
      booksLoader: (s) {
        calls.add(s.key);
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
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.text('Load catalog'));
    await pumpConsentDialog(tester);
    expect(find.textContaining('https://example.org/Second'), findsNothing);
    await tester.tap(consentAction('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await loadTab(tester, 'First');
    expect(calls, ['First']);
    await tester.tap(find.text('Second'));
    await tester.pumpAndSettle();
    expect(calls, ['First']);
    await loadTab(tester, 'Second');
    await tester.pumpAndSettle();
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
    expect(calls, ['First', 'Second']);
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
        store: store, catalog: FixtureCatalog(sources), service: service)));
      await tester.pumpAndSettle();
    }
    await show([a, b]);
    await tester.tap(find.text('Second'));
    await tester.pumpAndSettle();
    await loadTab(tester, 'Second');
    await tester.pumpAndSettle();
    await show([b, a, descriptor('Third')]);
    expect(find.text('Book from Second'), findsOneWidget);
    await show([descriptor('Second', path: 'changed'), a]);
    expect(find.text('Book from Second'), findsNothing);
    await show([a, descriptor('Disabled', status: 'disabled'),
      descriptor('Expired', reviewed: '2000-01-01'), descriptor('Legacy', format: 'opds1')]);
    expect(find.byType(Tab), findsOneWidget);
    expect(find.text('First'), findsOneWidget);
    await loadTab(tester, 'First');
    await tester.pumpAndSettle();
    expect(find.text('Book from First'), findsOneWidget);
    await show([]);
    expect(find.byType(TabBarView), findsNothing);
    expect(find.textContaining('No eligible sources'), findsOneWidget);
    expect(find.text('Title, author or keyword'), findsOneWidget);
    expect(calls, 2);
  });

  testWidgets('removing the source during a request drops its data without loading the fallback',
      (tester) async {
    final a = descriptor('First');
    final catalog = FixtureCatalog([a, descriptor('Second')]);
    final pending = Completer<List<OnlineNovel>>();
    final calls = <String>[];
    await tester.pumpWidget(MaterialApp(home: NovelHomePage(
      store: NovelStore(Directory.systemTemp), catalog: catalog,
      service: NovelDiscoveryService(booksLoader: (s) {
        calls.add(s.key);
        return pending.future;
      }))));
    await tester.pumpAndSettle();
    await loadTab(tester, 'First');
    catalog.sources.removeAt(0);
    pending.complete([OnlineNovel('removed', 'Removed title', 'Author', a.catalogUrl)]);
    await tester.pumpAndSettle();
    expect(find.text('Removed title'), findsNothing);
    expect(find.text('First'), findsNothing);
    expect(find.text('Second'), findsOneWidget);
    expect(calls, ['First']);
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
      await loadTab(tester, 'Catalog0');
      await tester.pumpAndSettle();
      expect(find.textContaining('Source unavailable'), findsOneWidget);
      expect(find.textContaining('private error'), findsNothing);
      await tester.drag(find.text('Catalog0'), const Offset(-520, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Catalog4'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Source unavailable'), findsNothing);
      await loadTab(tester, 'Catalog4');
      await tester.pumpAndSettle();
      expect(find.text('No books returned'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
