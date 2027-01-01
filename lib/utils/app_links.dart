import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';

void handleLinks() {
  final appLinks = AppLinks();
  appLinks.uriLinkStream.listen((uri) {
    handleAppLink(uri);
  });
}

Future<bool> handleAppLink(
  Uri uri, {
  @visibleForTesting
  Widget Function(String id, String sourceKey)? comicPageBuilder,
}) async {
  for (var source in ComicSource.all()) {
    if (source.linkHandler != null) {
      if (source.linkHandler!.domains.contains(uri.host)) {
        var id = source.linkHandler!.linkToId(uri.toString());
        if (id != null) {
          if (App.mainNavigatorKey == null) {
            await Future.delayed(const Duration(milliseconds: 200));
          }
          final modeRequest = App.requestComicWorkspace;
          if (modeRequest != null && !await modeRequest()) {
            final context = App.rootNavigatorKey.currentContext;
            if (context != null && context.mounted) {
              context.showMessage(
                message: Localizations.localeOf(context).languageCode == 'zh'
                    ? '请先返回小说工作区，再重新打开漫画链接。'
                    : 'Return to the novel workspace, then open this comic link again.',
              );
            }
            return false;
          }
          final context = App.mainNavigatorKey?.currentContext;
          if (context == null || !context.mounted) return false;
          context.to(() {
            return comicPageBuilder?.call(id, source.key) ??
                ComicPage(id: id, sourceKey: source.key);
          });
          return true;
        }
        return false;
      }
    }
  }
  return false;
}
