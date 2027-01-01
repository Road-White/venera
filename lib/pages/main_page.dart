import 'dart:io';

import 'package:flutter/material.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/pages/categories_page.dart';
import 'package:venera/pages/search_page.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

import '../components/components.dart';
import '../foundation/app.dart';
import 'explore_page.dart';
import 'favorites/favorites_page.dart';
import 'home_page.dart';
import 'novel/catalog_page.dart';
import 'novel/novel_page.dart';
import 'novel/novel_widgets.dart';

enum ReaderMode { comics, novels }

class MainPage extends StatefulWidget {
  const MainPage({super.key, this.comicPages, this.novelStore});

  // Optional isolated fixtures for navigation widget tests.
  @visibleForTesting
  final List<Widget>? comicPages;
  @visibleForTesting
  final NovelStore? novelStore;

  @override
  State<MainPage> createState() => _MainPageState();
}

class _MainPageState extends State<MainPage> {
  late final NaviObserver _observer;
  late final GlobalKey<NavigatorState> _navigatorKey;
  late final NovelStore _novelStore;
  ReaderMode _mode = ReaderMode.comics;
  late int _comicIndex;
  int _novelIndex = 0;
  NovelShelfView _shelfView = NovelShelfView.library;

  late final Future<bool> Function() _comicWorkspaceRequest;

  bool get _hasNestedRoute =>
      (_navigatorKey.currentState?.canPop() ?? false) ||
      (App.rootNavigatorKey.currentState?.canPop() ?? false);

  int get index => _mode == ReaderMode.comics ? _comicIndex : _novelIndex;

  void to(Widget Function() widget, {bool preventDuplicate = false}) {
    if (_mode == ReaderMode.novels && _hasNestedRoute) return;
    if (preventDuplicate && _observer.routes.isNotEmpty) {
      final page = widget();
      if ("/${page.runtimeType}" == _observer.routes.last.toString()) return;
    }
    _navigatorKey.currentContext!.to(widget);
  }

  @override
  void initState() {
    super.initState();
    _observer = NaviObserver();
    _navigatorKey = GlobalKey();
    App.mainNavigatorKey = _navigatorKey;
    _comicWorkspaceRequest = _requestComicWorkspace;
    App.requestComicWorkspace = _comicWorkspaceRequest;
    final initial =
        int.tryParse(appdata.settings['initialPage'].toString()) ?? 0;
    _comicIndex = initial.clamp(0, 3).toInt();
    _novelStore =
        widget.novelStore ?? NovelStore(Directory('${App.dataPath}/novels'));
  }

  @override
  void dispose() {
    if (App.mainNavigatorKey == _navigatorKey) App.mainNavigatorKey = null;
    if (App.requestComicWorkspace == _comicWorkspaceRequest) {
      App.requestComicWorkspace = null;
    }
    super.dispose();
  }

  final _comicPages = const [
    HomePage(),
    FavoritesPage(key: PageStorageKey('favorites')),
    ExplorePage(key: PageStorageKey('explore')),
    CategoriesPage(key: PageStorageKey('categories')),
  ];

