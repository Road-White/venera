import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);

  for (final locale in [const Locale('en', 'US'), const Locale('zh', 'CN')]) {
    testWidgets(
      'favorite actions have independent real tap semantics: $locale',
      (tester) async {
        final oldLocale = appdata.settings['language'];
        appdata.settings['language'] =
            '${locale.languageCode}-${locale.countryCode}';
        addTearDown(() => appdata.settings['language'] = oldLocale);
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        int created = 0;
        int sorted = 0;
        String? selected;
        final menuLabel = 'Local folder options'.tl;
        final selectLabel = 'Select a folder'.tl;
        final localLabel = 'Local'.tl;
        final addLabel = 'Add to favorites'.tl;
        if (locale.languageCode == 'zh') {
          expect(menuLabel, '本地收藏夹选项');
          expect(selectLabel, '选择一个文件夹');
        }

        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.6)),
              child: child!,
            ),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => Column(
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.local_activity),
                        Text(localLabel),
                        const Spacer(),
                        MenuButton(
                          semanticLabel: menuLabel,
                          entries: [
                            MenuEntry(
                              icon: Icons.add,
                              text: 'Create'.tl,
                              onClick: () => created++,
                            ),
                            MenuEntry(
                              icon: Icons.reorder,
                              text: 'Sort'.tl,
                              onClick: () => sorted++,
                            ),
                          ],
                        ),
                      ],
                    ),
                    ListTile(
                      title: Text(addLabel),
                      trailing: Select(
                        semanticLabel: selectLabel,
                        current: selected,
                        values: const ['CI'],
                        minWidth: 112,
                        onTap: (index) =>
                            setState(() => selected = ['CI'][index]),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final menuFinder = find.bySemanticsLabel(
          RegExp(RegExp.escape(menuLabel)),
        );
        final selectFinder = find.bySemanticsLabel(
          RegExp(RegExp.escape(selectLabel)),
        );
        expect(menuFinder, findsOneWidget);
        expect(selectFinder, findsOneWidget);
        final menuNode = tester.getSemantics(menuFinder);
        final selectNode = tester.getSemantics(selectFinder);
        expect(menuNode.id, isNot(selectNode.id));
        expect(
          menuNode.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
        );
        expect(
          selectNode.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
        );
        expect(
          menuNode.getSemanticsData().label,
          isNot(contains('$localLabel\n')),
        );
        expect(selectNode.getSemanticsData().label, isNot(contains(addLabel)));
        expect(find.semantics.byLabel(localLabel).evaluate().length, 1);
        expect(find.semantics.byLabel(addLabel).evaluate().length, 1);
        final menuData = menuNode.getSemanticsData();
        expect(
          menuData.label.contains('more'.tl) ||
              menuData.tooltip.contains('more'.tl),
          isTrue,
        );
        expect(find.text(localLabel), findsOneWidget);
        expect(find.text(addLabel), findsOneWidget);
        expect(find.byTooltip('more'.tl), findsOneWidget);

        // Use the actual accessibility tap action with narrow large text.
        tester.semantics.tap(
          find.semantics.byLabel(RegExp(RegExp.escape(menuLabel))),
        );
        await tester.pumpAndSettle();
        expect(find.text('Create'.tl), findsOneWidget);
        expect(find.text('Sort'.tl), findsOneWidget);
        await tester.tap(find.text('Create'.tl));
        await tester.pumpAndSettle();
        expect(created, 1);
        expect(sorted, 0);
        tester.semantics.tap(
          find.semantics.byLabel(RegExp(RegExp.escape(selectLabel))),
        );
        await tester.pumpAndSettle();
        expect(find.text('CI'), findsOneWidget);
        await tester.tap(find.text('CI'));
        await tester.pumpAndSettle();
        expect(selected, 'CI');
        expect(find.text('CI'), findsOneWidget);
        final selectedData = tester
            .getSemantics(selectFinder)
            .getSemanticsData();
        expect(selectedData.label, contains(selectLabel));
        expect(
          selectedData.label.contains('CI') ||
              selectedData.value.contains('CI'),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('unlabelled MenuButton and Select keep original tap behavior', (
    tester,
  ) async {
    var called = 0;
    var choice = -1;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              MenuButton(
                entries: [MenuEntry(text: 'Menu', onClick: () => called++)],
              ),
              Select(
                current: 'Selection',
                minWidth: 180,
                values: const ['CI'],
                onTap: (index) => choice = index,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('more'.tl));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Menu'));
    await tester.pumpAndSettle();
    expect(called, 1);
    await tester.tap(find.text('Selection'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CI'));
    await tester.pumpAndSettle();
    expect(choice, 0);
    expect(tester.takeException(), isNull);
  });
}
