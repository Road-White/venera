import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/pages/comic_source_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await AppTranslation.init();
  });

  const old = 'https://example.org/old/index.json';
  const fresh = 'https://example.org/new/index.json';
  List entries(String name) => [
    {'name': name, 'key': name, 'version': '1.0.0', 'fileName': '$name.js'},
  ];

  testWidgets('refresh then Add before closing uses refreshed repository', (
    tester,
  ) async {
    final added = <String>[];
    final saved = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicSourceList(
          (url) async {
            added.add(url);
          },
          initialUrl: old,
          fetchEntries: (url) async => entries(url == old ? 'old' : 'new'),
          saveUrl: saved.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('old'), findsOneWidget);
    await tester.enterText(find.byType(TextField), fresh);
    await tester.tap(find.text('Refresh'));
    await tester.pumpAndSettle();
    expect(find.text('new'), findsOneWidget);
    expect(saved, isEmpty);
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(added, ['https://example.org/new/new.js']);
    expect(saved, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(saved, [fresh]);
  });

  testWidgets('late refresh cannot overwrite newer loaded entries', (
    tester,
  ) async {
    final pending = <String, Completer<List>>{};
    final added = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicSourceList(
          (url) async {
            added.add(url);
          },
          initialUrl: old,
          fetchEntries: (url) => (pending[url] = Completer<List>()).future,
          saveUrl: (_) {},
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField), fresh);
    await tester.tap(find.text('Refresh'));
    await tester.pump();
    pending[fresh]!.complete(entries('new'));
    await tester.pumpAndSettle();
    pending[old]!.complete(entries('old'));
    await tester.pumpAndSettle();
    expect(find.text('new'), findsOneWidget);
    expect(find.text('old'), findsNothing);
    await tester.enterText(
      find.byType(TextField),
      'https://example.org/unloaded/index.json',
    );
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(added, ['https://example.org/new/new.js']);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