  void _switchMode(ReaderMode mode) {
    if (mode == _mode) return;
    // The selector is displayed on the root pane only. Never pop an active
    // reader or an in-flight import dialog when changing workspace.
    if (_hasNestedRoute) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _mode = mode);
  }

  Future<bool> _requestComicWorkspace() async {
    if (!mounted) return false;
    if (_mode == ReaderMode.comics) return true;
    if (_hasNestedRoute) return false;
    _switchMode(ReaderMode.comics);
    // Let the old novel workspace unmount before opening a comic route.
    await WidgetsBinding.instance.endOfFrame;
    return mounted && _mode == ReaderMode.comics && !_hasNestedRoute;
  }

  @override
  Widget build(BuildContext context) {
    final novel = _mode == ReaderMode.novels;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    String label(String en, String cn) => zh ? cn : en;
    return NaviPane(
      initialPage: index,
      sectionKey: _mode,
      compactModeHeader: novel,
      protectNestedRoutes: novel,
      modeSelector: ReaderModeSelector(mode: _mode, onChanged: _switchMode),
      observer: _observer,
      navigatorKey: _navigatorKey,
      paneItems: [
        if (!novel) ...[
          PaneItemEntry(
            label: 'Home'.tl,
            icon: Icons.home_outlined,
            activeIcon: Icons.home,
          ),
          PaneItemEntry(
            label: 'Favorites'.tl,
            icon: Icons.local_activity_outlined,
            activeIcon: Icons.local_activity,
          ),
          PaneItemEntry(
            label: 'Explore'.tl,
            icon: Icons.explore_outlined,
            activeIcon: Icons.explore,
          ),
          PaneItemEntry(
            label: 'Categories'.tl,
            icon: Icons.category_outlined,
            activeIcon: Icons.category,
          ),
        ] else ...[
          PaneItemEntry(
            label: label('Home', '主页面'),
            icon: Icons.home_outlined,
            activeIcon: Icons.home,
          ),
          PaneItemEntry(
            label: label('Bookshelf', '书架'),
            icon: Icons.menu_book_outlined,
            activeIcon: Icons.menu_book,
          ),
          PaneItemEntry(
            label: label('Source management', '书源管理'),
            icon: Icons.list_alt_outlined,
            activeIcon: Icons.list_alt,
          ),
        ],
      ],
      onPageChanged: (i) {
        setState(() {
          if (novel) {
            _novelIndex = i;
          } else {
            _comicIndex = i;
          }
        });
      },
      paneActions: [
        if (!novel && index != 0)
          PaneActionEntry(
            icon: Icons.search,
            label: 'Search'.tl,
            onTap: () => to(() => const SearchPage(), preventDuplicate: true),
          ),
        PaneActionEntry(
          icon: Icons.settings,
          label: 'Settings'.tl,
          onTap: () => to(() => const SettingsPage(), preventDuplicate: true),
        ),
      ],
      pageBuilder: (index) {
        if (!novel) return (widget.comicPages ?? _comicPages)[index];
        if (index == 0) {
          return const _NovelHomeEntry();
        }
        if (index == 2) {
          return NovelCatalogPage(
            key: const ValueKey('novel-sources'),
            store: NovelCatalogStore(_novelStore.directory),
            bookStore: _novelStore,
          );
        }
        return StatefulBuilder(
          key: const ValueKey('novel-bookshelf'),
          builder: (context, setShelfState) => Column(
            children: [
            Material(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    for (final view in NovelShelfView.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(switch (view) {
                            NovelShelfView.library => label('All books', '全部'),
                            NovelShelfView.favorites => label('Favorites', '收藏'),
                            NovelShelfView.progress => label('Reading progress', '阅读进度'),
                          }),
                          selected: _shelfView == view,
                          onSelected: (selected) {
                            if (selected && view != _shelfView) {
                              FocusManager.instance.primaryFocus?.unfocus();
                              setShelfState(() => _shelfView = view);
                            }
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: NovelLibraryPage(
                key: ValueKey('novel-shelf-${_shelfView.name}'),
                store: _novelStore,
                view: _shelfView,
              ),
            ),
            ],
          ),
        );
      },
    );
  }
}

/// Lightweight entry until the integrated discovery surface is attached.
class _NovelHomeEntry extends StatelessWidget {
  const _NovelHomeEntry();

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return Scaffold(
      appBar: novelAppbar(context, Text(zh ? '小说主页' : 'Novel home')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          ListTile(
            leading: const Icon(Icons.menu_book_outlined),
            title: Text(zh ? '打开书架' : 'Open bookshelf'),
            onTap: () => NaviPane.of(context).updatePage(1),
          ),
          ListTile(
            leading: const Icon(Icons.list_alt),
            title: Text(zh ? '浏览在线书源' : 'Browse online sources'),
            onTap: () => NaviPane.of(context).updatePage(2),
          ),
        ],
      ),
    );
  }
}

/// Text remains visible on narrow phones; standard Material segmented control
/// provides selected semantics, keyboard focus and theme-aware contrast.
class ReaderModeSelector extends StatelessWidget {
  const ReaderModeSelector({
    super.key,
    required this.mode,
    required this.onChanged,
  });

  final ReaderMode mode;
  final ValueChanged<ReaderMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: SegmentedButton<ReaderMode>(
        showSelectedIcon: false,
        segments: [
          ButtonSegment(
            value: ReaderMode.comics,
            label: Text(zh ? '漫画' : 'Comics'),
          ),
          ButtonSegment(
            value: ReaderMode.novels,
            label: Text(zh ? '小说' : 'Novels'),
          ),
        ],
        selected: {mode},
        onSelectionChanged: (value) => onChanged(value.single),
      ),
    );
  }
}
