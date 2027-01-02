import 'package:venera/pages/novel/text_search_page.dart';
import 'package:flutter/material.dart';
import 'package:venera/pages/novel/novel_widgets.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/foundation/novel/metadata_scan.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/pages/novel/online_page.dart';
import 'package:venera/pages/novel/catalog_page.dart';
import 'package:venera/utils/io.dart';

String _label(BuildContext context, String en, String zh) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

enum NovelShelfView { library, favorites, progress }

enum _NovelImportIssue { picker, read, store, notListed }

class NovelLibraryPage extends StatefulWidget {
  const NovelLibraryPage({super.key, required this.store, this.view = NovelShelfView.library});
  final NovelStore store;
  final NovelShelfView view;

  @override
  State<NovelLibraryPage> createState() => _NovelLibraryPageState();
}

class _NovelLibraryPageState extends State<NovelLibraryPage> {
  List<NovelBook> _books = [];
  List<OnlineShelfEntry> _online = [];
  OnlineShelfStore get _shelf => OnlineShelfStore(widget.store.directory);
  String _query = '';
  bool _busy = true;
  bool _grid = false;
  bool _sortByTitle = false;
  List<NovelSourceDescriptor>? _sources;
  List<NovelScanIssue> _localIssues = [];
  List<NovelScanIssue> _onlineIssues = [];
  int _reloadGeneration = 0;
  _NovelImportIssue? _importIssue;
  String? _pendingListedId;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<NovelScanResult<T>> _scan<T>(
    Future<NovelScanResult<T>> Function() scan,
  ) async {
    try {
      return await scan();
    } catch (_) {
      // A failure outside the per-record scanner must never prevent the
      // other shelf from loading. Do not expose raw file paths or values.
      return NovelScanResult<T>([], const [
        NovelScanIssue(NovelScanIssueKind.directoryUnreadable),
      ]);
    }
  }

  Future<void> _reload() async {
    if (!mounted) return;
    final generation = ++_reloadGeneration;
    setState(() => _busy = true);
    final local = await _scan(widget.store.scanBooks);
    final online = await _scan(_shelf.scanEntries);
    List<NovelSourceDescriptor>? sources;
    try { sources = await NovelCatalogStore(widget.store.directory).load(); }
    catch (_) { /* Keep shelf records visible when source configuration fails. */ }
    if (!mounted || generation != _reloadGeneration) return;
    setState(() {
      _sources = sources;
      _books = local.records;
      _online = online.records;
      _localIssues = local.issues;
      _onlineIssues = online.issues;
      if (_pendingListedId != null && _books.any((book) => book.id == _pendingListedId)) {
        _pendingListedId = null;
        _importIssue = null;
      }
      _busy = false;
    });
  }

