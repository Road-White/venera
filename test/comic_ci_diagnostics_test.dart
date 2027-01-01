import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:venera/foundation/image_provider/base_image_provider.dart';
import 'package:venera/foundation/image_provider/reader_image.dart';

const root =
    'file:///storage/emulated/0/Android/data/com.github.wgh136.venera/files/local';
const fixture = '$root/ComicCI0123456789ab/1.png';

// The real reader path points only to our original PNG in the temporary
// directory. No Android or user filesystem is accessed by these host tests.
final class _FixtureIO extends IOOverrides {
  _FixtureIO(this.imagePath, this.fixturePath);
  final String imagePath;
  final String fixturePath;

  @override
  File createFile(String path) =>
      super.createFile(path == imagePath ? fixturePath : path);
}

ReaderImageProvider provider(String path) =>
    ReaderImageProvider(path, null, 'synthetic', '', 99);

void main() {
  test('CI scope is off by default, exact when enabled', () {
    expect(
      provider(fixture).comicCiDiagnosticPage,
      comicCiDiagnostics ? '1' : null,
    );
    expect(
      provider(
        fixture
            .replaceFirst('/storage/emulated/0/', '/sdcard/')
            .replaceFirst('/1.png', '/3.png'),
      ).comicCiDiagnosticPage,
      comicCiDiagnostics ? '3' : null,
    );
    for (final path in [
      'https://example.invalid/ComicCI0123456789ab/1.png',
      'file:///tmp/$fixture',
      fixture.replaceFirst('com.github.wgh136.venera', 'wrong.package'),
      fixture.replaceFirst('/local/', '/downloads/'),
      fixture.replaceFirst('/local/', '/local/other/'),
      fixture.replaceFirst('ComicCI0123456789ab', 'ComicCI0123456789a'),
      fixture.replaceFirst('ComicCI0123456789ab', 'ComicCI0123456789AB'),
      fixture.replaceFirst('ComicCI0123456789ab', 'PrivateBook'),
      fixture.replaceFirst('1.png', '4.png'),
      fixture.replaceFirst('1.png', 'cover.png'),
      '$fixture\n',
      '$fixture?token=not-a-real-secret',
    ]) {
      expect(provider(path).comicCiDiagnosticPage, isNull);
    }
  });

  for (final path in [fixture, fixture.replaceFirst('/local/', '/wrong/')]) {
    testWidgets(
      'actual PhotoView RGB and fixed trace: ${path == fixture ? 'fixture' : 'wrong directory'}',
      (tester) async {
        await tester.runAsync(() async {
          final tmp = Directory.systemTemp.createTempSync('comic-ci-trace-');
          addTearDown(() => tmp.deleteSync(recursive: true));
          // Original synthetic 64x96 solid-red PNG, matches the E2E CBZ.
          final image = File('${tmp.path}/original.png')
            ..writeAsBytesSync(
              base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAEAAAABgCAIAAAAip+O/AAAAp0lEQVR4nO3PQQ0AIBDAsFPCB/+20IEIHg3Jkgno5qz9dcMFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWNKAFDWhBA1rQgBY0oAUNaEEDWtCAFjSgBQ1oQQNa0IAWPHYBuQSpluM1jYoAAAAASUVORK5CYII=',
              ),
            );
          final oldDebugPrint = debugPrint;
          final traces = <String>[];
          debugPrint = (message, {wrapWidth}) {
            if (message != null && message.startsWith('VENERA_COMIC_DIAG')) {
              traces.add(message);
            } else {
              oldDebugPrint(message, wrapWidth: wrapWidth);
            }
          };
          try {
            final key = GlobalKey();
            final controller = PageController(initialPage: 1);
            addTearDown(controller.dispose);
            await IOOverrides.runWithIOOverrides(() async {
              await tester.pumpWidget(
                MaterialApp(
                  home: Scaffold(
                    body: RepaintBoundary(
                      key: key,
                      child: PhotoViewGallery.builder(
                        itemCount: 3,
                        pageController: controller,
                        builder: (context, index) {
                          if (index != 1) {
                            return PhotoViewGalleryPageOptions.customChild(
                              child: const SizedBox(),
                            );
                          }
                          return PhotoViewGalleryPageOptions(
                            imageProvider: provider(path),
                            fit: BoxFit.contain,
                            errorBuilder: (_, error, stack, retry) =>
                                Text('error: $error'),
                          );
                        },
                        loadingBuilder: (_, __) =>
                            const Center(child: Text('loading probe')),
                      ),
                    ),
                  ),
                ),
              );
              for (var i = 0; i < 30; i++) {
                await Future<void>.delayed(const Duration(milliseconds: 40));
                await tester.pump(const Duration(milliseconds: 70));
                if (find.text('loading probe').evaluate().isEmpty) break;
              }
              expect(find.text('loading probe'), findsNothing);
              expect(find.textContaining('error:'), findsNothing);
              final boundary =
                  key.currentContext!.findRenderObject()
                      as RenderRepaintBoundary;
              final frame = await boundary.toImage();
              final data = await frame.toByteData();
              final center =
                  ((frame.height ~/ 2) * frame.width + frame.width ~/ 2) * 4;
              expect(data!.buffer.asUint8List(center, 3), [230, 30, 35]);
              frame.dispose();
              await tester.pumpWidget(const SizedBox());
            }, _FixtureIO(path, image.path));
            if (comicCiDiagnostics && path == fixture) {
              expect(
                traces.where(
                  (trace) =>
                      trace !=
                      'VENERA_COMIC_DIAG page=1 phase=chunk-listener-end',
                ),
                [
                      'load-start',
                      'exists-start',
                      'read-start',
                      'read-done',
                      'buffer-start',
                      'codec-start',
                      'codec-ready',
                      'frame-start',
                      'frame-done',
                    ]
                    .map((stage) => 'VENERA_COMIC_DIAG page=1 phase=$stage')
                    .toList(),
              );
            } else {
              expect(traces, isEmpty);
            }
          } finally {
            debugPrint = oldDebugPrint;
          }
        });
      },
    );
  }
}
