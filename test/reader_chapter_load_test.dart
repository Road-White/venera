import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/pages/reader/chapter_load.dart';
import 'package:venera/utils/translations.dart';

typedef Pages = Res<List<String>>;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);

  late List<List<String>?> results;
  late int starts;
  setUp(() {
    results = [];
    starts = 0;
  });

  Widget view(Future<Pages> Function() load, {int chapter = 2}) => MaterialApp(
    home: Scaffold(
      body: ChapterLoad(
        key: ValueKey(chapter),
        load: load,
        onLoading: () => starts++,
        onFinished: results.add,
        onBackgroundTap: () {},
        builder: (_) => Text(results.last!.join(',')),
      ),
    ),
  );

  testWidgets('timeout unlocks manual retry and ignores late pages', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final slow = Completer<Pages>();
    final fresh = Completer<Pages>();
    var calls = 0;
    Future<Pages> load() => ++calls == 1 ? slow.future : fresh.future;
    await tester.pumpWidget(view(load));
    await tester.pumpWidget(view(load));
    await tester.pump(const Duration(seconds: 29));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Chapter loading timed out'.tl), findsOneWidget);
    expect(results, [null]);
    await tester.pump(const Duration(minutes: 1));
    expect(calls, 1);
    await tester.tap(find.text('Retry'.tl));
    await tester.pump();
    expect(starts, 2);
    expect(calls, 2);
    fresh.complete(const Pages(['fresh']));
    await tester.pump();
    slow.complete(const Pages(['old']));
    await tester.pump();
    expect(results, [
      null,
      ['fresh'],
    ]);
    expect(find.text('fresh'), findsOneWidget);
  });

  testWidgets(
    'sync lookup, async failure, source error and empty pages recover',
    (tester) async {
      var calls = 0;
      Future<Pages> load() {
        switch (++calls) {
          case 1:
            throw StateError('lookup');
          case 2:
            return Future.error(Exception('read'));
          case 3:
            return Future.value(const Pages.error('source failed'));
          case 4:
            return Future.value(const Pages([]));
          default:
            return Future.value(const Pages(['file:///fixture/1.png']));
        }
      }

      await tester.pumpWidget(view(load));
      for (final message in [
        'lookup',
        'read',
        'source failed',
        'This chapter has no pages'.tl,
      ]) {
        await tester.pump();
        expect(
          tester.widget<NetworkError>(find.byType(NetworkError)).message,
          contains(message),
        );
        await tester.tap(find.text('Retry'.tl));
        await tester.pump();
      }
      await tester.pump();
      expect(starts, 5);
      expect(results, [
        null,
        null,
        null,
        null,
        ['file:///fixture/1.png'],
      ]);
    },
  );

  testWidgets('old error cannot interrupt a retry in progress', (tester) async {
    final first = Completer<Pages>();
    final second = Completer<Pages>();
    await tester.pumpWidget(
      view(() => starts == 1 ? first.future : second.future),
    );
    await tester.pump(const Duration(seconds: 30));
    final retry = tester.widget<NetworkError>(find.byType(NetworkError)).retry!;
    retry();
    retry();
    first.completeError(StateError('stale'));
    await tester.pump();
    expect(starts, 2);
    expect(results, [null]);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    second.complete(const Pages(['current']));
    await tester.pump();
    expect(find.text('current'), findsOneWidget);
  });

  testWidgets('replacing a chapter cancels its deadline and result', (
    tester,
  ) async {
    final old = Completer<Pages>();
    await tester.pumpWidget(view(() => old.future));
    await tester.pumpWidget(
      view(() async => const Pages(['third']), chapter: 3),
    );
    await tester.pump();
    old.completeError(StateError('late'));
    await tester.pump(const Duration(minutes: 1));
    expect(results, [
      ['third'],
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing the reader drops results and leaves no active timer', (
    tester,
  ) async {
    final pending = Completer<Pages>();
    await tester.pumpWidget(view(() => pending.future));
    await tester.pumpWidget(const SizedBox());
    pending.complete(const Pages(['closed']));
    await tester.pump();
    expect(results, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
