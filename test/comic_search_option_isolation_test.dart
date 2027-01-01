import 'dart:collection';
import 'dart:io';
import 'package:venera/foundation/app.dart';
import 'package:venera/pages/search_result_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_source/search_option_selection.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/pages/search_page.dart';
import 'package:venera/utils/translations.dart';

final requests = <(String, List<String>)>[];

ComicSource fixtureSource(String key, String prefix) => ComicSource(
  key,
  key,
  null,
  null,
  null,
  null,
  [],
  SearchPageData(
    [
      SearchOptions(
        LinkedHashMap.of({
          '${prefix}_default': '$prefix default',
          '${prefix}_other': '$prefix other',
        }),
        'Filter',
        'select',
        null,
      ),
    ],
    (keyword, page, options) async {
      requests.add((key, List.of(options)));
      return options.contains('${prefix}_default') ||
              options.contains('${prefix}_other')
          ? const Res(<Comic>[], subData: 1)
          : const Res.error('wrong filter');
    },
    null,
  ),
  null,
  null,
  null,
  null,
  null,
  null,
  '',
  '',
  '1.0.0',
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  false,
  false,
  null,
  null,
);

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await AppTranslation.init();
  });
  setUp(() {
    requests.clear();
    ComicSourceManager().add(fixtureSource('sourceA', 'A'));
    ComicSourceManager().add(fixtureSource('sourceB', 'B'));
    appdata.settings['searchSources'] = ['sourceA', 'sourceB'];
    appdata.settings['defaultSearchTarget'] = 'sourceA';
  });
  tearDown(() {
    ComicSourceManager().remove('sourceA');
    ComicSourceManager().remove('sourceB');
    appdata.settings['searchSources'] = <String>[];
    appdata.settings['defaultSearchTarget'] = null;
  });

  test(
    'reloaded source metadata resets only its own selection and seed copies',
    () {
      final selections = SearchOptionSelection();
      final a = ComicSource.find('sourceA')!.searchPageData!;
      final b = ComicSource.find('sourceB')!.searchPageData!;
      final chosen = ['A_other'];
      selections.seed('sourceA', a, chosen);
      selections.forSource('sourceB', b)[0] = 'B_other';
      chosen[0] = 'A_default';
      expect(selections.forSource('sourceA', a), ['A_other']);
      final reloaded = fixtureSource('sourceA', 'A2').searchPageData!;
      expect(selections.forSource('sourceA', reloaded), ['A2_default']);
      expect(selections.forSource('sourceB', b), ['B_other']);
    },
  );

  testWidgets('automatic source fallback cannot send previous source filter', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: SearchPage()));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SearchOptionWidget>(find.byType(SearchOptionWidget)).value,
      'A_default',
    );
    await tester.tap(find.text('A other'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SearchOptionWidget>(find.byType(SearchOptionWidget)).value,
      'A_other',
    );
    appdata.settings['searchSources'] = ['sourceB'];
    await tester.pumpAndSettle();
    final option = tester.widget<SearchOptionWidget>(
      find.byType(SearchOptionWidget),
    );
    expect(option.sourceKey, 'sourceB');
    final response = await ComicSource.find(
      'sourceB',
    )!.searchPageData!.loadPage!('fixture', 1, [option.value]);
    expect(response.error, isFalse, reason: 'Filter from A is invalid for B');
    expect(option.value, 'B_default');
  });

  testWidgets('separate source choices survive aggregate toggle and return', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: SearchPage()));
    await tester.pumpAndSettle();
    String value() => tester
        .widget<SearchOptionWidget>(find.byType(SearchOptionWidget))
        .value;
    await tester.tap(find.text('A other'));
    await tester.pumpAndSettle();
    expect(value(), 'A_other');
    await tester.tap(find.text('sourceB'));
    await tester.pumpAndSettle();
    expect(value(), 'B_default');
    await tester.tap(find.text('B other'));
    await tester.pumpAndSettle();
    expect(value(), 'B_other');
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(find.byType(SearchOptionWidget), findsNothing);
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(value(), 'B_other');
    await tester.tap(find.text('sourceA'));
    await tester.pumpAndSettle();
    expect(value(), 'A_other');
    await tester.tap(find.text('sourceB'));
    await tester.pumpAndSettle();
    expect(value(), 'B_other');
  });

  testWidgets(
    'result dialog changes do not mutate caller or mix source filters',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync(
        'comic-search-options-',
      );
      addTearDown(() {
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      });
      App.dataPath = directory.path;
      App.cachePath = directory.path;
      appdata.settings['webdav'] = <String>[];
      final callerOptions = <String>['A_other'];
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          home: Material(
            child: SearchResultPage(
              text: 'fixture',
              sourceKey: 'sourceA',
              options: callerOptions,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(requests.last.$1, 'sourceA');
      expect(requests.last.$2, ['A_other']);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('sourceB'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SearchOptionWidget>(find.byType(SearchOptionWidget))
            .value,
        'B_default',
      );
      await tester.tap(find.text('B other'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(requests.last.$1, 'sourceB');
      expect(requests.last.$2, ['B_other']);
      expect(callerOptions, ['A_other']);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('sourceA'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<SearchOptionWidget>(find.byType(SearchOptionWidget))
            .value,
        'A_other',
      );
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(requests.last.$1, 'sourceA');
      expect(requests.last.$2, ['A_other']);
      expect(callerOptions, ['A_other']);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        // Wait for saveData's asynchronous fixture-file write to finish.
        for (
          var i = 0;
          i < 100 && !File('${directory.path}/appdata.json').existsSync();
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        if (directory.existsSync()) directory.deleteSync(recursive: true);
      });
    },
  );
}
