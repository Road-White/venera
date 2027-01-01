import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/utils/cbz.dart';

// Six original 1x1 RGB PNGs, distinct pixel colors.
const fixturePng = [
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNg+M8AAAICAQB7CYF4AAAAAElFTkSuQmCC',
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYPgPAAEDAQAIicLsAAAAAElFTkSuQmCC',
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4/58BAAT/Af9dfQKHAAAAAElFTkSuQmCC',
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z/AfAAQAAf8iCjrwAAAAAElFTkSuQmCC',
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNg+P8fAAMBAf+2EqLVAAAAAElFTkSuQmCC',
];

void main() {
  for (final useFilePrefix in [true, false]) {
    test(
      'chaptered CBZ staging includes exact pages (prefix=$useFilePrefix)',
      () async {
        final root = Directory.systemTemp.createTempSync('comic-cbz-export-');
        try {
          final source = Directory('${root.path}/原创 漫画#%')..createSync();
          final cover = File('${source.path}/cover.png')
            ..writeAsBytesSync(base64Decode(fixturePng[0]));
          final pages = [
            for (var i = 1; i <= 5; i++)
              File('${source.path}/$i.png')
                ..writeAsBytesSync(base64Decode(fixturePng[i])),
          ];
          final cache = Directory('${root.path}/staging')..createSync();
          final comic = LocalComic(
            id: 'original-fixture',
            title: '原创漫画',
            subtitle: '测试作者',
            tags: const ['fixture'],
            directory: source.path,
            chapters: const ComicChapters({'a': '第一章', 'b': '第二章'}),
            cover: 'cover.png',
            comicType: ComicType.local,
            downloadedChapters: const ['a', 'b'],
            createdAt: DateTime.utc(2026),
          );
          final seen = <Object>[];
          await CBZ.prepareExport(comic, cache, (chapter) async {
            seen.add(chapter);
            final files = switch (chapter) {
              'a' => pages.sublist(0, 3),
              'b' => pages.sublist(3),
              _ => throw StateError('unexpected chapter $chapter'),
            };
            return [
              for (final file in files)
                useFilePrefix ? 'file://${file.path}' : file.path,
            ];
          });
          expect(seen, ['a', 'b']);
          final metadata = ComicMetaData.fromJson(
            jsonDecode(File('${cache.path}/metadata.json').readAsStringSync()),
          );
          expect(metadata.chapters!.map((c) => [c.title, c.start, c.end]), [
            ['第一章', 1, 3],
            ['第二章', 4, 5],
          ]);
          for (var i = 1; i <= 5; i++) {
            expect(
              File('${cache.path}/$i.png').readAsBytesSync(),
              base64Decode(fixturePng[i]),
            );
          }
          expect(
            File('${cache.path}/cover.png').readAsBytesSync(),
            cover.readAsBytesSync(),
          );
          expect(
            File('${cache.path}/ComicInfo.xml').readAsStringSync(),
            contains('第一章: 1-3; 第二章: 4-5'),
          );
        } finally {
          root.deleteSync(recursive: true);
        }
      },
    );
  }
  test(
    'chapterless CBZ preserves prefix path and no chapter metadata',
    () async {
      final root = Directory.systemTemp.createTempSync('comic-flat-export-');
      try {
        final source = Directory('${root.path}/原创 单本#%')..createSync();
        File(
          '${source.path}/cover.png',
        ).writeAsBytesSync(base64Decode(fixturePng[0]));
        final files = [
          for (var i = 1; i <= 2; i++)
            File('${source.path}/$i.png')
              ..writeAsBytesSync(base64Decode(fixturePng[i])),
        ];
        final cache = Directory('${root.path}/staging')..createSync();
        final comic = LocalComic(
          id: 'flat-fixture',
          title: '原创单本',
          subtitle: '测试作者',
          tags: const ['fixture'],
          directory: source.path,
          chapters: null,
          cover: 'cover.png',
          comicType: ComicType.local,
          downloadedChapters: const [],
          createdAt: DateTime.utc(2026),
        );
        var count = 0;
        await CBZ.prepareExport(comic, cache, (chapter) async {
          expect(chapter, 1);
          count++;
          return [for (final file in files) 'file://${file.path}'];
        });
        expect(count, 1);
        final metadata = ComicMetaData.fromJson(
          jsonDecode(File('${cache.path}/metadata.json').readAsStringSync()),
        );
        expect(metadata.chapters, isNull);
        for (var i = 1; i <= 2; i++) {
          expect(
            File('${cache.path}/$i.png').readAsBytesSync(),
            base64Decode(fixturePng[i]),
          );
        }
      } finally {
        root.deleteSync(recursive: true);
      }
    },
  );
  test(
    'empty downloaded chapter rejects export before staging metadata',
    () async {
      final root = Directory.systemTemp.createTempSync('comic-empty-export-');
      try {
        final source = Directory('${root.path}/fixture')..createSync();
        File(
          '${source.path}/cover.png',
        ).writeAsBytesSync(base64Decode(fixturePng[0]));
        final page = File('${source.path}/1.png')
          ..writeAsBytesSync(base64Decode(fixturePng[1]));
        final cache = Directory('${root.path}/staging')..createSync();
        final comic = LocalComic(
          id: 'empty-fixture',
          title: '原创空章',
          subtitle: '',
          tags: const [],
          directory: source.path,
          chapters: const ComicChapters({'a': '第一章', 'b': '缺失章'}),
          cover: 'cover.png',
          comicType: ComicType.local,
          downloadedChapters: const ['a', 'b'],
          createdAt: DateTime.utc(2026),
        );
        await expectLater(
          CBZ.prepareExport(comic, cache, (chapter) async {
            return chapter == 'a' ? ['file://${page.path}'] : [];
          }),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              contains('缺失章'),
            ),
          ),
        );
        expect(File('${cache.path}/metadata.json').existsSync(), isFalse);
        expect(File('${cache.path}/ComicInfo.xml').existsSync(), isFalse);
      } finally {
        root.deleteSync(recursive: true);
      }
    },
  );
  for (final hasChapterList in [false, true]) {
    test(
      'empty comic export fails before staging (chaptered=$hasChapterList)',
      () async {
        final root = Directory.systemTemp.createTempSync('comic-empty-book-');
        try {
          final source = Directory('${root.path}/fixture')..createSync();
          File(
            '${source.path}/cover.png',
          ).writeAsBytesSync(base64Decode(fixturePng[0]));
          final cache = Directory('${root.path}/staging')..createSync();
          final comic = LocalComic(
            id: 'empty-book-fixture',
            title: '空白漫画',
            subtitle: '',
            tags: const [],
            directory: source.path,
            chapters: hasChapterList ? const ComicChapters({'a': '第一章'}) : null,
            cover: 'cover.png',
            comicType: ComicType.local,
            downloadedChapters: const [],
            createdAt: DateTime.utc(2026),
          );
          await expectLater(
            CBZ.prepareExport(comic, cache, (_) async => []),
            throwsA(
              isA<FormatException>().having(
                (error) => error.message,
                'message',
                contains('空白漫画'),
              ),
            ),
          );
          expect(cache.listSync(), isEmpty);
        } finally {
          root.deleteSync(recursive: true);
        }
      },
    );
  }
}