  Widget _scanWarning(BuildContext context, bool local, List<NovelScanIssue> issues) {
    final title = local
      ? _label(context, 'Local novel shelf: scan incomplete', '本地小说书架：扫描未完成')
      : _label(context, 'Online novel shelf: scan incomplete', '在线小说书架：扫描未完成');
    return Semantics(
      container: true,
      liveRegion: true,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(_label(context,
                '${issues.length} unreadable records or scan errors. Files were kept; readable books remain available.',
                '${issues.length} 条记录无法读取或扫描异常。文件已保留，可读书籍仍可使用。')),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _import() async {
    setState(() {
      _busy = true;
      _importIssue = null;
      _pendingListedId = null;
    });
    NovelBook? imported;
    var stage = _NovelImportIssue.picker;
    try {
      final selected = await selectFile(ext: ['txt', 'TXT']);
      if (selected == null) {
        return;
      }
      stage = _NovelImportIssue.read;
      if (await File(selected.path).length() > NovelStore.maxBytes) {
        throw const FormatException('TXT exceeds the 5 MiB import limit');
      }
      final title = selected.name.replaceFirst(RegExp(r'\.txt$', caseSensitive: false), '');
      final bytes = await selected.readAsBytes();
      stage = _NovelImportIssue.store;
      imported = await widget.store.importBook(title, bytes);
    } catch (_) {
      if (mounted) setState(() => _importIssue = stage);
    } finally {
      await _reload();
      if (imported != null && mounted) {
        final id = imported.id;
        if (!_books.any((book) => book.id == id)) {
          setState(() {
            _importIssue = _NovelImportIssue.notListed;
            _pendingListedId = id;
          });
        }
      }
    }
  }

  Widget _importWarning(BuildContext context, _NovelImportIssue issue) {
    final message = switch (issue) {
      _NovelImportIssue.picker => _label(context,
        'Could not open the TXT file picker. Try importing again.',
        '无法打开 TXT 文件选择器，请重新导入。'),
      _NovelImportIssue.read => _label(context,
        'Could not read the selected TXT or it exceeds 5 MiB. Check the file and try again.',
        '无法读取选中的 TXT，或文件超过 5 MiB。请检查文件后重试。'),
      _NovelImportIssue.store => _label(context,
        'Could not import the selected TXT. Check its UTF-8 format and storage, then try again.',
        '未能导入选中的 TXT。请检查 UTF-8 格式及存储后重试。'),
      _NovelImportIssue.notListed => _label(context,
        'TXT imported but not listed in the shelf. Refresh to check again.',
        'TXT 已导入但未显示在书架，请刷新后查看。'),
    };
    return Semantics(
      container: true,
      liveRegion: true,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(message),
              TextButton(
                onPressed: () => setState(() {
                  _importIssue = null;
                  _pendingListedId = null;
                }),
                child: Text(_label(context, 'Dismiss import message', '关闭导入提示')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _toggle(NovelBook book) async {
    setState(() => _busy = true);
    try {
      await widget.store.save(book.copyWith(favorite: !book.favorite));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      await _reload();
    }
  }

  Future<void> _open(NovelBook book) async {
    setState(() => _busy = true);
    try {
      final pages = await widget.store.readPages(book);
      if (!mounted) return;
      if (pages.isEmpty) throw const FormatException('Novel text is empty');
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => NovelReaderPage(
          title: book.title,
          pages: pages,
          initialPage: book.page,
          onProgress: (page) => widget.store.save(book.copyWith(page: page)),
        ),
      ));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      await _reload();
    }
  }

  Future<void> _openOnline(OnlineShelfEntry entry) async {
    setState(() => _busy = true);
    try {
      final sources = await NovelCatalogStore(widget.store.directory).load();
      if (mounted && ClassicsRecovery.canGuide(entry, sources)) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_label(context,
          'Old record kept. Open this book in Classics 1.1.0 to check for a progress copy before reading.',
          '旧记录已保留。请从公版经典 1.1.0 打开同一本书，在阅读前查看章节页是否可复制旧进度。'))));
        return;
      }
      final source = entry.resolveSource(sources);
      if (!mounted) return;
      final grant = await ReadingGrant.open(NovelCatalogStore(widget.store.directory), source);
      if (!mounted) return;
      await openOnlineBook(context, OnlineNovelClient(source), entry.book,
        shelf: _shelf, grant: grant, resume: true);
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    } finally { await _reload(); }
  }

