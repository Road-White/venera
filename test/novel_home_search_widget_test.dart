import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/novel_search_history.dart';
import 'package:venera/foundation/novel/novel_search_service.dart';
import 'package:venera/foundation/novel/online.dart';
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

NovelSourceDescriptor descriptor(String key) => NovelSourceDescriptor(
  key: key, name: key, version: '1.0.0',
  catalogUrl: Uri.parse('https://example.org/$key'),
  rightsUrl: Uri.parse('https://example.org/rights'),
  format: 'chapter-json', status: 'active',
  lastReviewed: DateTime.now().toIso8601String().substring(0, 10),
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
    await tester.tap(find.text('Load catalogs'));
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
    await tester.tap(find.text('Load catalogs'));
    await pumpConsentDialog(tester);
    await tester.tap(consentAction('Continue once'));
    await tester.pumpAndSettle();
    expect(find.text('Source recommendations'), findsOneWidget);
    expect(find.text('Source rankings'), findsOneWidget);
    expect(find.text('Source updates'), findsNothing);
  });
}
