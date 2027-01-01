import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/pages/comic_source_page.dart';
import 'package:venera/utils/translations.dart';

class _LongNameSource implements ComicSource {
  @override
  String get key => 'long_name_layout_fixture';

  @override
  String get name => 'Browserling Webcomic (personal, noncommercial)';

  @override
  String get version => '1.0.0';

  @override
  AccountConfig? get account => null;

  @override
  Map<String, Map<String, dynamic>>? get settings => null;

  @override
  Map<String, Map<String, dynamic>>? getSettingsDynamic() => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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

  testWidgets('installed long source names stay clear of the action buttons', (
    tester,
  ) async {
    final source = _LongNameSource();
    final sources = ComicSourceManager();
    sources.add(source);
    sources.updateAvailableUpdates({source.key: '1.1.0'});
    addTearDown(() => sources.remove(source.key));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: ComicSourcePage()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final title = find.text(source.name);
    final titleBounds = tester.getRect(title);
    final row = find.ancestor(of: title, matching: find.byType(ListTile));
    expect(
      find.descendant(of: row, matching: find.text('1.0.0')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.text('New Version')),
      findsOneWidget,
    );
    for (final label in ['Edit', 'Update', 'Delete']) {
      final action = find.descendant(of: row, matching: find.byTooltip(label));
      expect(action.hitTestable(), findsOneWidget);
      expect(
        tester.getRect(action).left,
        greaterThanOrEqualTo(titleBounds.right),
      );
    }
  });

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
