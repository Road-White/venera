import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
import 'package:venera/pages/novel/catalog_page.dart';

NovelSourceDescriptor source(String status) => NovelSourceDescriptor(
  key: 'fixture', name: 'Original test source', version: '1.0.0',
  catalogUrl: Uri.parse('https://example.org/catalog'), format: 'opds2',
  rightsUrl: Uri.parse('https://example.org/terms'), status: status,
  lastReviewed: '2026-12-28',
);

class FixtureCatalogStore extends NovelCatalogStore {
  FixtureCatalogStore(this.sources) : super(Directory.systemTemp);
  final List<NovelSourceDescriptor> sources;

  @override
  Future<List<NovelSourceDescriptor>> load({DateTime? today}) async => sources;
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
