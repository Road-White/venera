import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
// The platform-interface fake guarantees we never read the real device path.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';

class _FixturePaths extends PathProviderPlatform {
  _FixturePaths(this.path);
  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late LocalFavoritesManager manager;
  late PathProviderPlatform previousPaths;
  late dynamic previousFollow;
  late dynamic previousMove;

  setUpAll(() async {
    temp = Directory.systemTemp.createTempSync('comic-favorite-mark-read-');
    App.dataPath = temp.path;
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FixturePaths(temp.path);
    previousFollow = appdata.settings['followUpdatesFolder'];
    previousMove = appdata.settings['moveFavoriteAfterRead'];
    appdata.settings['followUpdatesFolder'] = null;
    appdata.settings['moveFavoriteAfterRead'] = 'none';
    await appdata.init();
    manager = LocalFavoritesManager();
    final ready = Completer<void>();
    void listener() {
      if (!ready.isCompleted) ready.complete();
    }

    manager.addListener(listener);
    await manager.init();
    await ready.future.timeout(const Duration(seconds: 5));
    manager.removeListener(listener);
    manager.createFolder('Follow fixture');
    manager.prepareTableForFollowUpdates('Follow fixture');
    manager.createFolder('Other fixture');

    FavoriteItem item(ComicType type, String title) => FavoriteItem(
      id: 'same-id',
      name: title,
      coverPath: '',
      author: 'original fixture',
      type: type,
      tags: [],
      favoriteTime: DateTime.utc(2026),
    );
    expect(
      manager.addComic('Follow fixture', item(ComicType.local, 'A')),
      isTrue,
    );
    expect(
      manager.addComic('Follow fixture', item(const ComicType(101), 'B')),
      isTrue,
    );
    expect(
      manager.addComic('Other fixture', item(ComicType.local, 'A')),
      isTrue,
    );
  });

  setUp(() {
    appdata.settings['followUpdatesFolder'] = null;
    manager.updateUpdateTime(
      'Follow fixture',
      'same-id',
      ComicType.local,
      DateTime.now().microsecondsSinceEpoch.toString(),
    );
    manager.updateUpdateTime(
      'Follow fixture',
      'same-id',
      const ComicType(101),
      DateTime.now().microsecondsSinceEpoch.toString(),
    );
    expect(manager.countUpdates('Follow fixture'), 2);
  });

  tearDownAll(() {
    manager.close();
    PathProviderPlatform.instance = previousPaths;
    appdata.settings['followUpdatesFolder'] = previousFollow;
    appdata.settings['moveFavoriteAfterRead'] = previousMove;
    temp.deleteSync(recursive: true);
  });

  for (final value in <Object?>[null, 7, 'Missing fixture']) {
    test('mark read without a valid follow folder is safe: $value', () async {
      appdata.settings['followUpdatesFolder'] = value;
      expect(
        () => manager.markAsRead('same-id', ComicType.local),
        returnsNormally,
      );
      // The real public reader entry is async void. Let its microtasks run.
      manager.onRead('same-id', ComicType.local);
      await Future<void>.delayed(Duration.zero);
      expect(manager.countUpdates('Follow fixture'), 2);
      expect(manager.folderComics('Follow fixture'), 2);
      expect(manager.folderComics('Other fixture'), 1);
      expect(appdata.settings['followUpdatesFolder'], value);
    });
  }

  test('valid followed folder marks only the requested source and ID read', () {
    appdata.settings['followUpdatesFolder'] = 'Follow fixture';
    manager.markAsRead('same-id', ComicType.local);
    expect(manager.countUpdates('Follow fixture'), 1);
    final remaining = manager.getUpdates('Follow fixture');
    expect(remaining.single.type, const ComicType(101));
    expect(manager.folderComics('Follow fixture'), 2);
    expect(manager.folderComics('Other fixture'), 1);
    expect(appdata.settings['followUpdatesFolder'], 'Follow fixture');
  });
}
