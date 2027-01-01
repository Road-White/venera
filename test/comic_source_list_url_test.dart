import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_source/source_list_url.dart';

void main() {
  final newList =
      'https://raw.githubusercontent.com/Road-White/venera-comic-configs/main/index.json';
  final oldList = 'https://raw.githubusercontent.com/old/repo/main/index.json';

  test('entry follows refreshed list, not previous saved preference', () {
    const file = 'peppercarrot_official.js';
    final url = resolveComicSourceListEntryUrl(newList, fileName: file);
    expect(
      url,
      'https://raw.githubusercontent.com/Road-White/venera-comic-configs/main/peppercarrot_official.js',
    );
    expect(url, isNot(resolveComicSourceListEntryUrl(oldList, fileName: file)));
  });

  test('explicit URL wins, invalid explicit URL falls back to file', () {
    const explicit = 'https://example.org/source.js';
    expect(
      resolveComicSourceListEntryUrl(newList, explicitUrl: explicit),
      explicit,
    );
    expect(
      resolveComicSourceListEntryUrl(
        newList,
        explicitUrl: 'invalid',
        fileName: 'xkcd_official_personal.js',
      ),
      'https://raw.githubusercontent.com/Road-White/venera-comic-configs/main/xkcd_official_personal.js',
    );
  });

  test('relative path resolves without inheriting index query', () {
    expect(
      resolveComicSourceListEntryUrl(
        '$newList?version=2',
        fileName: 'plugins/fixture.js',
      ),
      'https://raw.githubusercontent.com/Road-White/venera-comic-configs/main/plugins/fixture.js',
    );
  });

  test('missing filename or invalid base fails instead of downloading', () {
    expect(
      () => resolveComicSourceListEntryUrl(newList),
      throwsFormatException,
    );
    expect(
      () => resolveComicSourceListEntryUrl('bad', fileName: 'test.js'),
      throwsFormatException,
    );
    expect(
      () => resolveComicSourceListEntryUrl(newList, fileName: 'file:///tmp/a'),
      throwsFormatException,
    );
  });
}
