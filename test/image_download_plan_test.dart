import 'package:flutter_test/flutter_test.dart';
import 'package:venera/network/image_download_plan.dart';

void main() {
  test('failure on later chapter cannot publish a partial plan; retry fetches all', () async {
    final expected = requestedImageChapters(['one', 'two', 'three'], null);
    Map<String, List<String>>? published;
    final fetched = <String>[];
    await expectLater(collectImagePlan(expected: expected, running: () => true,
        fetch: (id, _, _) async {
          fetched.add(id);
          if (id == 'two') throw StateError('source error');
          return ['https://example.org/$id.png'];
        }).then((plan) => published = plan), throwsStateError);
    expect(fetched, ['one', 'two']);
    expect(published, isNull);
    expect(isCompleteImagePlan({'one': ['p1']}, expected), isFalse);
    fetched.clear();
    published = await collectImagePlan(expected: expected, running: () => true,
      fetch: (id, _, _) async { fetched.add(id); return ['https://example.org/$id.png']; });
    expect(fetched, expected);
    expect(isCompleteImagePlan(published, expected), isTrue);
    expect(validImageCursor(published!, 3, 0, 3), isTrue);
  });

  test('empty image lists and invalid selections never complete', () async {
    expect(() => requestedImageChapters(['one'], ['missing']), throwsFormatException);
    expect(() => requestedImageChapters(['one'], []), throwsFormatException);
    expect(requestedImageChapters(null, null), ['']);
    expect(requestedImageChapters(['one','two'], ['two']), ['two']);
    expect(isCompleteImagePlan({'one': []}, ['one']), isFalse);
    await expectLater(collectImagePlan(expected: ['one'], running: () => true,
      fetch: (_, _, _) async => []), throwsFormatException);
    expect(() => checkedImageList(['  ']), throwsFormatException);
  });

  test('pause while metadata is fetched never publishes map', () async {
    var running = true;
    final fetched = <String>[];
    await expectLater(collectImagePlan(expected: ['one', 'two'], running: () => running,
      fetch: (id, _, _) async {
        fetched.add(id);
        running = false;
        return ['p1'];
      }), throwsA(isA<DownloadPlanInterrupted>()));
    expect(fetched, ['one']);
  });

  test('restore order/cursors must match full plan rather than imply completion', () {
    final plan = {'one': ['a', 'b'], 'two': ['c']};
    expect(isCompleteImagePlan(plan, ['two','one']), isFalse);
    expect(validImageCursor(plan, 0, 0, 0), isTrue);
    expect(validImageCursor(plan, 0, 2, 2), isTrue);
    expect(validImageCursor(plan, 1, 0, 2), isTrue);
    expect(validImageCursor(plan, 2, 0, 3), isTrue);
    expect(validImageCursor(plan, 2, 0, 1), isFalse);
    expect(validImageCursor(plan, 2, 1, 3), isFalse);
    expect(validImageCursor(plan, -1, 0, 0), isFalse);
  });
}