  Future<void> _toggleOnline(OnlineShelfEntry entry) async {
    setState(() => _busy = true);
    try { await _shelf.save(entry.copyWith(favorite: !entry.favorite)); }
    catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
    } finally { await _reload(); }
  }

  String _sourceStatus(BuildContext context, OnlineShelfEntry entry) {
    final sources = _sources;
    if (sources == null) return _label(context, 'Source status unknown', '书源状态未知');
    try { return entry.resolveSource(sources).name; }
    catch (_) { return _label(context, 'Source unavailable; record kept', '书源不可用，记录已保留'); }
  }

  Widget _gridCard({
    required String title, required String subtitle, required bool online,
    required bool favorite, required VoidCallback onOpen,
    required VoidCallback onFavorite, required String favoriteLabel,
  }) => Card(
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: InkWell(
          onTap: _busy ? null : onOpen,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                NovelCover(online: online),
                const SizedBox(height: 8),
                Text(title, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                  textAlign: TextAlign.center),
                const SizedBox(height: 4),
                Flexible(child: Text(subtitle, maxLines: 3, overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall)),
              ],
            ),
          ),
        )),
        Align(alignment: AlignmentDirectional.centerEnd, child: IconButton(
          tooltip: favoriteLabel, onPressed: _busy ? null : onFavorite,
          icon: Icon(favorite ? Icons.star : Icons.star_border),
        )),
      ],
    ),
  );

  String _onlineSubtitle(BuildContext context, OnlineShelfEntry entry) {
    final progress = entry.chapterId == null ? '' :
      ' · ${_label(context, "Page", "页")} ${entry.page + 1}';
    return '${entry.book.author}$progress\n${_sourceStatus(context, entry)}';
  }

  @override
  Widget build(BuildContext context) {
    final online = _online.where((b) =>
      (switch (widget.view) {
        NovelShelfView.library => true,
        NovelShelfView.favorites => b.favorite,
        NovelShelfView.progress => b.chapterId != null,
      }) && '${b.book.title} ${b.book.author}'.toLowerCase().contains(_query.toLowerCase())).toList();
    final books = _books.where((b) =>
      (switch (widget.view) {
        NovelShelfView.library => true,
        NovelShelfView.favorites => b.favorite,
        NovelShelfView.progress => b.page > 0,
      }) && b.title.toLowerCase().contains(_query.toLowerCase())).toList();
    if (_sortByTitle) {
      online.sort((a, b) {
        final title = a.book.title.toLowerCase().compareTo(b.book.title.toLowerCase());
        return title != 0 ? title : a.id.compareTo(b.id);
      });
      books.sort((a, b) {
        final title = a.title.toLowerCase().compareTo(b.title.toLowerCase());
        return title != 0 ? title : a.id.compareTo(b.id);
      });
    }
    final title = switch (widget.view) {
      NovelShelfView.library => _label(context, 'Novel library', '小说书架'),
      NovelShelfView.favorites => _label(context, 'Novel favorites', '小说收藏'),
      NovelShelfView.progress => _label(context, 'Novel reading progress', '小说阅读进度'),
    };
    final empty = switch (widget.view) {
      NovelShelfView.library => _label(context, 'Import a local TXT or browse Novel sources to read online.', '导入本地 TXT 或打开小说来源在线阅读。'),
      NovelShelfView.favorites => _label(context, 'No matching favorite novels.', '没有匹配的收藏小说。'),
      NovelShelfView.progress => _label(context, 'No matching saved reading progress. Local page 1 has no distinguishable progress record.', '没有匹配的已保存进度。本地首页无法区分未阅读和已阅读。'),
    };
    return Scaffold(
      appBar: novelAppbar(context, Text(title),
        actions: [
          IconButton(
            tooltip: _label(context, 'Novel sources', '小说来源'),
            onPressed: _busy ? null : () async {
              await Navigator.of(context).push<void>(MaterialPageRoute(
                builder: (_) => NovelCatalogPage(
                  store: NovelCatalogStore(widget.store.directory),
                  bookStore: widget.store,
                ),
              ));
              if (mounted) await _reload();
            },
            icon: const Icon(Icons.list_alt),
          ),
          if (widget.view == NovelShelfView.library) IconButton(
            tooltip: _label(context, 'Import TXT', '导入 TXT'),
            onPressed: _busy ? null : _import,
            icon: const Icon(Icons.file_open),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: novelSearchDecoration(context, _label(context, 'Search titles', '搜索书名')),
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              Expanded(child: Text(_label(context, '${online.length + books.length} books',
                '${online.length + books.length} 本书'))),
              IconButton(
                tooltip: _sortByTitle ? _label(context, 'Sort favorites first', '收藏优先') :
                  _label(context, 'Sort by title', '按书名排序'),
                onPressed: () => setState(() => _sortByTitle = !_sortByTitle),
                icon: Icon(_sortByTitle ? Icons.sort_by_alpha : Icons.sort),
              ),
              IconButton(
                tooltip: _grid ? _label(context, 'List view', '列表显示') :
                  _label(context, 'Grid view', '网格显示'),
                onPressed: () => setState(() => _grid = !_grid),
                icon: Icon(_grid ? Icons.view_list : Icons.grid_view),
              ),
            ]),
          ),
          if (_busy) const LinearProgressIndicator(),
           Expanded(
            child: ListView(
              children: [
                if (_importIssue != null)
                  _importWarning(context, _importIssue!),
                if (_localIssues.isNotEmpty)
                  _scanWarning(context, true, _localIssues),
                if (_onlineIssues.isNotEmpty)
                  _scanWarning(context, false, _onlineIssues),
                if (_localIssues.isNotEmpty || _onlineIssues.isNotEmpty ||
                    _importIssue == _NovelImportIssue.notListed)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _busy ? null : _reload,
                      icon: const Icon(Icons.refresh),
                      label: Text(_label(context, 'Refresh shelf', '刷新书架')),
                    ),
                  ),
                if (!_busy && _localIssues.isEmpty && _onlineIssues.isEmpty &&
                    _importIssue == null && books.isEmpty && online.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(empty),
                  ),
                if (online.isNotEmpty) ListTile(title: Text(_label(context, 'Online novels', '在线小说'))),
                if (_grid && online.isNotEmpty)
                  GridView(gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 200,
                      mainAxisExtent: 240 + (MediaQuery.textScalerOf(context).scale(16) - 16).clamp(0, 80).toDouble() * 8,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
                    children: [
                      for (final entry in online) _gridCard(title: entry.book.title,
                        subtitle: _onlineSubtitle(context, entry), online: true,
                        favorite: entry.favorite, onOpen: () => _openOnline(entry),
                        onFavorite: () => _toggleOnline(entry),
                        favoriteLabel: _label(context, 'Toggle online favorite', '切换在线收藏')),
                    ]),
                if (!_grid) for (final entry in online)
                  ListTile(leading: const NovelCover(online: true),
                    title: Text(entry.book.title),
                    subtitle: Text(_onlineSubtitle(context, entry)),
                    onTap: _busy ? null : () => _openOnline(entry),
                    trailing: IconButton(tooltip: _label(context, 'Toggle online favorite', '切换在线收藏'),
                      onPressed: _busy ? null : () => _toggleOnline(entry),
                      icon: Icon(entry.favorite ? Icons.star : Icons.star_border))),
                if (online.isNotEmpty && books.isNotEmpty)
                  ListTile(title: Text(_label(context, 'Local novels', '本地小说'))),
                if (_grid && books.isNotEmpty)
                  GridView(gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 200,
                      mainAxisExtent: 240 + (MediaQuery.textScalerOf(context).scale(16) - 16).clamp(0, 80).toDouble() * 8,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
                    children: [
                      for (final book in books) _gridCard(title: book.title, online: false,
                        subtitle: '${_label(context, "Page", "页")} ${book.page + 1}',
                        favorite: book.favorite, onOpen: () => _open(book),
                        onFavorite: () => _toggle(book),
                        favoriteLabel: _label(context, 'Toggle favorite', '切换收藏')),
                    ]),
                if (!_grid) for (final book in books)
                  ListTile(
                    leading: const NovelCover(),
                    title: Text(book.title),
                    subtitle: Text('${_label(context, "Page", "页")} ${book.page + 1}'),
                    onTap: _busy ? null : () => _open(book),
                    trailing: IconButton(
                      tooltip: _label(context, 'Toggle favorite', '切换收藏'),
                      onPressed: _busy ? null : () => _toggle(book),
                      icon: Icon(book.favorite ? Icons.star : Icons.star_border),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Text is selectable and respects text scaling; logical pages persist across
/// font-size changes. Page changes are awaited before navigating again.
class NovelReaderPage extends StatefulWidget {
  const NovelReaderPage({
    super.key,
    required this.title,
    required this.pages,
    required this.initialPage,
    required this.onProgress,
    this.previousChapter,
    this.nextChapter,
    this.currentSourceName,
    this.onChooseSource,
  });
  final String title;
  final List<String> pages;
  final int initialPage;
  final Future<void> Function(int) onProgress;
  final VoidCallback? previousChapter;
  final VoidCallback? nextChapter;
  final String? currentSourceName;
  final Future<void> Function()? onChooseSource;

  @override
  State<NovelReaderPage> createState() => _NovelReaderPageState();
}

class _NovelReaderPageState extends State<NovelReaderPage> {
  late int _page;
  double _fontSize = 20;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _page = widget.pages.isEmpty ? 0 : widget.initialPage.clamp(0, widget.pages.length - 1).toInt();
  }

  Future<void> _move(int page) async {
    if (_saving || page < 0 || page >= widget.pages.length || page == _page) return;
    setState(() => _saving = true);
    try {
      await widget.onProgress(page);
      if (mounted) setState(() => _page = page);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _chooseSource() async {
    if (_saving || widget.onChooseSource == null) return;
    setState(() => _saving = true);
    try {
      await widget.onChooseSource!();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_label(context, 'Could not switch source. Your current reading position was kept.',
          '未能换源，已保留当前阅读位置。')),
      ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _search() async {
    final page = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => NovelTextSearchPage(pages: widget.pages, current: _page),
      ),
    );
    if (mounted && page != null) await _move(page);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pages.isEmpty) {
      return Scaffold(appBar: novelAppbar(context, Text(widget.title)));
    }
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: novelAppbar(context, Text(widget.title),
          actions: [
            IconButton(
              tooltip: _label(context, 'Find text', '查找文字'),
              onPressed: _saving ? null : _search,
              icon: const Icon(Icons.search),
            ),
            IconButton(
              tooltip: _label(context, 'Smaller text', '缩小文字'),
              onPressed: _fontSize <= 14 ? null : () => setState(() => _fontSize -= 2),
              icon: const Icon(Icons.text_decrease),
            ),
            IconButton(
              tooltip: _label(context, 'Larger text', '放大文字'),
              onPressed: _fontSize >= 32 ? null : () => setState(() => _fontSize += 2),
              icon: const Icon(Icons.text_increase),
            ),
          ],
        ),
        body: Column(
          children: [
            if (widget.onChooseSource != null)
              Padding(padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(children: [
                  Expanded(child: Text(widget.currentSourceName ?? '',
                    maxLines: 2, overflow: TextOverflow.ellipsis)),
                  TextButton.icon(
                    onPressed: _saving ? null : _chooseSource,
                    icon: const Icon(Icons.swap_horiz),
                    label: Text(_label(context, 'Choose source', '选择书源')),
                  ),
                ]),
              ),
            Expanded(
              child: SingleChildScrollView(
                key: ValueKey(_page),
                padding: const EdgeInsets.all(24),
                child: SelectableText(widget.pages[_page],
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontSize: _fontSize, height: 1.65)),
              ),
            ),
            SafeArea(
              top: false,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  if (widget.previousChapter != null)
                    IconButton(tooltip: _label(context, 'Previous chapter', '上一章'),
                      onPressed: _saving ? null : widget.previousChapter,
                      icon: const Icon(Icons.skip_previous)),
                  IconButton(
                    tooltip: _label(context, 'Previous page', '上一页'),
                    onPressed: _saving || _page == 0 ? null : () => _move(_page - 1),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Semantics(
                    liveRegion: true,
                    child: Text('${_page + 1} / ${widget.pages.length}'),
                  ),
                  IconButton(
                    tooltip: _label(context, 'Next page', '下一页'),
                    onPressed: _saving || _page == widget.pages.length - 1 ? null : () => _move(_page + 1),
                    icon: const Icon(Icons.chevron_right),
                  ),
                  if (widget.nextChapter != null)
                    IconButton(tooltip: _label(context, 'Next chapter', '下一章'),
                      onPressed: _saving ? null : widget.nextChapter,
                      icon: const Icon(Icons.skip_next)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
