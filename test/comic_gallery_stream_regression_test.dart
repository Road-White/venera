import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:venera/foundation/image_provider/reader_image.dart';
import 'package:venera/utils/io.dart' show overrideIO;
import 'package:venera/pages/reader/gallery_loading.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);
  for (final initialPage in [1, 2]) {
    testWidgets('same-stream dependency change starting at page $initialPage', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final tmp = Directory.systemTemp.createTempSync('same-stream-reader-');
        addTearDown(() => tmp.deleteSync(recursive: true));
        final file = File('${tmp.path}/2.png')
          ..writeAsBytesSync(
            base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAEAAAABgCAIAAAAip+O/AAAAp0lEQVR4nO3PUQkAIBTAwNfEBPYPYiFD+HEIgwW4zTr764YLGtCCBrSgAS1oQAsa0IIGtKABLWhACxrQgga0oAEtaEALGtCCBrSgAS1oQAsa0IIGtKABLWhACxrQgga0oAEtaEALGtCCBrSgAS1oQAsa0IIGtKABLWhACxrQgga0oAEtaEALGtCCBrSgAS1oQAsa0IIGtKABLWhACxrQgga0oAEteOwCiK3ph1LEOPYAAAAASUVORK5CYII=',
            ),
          );
        final redFile = File('${tmp.path}/1.png')
          ..writeAsBytesSync(
            base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAEAAAABgCAIAAAAip+O/AAAAp0lEQVR4nO3PQQ0AIBDAsFPCB/+20IEIHg3Jkgno5qz9dcMFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWPHYBuQSpluM1jYoAAAAASUVORK5CYII=',
            ),
          );
        final providers = {
          1: ReaderImageProvider(
            'file://${redFile.path}',
            null,
            'synthetic',
            '',
            1,
          ),
          2: ReaderImageProvider(
            'file://${file.path}',
            null,
            'synthetic',
            '',
            2,
          ),
        };
        final precached = <int>{};
        final query = ValueNotifier(const MediaQueryData(size: Size(320, 640)));
        final theme = ValueNotifier(ThemeData.light());
        addTearDown(theme.dispose);
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(query.dispose);
        final controller = PageController(initialPage: initialPage);
        addTearDown(controller.dispose);
        final key = GlobalKey();
        await overrideIO(() async {
          final gallery = PhotoViewGallery.builder(
            itemCount: 5,
            pageController: controller,
            builder: (context, index) {
              if (!providers.containsKey(index)) {
                return PhotoViewGalleryPageOptions.customChild(
                  child: const SizedBox(),
                );
              }
              if (initialPage == 1 && index == 1 && precached.add(2)) {
                unawaited(precacheImage(providers[2]!, context));
              }
              return PhotoViewGalleryPageOptions(
                imageProvider: providers[index]!,
                fit: BoxFit.contain,
              );
            },
            loadingBuilder: buildReaderGalleryLoading,
          );
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ValueListenableBuilder<ThemeData>(
                  valueListenable: theme,
                  child: ValueListenableBuilder<MediaQueryData>(
                    valueListenable: query,
                    child: RepaintBoundary(key: key, child: gallery),
                    builder: (context, data, child) =>
                        MediaQuery(data: data, child: child!),
                  ),
                  builder: (context, data, child) =>
                      Theme(data: data, child: child!),
                ),
              ),
            ),
          );
          for (var i = 0; i < 30; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 40));
            await tester.pump(const Duration(milliseconds: 70));
            if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
              break;
            }
          }
          Future<void> verifyColor(List<int> color) async {
            final boundary =
                key.currentContext!.findRenderObject() as RenderRepaintBoundary;
            final frame = await boundary.toImage();
            final data = await frame.toByteData();
            final center =
                ((frame.height ~/ 2) * frame.width + frame.width ~/ 2) * 4;
            print('actual center ${data!.buffer.asUint8List(center, 3)}');
            frame.dispose();
            expect(data.buffer.asUint8List(center, 3), color);
            expect(find.byType(CircularProgressIndicator), findsNothing);
          }

          if (initialPage == 1) {
            await verifyColor([230, 30, 35]);
            expect(precached, {2});
            await tester.drag(
              find.byType(PhotoViewGallery),
              const Offset(-290, 0),
            );
            for (var i = 0; i < 15; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 40));
              await tester.pump(const Duration(milliseconds: 90));
            }
            expect(controller.page, closeTo(2, 0.01));
          }
          await verifyColor([31, 211, 45]);
          query.value = query.value.copyWith(size: const Size(320, 639));
          await tester.pump();
          for (var i = 0; i < 10; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
            await tester.pump(const Duration(milliseconds: 100));
          }
          print(
            'after query change loading=${find.byType(CircularProgressIndicator).evaluate().length}',
          );
          await verifyColor([31, 211, 45]);
          theme.value = ThemeData.dark();
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 150));
          await verifyColor([31, 211, 45]);
          query.value = query.value.copyWith(
            textScaler: TextScaler.linear(1.6),
          );
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 150));
          await verifyColor([31, 211, 45]);
          await tester.pumpWidget(const SizedBox());
        });
      });
    });
  }

  testWidgets(
    'gallery progress and original error retry remain usable on narrow screen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Widget view(Widget Function(BuildContext) builder) => MaterialApp(
        home: Scaffold(body: Builder(builder: builder)),
      );
      await tester.pumpWidget(
        view((context) => buildReaderGalleryLoading(context, null)),
      );
      expect(
        tester
            .widget<CircularProgressIndicator>(
              find.byType(CircularProgressIndicator),
            )
            .value,
        isNull,
      );
      await tester.pumpWidget(
        view(
          (context) => buildReaderGalleryLoading(
            context,
            const ImageChunkEvent(
              cumulativeBytesLoaded: 1,
              expectedTotalBytes: 4,
            ),
          ),
        ),
      );
      expect(
        tester
            .widget<CircularProgressIndicator>(
              find.byType(CircularProgressIndicator),
            )
            .value,
        0.25,
      );
      var retryCount = 0;
      await tester.pumpWidget(
        view(
          (context) => buildReaderGalleryError(
            context,
            'Synthetic failure',
            null,
            () => retryCount++,
          ),
        ),
      );
      expect(find.text('Synthetic failure'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.tap(find.text('Retry'.tl));
      await tester.pump();
      expect(retryCount, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
