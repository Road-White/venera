import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
import 'package:venera/pages/novel/catalog_page.dart';

NovelSourceDescriptor source(String status, {String key = 'fixture', String? reviewed}) => NovelSourceDescriptor(
  key: key, name: 'Original test source', version: '1.0.0',
  catalogUrl: Uri.parse('https://example.org/catalog'), format: 'opds2',
  rightsUrl: Uri.parse('https://example.org/terms'), status: status,
  lastReviewed: reviewed ?? DateTime.now().toIso8601String().substring(0, 10),
);

class FixtureCatalogStore extends NovelCatalogStore {
  FixtureCatalogStore(this.sources) : super(Directory.systemTemp);
  final List<NovelSourceDescriptor> sources;

  @override
  Future<List<NovelSourceDescriptor>> load({DateTime? today}) async => sources;
  @override
  Future<NovelAccess> access() async => NovelAccess(await load(), const {});
}

void main() {
  testWidgets('cancel sends no fetch; confirm renders synthetic metadata once', (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: NovelCatalogPage(
      store: FixtureCatalogStore([source('active')]),
      previewLoader: (entry) async {
        calls++;
        expect(entry.key, 'fixture');
        return const OpdsPreview([OpdsPublication('Original title', ['Original author'])], false);
      },
    )));
    await tester.pumpAndSettle();
    final button = find.text('Preview metadata');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Preview OPDS catalog?'), findsOneWidget);
    expect(calls, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview once'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Original title'), findsOneWidget);
    expect(find.text('Original author'), findsOneWidget);
  });

  testWidgets('expired source remains labelled but fresh sources can still preview', (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: NovelCatalogPage(
      store: FixtureCatalogStore([
        source('active', key: 'expired', reviewed: '2000-01-01'),
        source('active'),
      ]),
      previewLoader: (entry) async {
        calls++;
        expect(entry.key, 'fixture');
        return const OpdsPreview([OpdsPublication('Original title', [])], false);
      },
    )));
    await tester.pumpAndSettle();
    expect(find.text('Review expired. Import an updated catalog.'), findsOneWidget);
    final button = find.text('Preview metadata');
    await tester.scrollUntilVisible(button.hitTestable(), 180,
      scrollable: find.descendant(of: find.byType(ListView),
        matching: find.byType(Scrollable)).first);
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview once'));
    await tester.pumpAndSettle();
    expect(calls, 1);
  });

  testWidgets('OPDS search is explicit, cancel preserves preview, reset is offline', (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: OpdsPreviewPage(
      source: source('active'),
      preview: OpdsPreview(const [OpdsPublication('Initial book', [])], false,
        searchEndpoint: Uri.parse('https://example.org/search')),
      searchLoader: (terms) async {
        calls++;
        expect(terms, 'Chinese & English');
        return const OpdsPreview([OpdsPublication('Matching book', ['Author'])], false);
      },
    )));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Chinese & English');
    expect(calls, 0);
    await tester.tap(find.text('Search catalog'));
    await tester.pumpAndSettle();
    expect(find.text('Search online catalog?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(find.text('Initial book'), findsOneWidget);
    await tester.tap(find.text('Search catalog'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search once'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('Matching book'), findsOneWidget);
    await tester.tap(find.text('Back to catalog'));
    await tester.pumpAndSettle();
    expect(find.text('Initial book'), findsOneWidget);
    expect(calls, 1);
  });

  testWidgets('disabled source offers no preview action', (tester) async {
    await tester.pumpWidget(MaterialApp(home: NovelCatalogPage(
      store: FixtureCatalogStore([source('disabled')]),
      previewLoader: (_) async {
        fail('Disabled source must not fetch');
      },
    )));
    await tester.pumpAndSettle();
    expect(find.text('Disabled'), findsOneWidget);
    expect(find.text('Preview metadata'), findsNothing);
  });
}
