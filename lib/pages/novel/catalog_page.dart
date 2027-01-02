import 'package:flutter/material.dart';
import 'package:venera/pages/novel/novel_widgets.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
import 'package:venera/foundation/novel/opds_shelf.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/pages/novel/online_page.dart';
import 'package:venera/utils/io.dart';

String _label(BuildContext context, String en, String zh) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

enum _CatalogAction { add, replace }

class NovelCatalogPage extends StatefulWidget {
  const NovelCatalogPage({super.key, required this.store, this.bookStore, this.previewLoader, this.urlLoader, this.onlineClient});
  final NovelCatalogStore store;
  final NovelStore? bookStore;
  final Future<List<int>> Function(Uri url)? urlLoader;
  final OnlineNovelClient Function(NovelSourceDescriptor source)? onlineClient;
  // Invoked only after the explicit confirmation dialog; injectable for tests.
  final Future<OpdsPreview> Function(NovelSourceDescriptor source)? previewLoader;

  @override
  State<NovelCatalogPage> createState() => _NovelCatalogPageState();
}

class _NovelCatalogPageState extends State<NovelCatalogPage> {
  NovelAccess _access = const NovelAccess([], {});
  var _sources = <NovelSourceDescriptor>[];
  bool _busy = true;
  bool _confirmingRemoval = false;
  bool _removalFailed = false;
  String? _error;
  String? _actionError;
  String _urlDraft = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final access = await widget.store.access();
      if (mounted) setState(() { _access = access; _sources = access.sources; _error = null; });
    } catch (error) {
      if (mounted) setState(() { _sources = []; _error = error.toString(); });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggle(NovelSourceDescriptor source, {bool upgrade = false}) async {
    final enable = upgrade || !_access.allows(source);
    if (enable) {
      final scope = _label(context,
        'Enable only if authorized. This device will remember your choice and automatically fetch metadata on discovery and submitted searches. Supported OPDS endpoints receive submitted search terms. Details load chapter lists automatically and covers on request. Opening or changing chapters fetches text. Reading or adding an OPDS book imports its open TXT locally. Revoke here at any time.',
        '请仅在有权访问时启用。本机将记住选择，进入发现或提交搜索时自动获取书目。支持搜索的 OPDS 接口将收到提交的关键词。详情自动获取目录，封面按需加载。打开书籍、续读或切章将加载正文。阅读或加入 OPDS 书籍会下载开放 TXT 到本地。可随时在此撤销授权。');
      final confirmed = await showDialog<bool>(context: context, builder: (ctx) =>
        AlertDialog(
          title: Text(_label(ctx, 'Enable discovery, search and reading?', '启用发现、搜索与阅读？')),
          content: SingleChildScrollView(child: Text(
            '${source.name} · ${source.catalogUrl.host}\n${source.catalogUrl}\n\n'
            '${_label(ctx, "Rights and terms", "授权及条款")}\n${source.rightsUrl}\n\n'
            '$scope')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: Text(_label(ctx, 'Cancel', '取消'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true),
              child: Text(_label(ctx, 'Enable', '确认启用'))),
          ],
        ));
      if (!mounted || confirmed != true) return;
    }
    setState(() => _busy = true);
    try {
      await widget.store.setEnabled(source, enable, reading: enable);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(_label(context, 'Could not update access. Please retry.', '授权更新失败，请重试。'))));
      }
    } finally {
      if (mounted) await _load();
    }
  }

  Future<void> _confirmImport(List<int> bytes) async {
    final sources = decodeNovelCatalog(bytes);
    if (!mounted) return;
    final conflict = novelCatalogConflict(_sources, sources);
    final keys = _sources.map((source) => source.key).toSet();
    final count = sources.where((source) => !keys.contains(source.key)).length;
    final action = await showDialog<_CatalogAction>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_label(context, 'Replace source catalog?', '替换小说来源目录？')),
        content: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_label(context,
              'Import replaces all existing sources with these ${sources.length}. No books or catalogs will be fetched.',
              '“导入”将用这 ${sources.length} 个来源替换整个目录。不会访问书目或下载书籍。')),
            if (_sources.isNotEmpty)
              Text(conflict == null
                  ? _label(context, 'Add new sources keeps existing entries and adds $count.',
                      '“添加新来源”保留原目录，新增 $count 个来源。')
                  : _label(context, 'Conflict: $conflict differs. Cannot add this batch.',
                      '来源 $conflict 的配置不同，无法追加这一批来源。')),
            for (final source in sources.take(10))
              Text('${source.name} · ${source.catalogUrl.host} · ${source.status}'),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext),
            child: Text(_label(context, 'Cancel', '取消'))),
          if (_sources.isNotEmpty)
            TextButton(
              onPressed: conflict == null && count > 0
                  ? () => Navigator.pop(dialogContext, _CatalogAction.add) : null,
              child: Text(_label(context, 'Add new sources', '添加新来源'))),
          TextButton(onPressed: () => Navigator.pop(dialogContext, _CatalogAction.replace),
            child: Text(_label(context, 'Import', '导入'))),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == _CatalogAction.add) {
      await widget.store.merge(bytes);
    } else {
      await widget.store.replace(bytes);
    }
  }

  Future<void> _import() async {
    setState(() { _busy = true; _actionError = null; _removalFailed = false; });
    try {
      final selected = await selectFile(ext: ['json', 'JSON']);
      if (selected == null) return;
      if (await File(selected.path).length() > maxNovelCatalogBytes) {
        throw const FormatException('Catalog exceeds 256 KiB');
      }
      await _confirmImport(await selected.readAsBytes());
    } catch (error) {
      if (mounted) setState(() => _actionError = '$error');
    } finally {
      await _load();
    }
  }

  Future<void> _importUrl() async {
    var address = _urlDraft;
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_label(context, 'Import source URL', '导入书源 URL')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_label(context,
            'Enter an authorized HTTPS source JSON address. Fetching retrieves only the configuration; the source catalog is not contacted.',
            '输入有权访问的 HTTPS 书源 JSON 地址。仅获取配置，不访问小说目录。')),
          TextFormField(initialValue: address, autofocus: true, keyboardType: TextInputType.url,
            decoration: const InputDecoration(hintText: 'https://'),
            onChanged: (s) => address = s),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext),
            child: Text(_label(context, 'Cancel', '取消'))),
          TextButton(onPressed: () => Navigator.pop(dialogContext, address.trim()),
            child: Text(_label(context, 'Fetch configuration', '获取配置'))),
        ],
      ),
    );
    if (!mounted || value == null || value.isEmpty) return;
    setState(() { _busy = true; _actionError = null; _removalFailed = false; _urlDraft = value; });
    try {
      final bytes = await fetchNovelCatalog(value, consent: true,
        fetch: widget.urlLoader);
      await _confirmImport(bytes);
    } catch (error) {
      if (mounted) setState(() => _actionError = '$error');
    } finally {
      await _load();
    }
  }

  Future<void> _remove(NovelSourceDescriptor source) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _confirmingRemoval = true;
      _actionError = null;
      _removalFailed = false;
    });
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(_label(context, 'Remove source?', '删除书源？')),
          content: SingleChildScrollView(child: Text(_label(context,
            'Remove only ${source.name} (${source.key})? Books, favorites, and reading progress are kept. Online reading from this source is unavailable until its matching configuration is imported again.',
            '仅删除 ${source.name}（${source.key}）？书架、收藏和阅读进度均保留。重新导入匹配书源前，无法在线阅读该来源。'))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(_label(context, 'Cancel', '取消'))),
            TextButton(onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(_label(context, 'Remove source', '删除书源'))),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      setState(() => _confirmingRemoval = false);
      final removed = await widget.store.remove(source);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(removed
          ? _label(context, 'Source removed. Saved books kept.', '书源已删除，已保存书籍保留。')
          : _label(context, 'Source was already removed.', '该书源已经删除。')),
      ));
    } catch (error) {
      if (mounted) setState(() {
        _removalFailed = true;
        _actionError = error.toString();
      });
    } finally {
      if (mounted) setState(() => _confirmingRemoval = false);
      await _load();
    }
  }

  Future<void> _browseOnline(NovelSourceDescriptor source) async {
    if (!source.canAccess()) {
      setState(() => _actionError = _label(context, 'Source review expired. Import an updated catalog.', '书源复核已过期，请导入新版书源。'));
      return;
    }
    ReadingGrant? grant;
    if (_access.canRead(source)) {
      try {
        grant = await ReadingGrant.open(widget.store, source);
      } catch (_) {
        if (mounted) await _load();
        return;
      }
    }
    final client = widget.onlineClient?.call(source) ?? OnlineNovelClient(source);
    if (!mounted) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => OnlineNovelPage(client: client, grant: grant,
        shelf: widget.bookStore == null ? null : OnlineShelfStore(widget.bookStore!.directory)),
    ));
  }

  Future<void> _preview(NovelSourceDescriptor source) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_label(context, 'Preview OPDS catalog?', '预览 OPDS 目录？')),
        content: Text(_label(context,
          'Only continue if you are allowed to access this catalog under its terms. One HTTPS request will retrieve titles and authors from:\n${source.catalogUrl}\nNo books, images, or other links will be downloaded.',
          '请仅在符合来源使用条款且获准访问时继续。将向以下地址发送一次 HTTPS 请求获取书名、作者：\n${source.catalogUrl}\n不会下载书籍、图片或其他链接。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_label(context, 'Cancel', '取消')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_label(context, 'Preview once', '仅预览一次')),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    if (!source.canAccess()) {
      setState(() => _actionError = _label(context, 'Source review expired. Import an updated catalog.', '书源复核已过期，请导入新版书源。'));
      return;
    }
    setState(() => _busy = true);
    try {
      final loader = widget.previewLoader;
      final preview = loader == null
          ? await previewOpds(source, consent: true)
          : await loader(source);
      if (!mounted) return;
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => OpdsPreviewPage(source: source, preview: preview,
          bookStore: widget.bookStore),
      ));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$error')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: novelAppbar(context, Text(_label(context, 'Novel sources', '小说来源')),
      actions: [
        IconButton(
          tooltip: _label(context, 'Import source JSON', '导入来源 JSON'),
          onPressed: _busy ? null : _import,
          icon: const Icon(Icons.file_open),
        ),
        IconButton(
          tooltip: _label(context, 'Import source URL', '导入书源 URL'),
          onPressed: _busy ? null : _importUrl,
          icon: const Icon(Icons.link),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text(_label(context,
          'Importing descriptors does not connect to any source. Enable reviewed sources individually for discovery, search and reading.',
          '导入配置不会连接任何来源。逐个启用已复核的书源后，可自动获取书目、搜索和阅读。')),
        if (_busy && !_confirmingRemoval) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        if (_actionError != null) Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Card(color: Theme.of(context).colorScheme.errorContainer,
            child: ListTile(
              leading: const Icon(Icons.error_outline),
              title: Text(_removalFailed
                ? _label(context, 'Source removal failed', '书源删除失败')
                : _label(context, 'Source import failed', '书源导入失败')),
              subtitle: Text(_actionError!),
              trailing: IconButton(tooltip: _label(context, 'Dismiss error', '关闭错误'),
                onPressed: () => setState(() => _actionError = null),
                icon: const Icon(Icons.close)),
            ),
          ),
        ),
        if (!_busy && _error == null && _sources.isEmpty)
          Text(_label(context, 'Import a version 1 catalog JSON to begin.', '导入 v1 目录 JSON 开始配置。')),
        for (final source in _sources)
          Card(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            margin: const EdgeInsets.symmetric(vertical: 8),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    const Icon(Icons.menu_book_outlined), const SizedBox(width: 8),
                    Expanded(child: Text(source.name, style: Theme.of(context).textTheme.titleMedium)),
                    IconButton(
                      tooltip: _label(context, 'Remove source: ${source.name}', '删除书源：${source.name}'),
                      onPressed: _busy || _error != null ? null : () => _remove(source),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ]),
                  if (source.canAccess() && ['chapter-json', 'opds2'].contains(source.format))
                    TextButton.icon(
                      onPressed: _busy ? null : () => _toggle(source),
                      icon: Icon(_access.allows(source) ? Icons.check_circle : Icons.public),
                      label: Text(_access.allows(source)
                        ? _label(context, 'Revoke access: ${source.name}', '撤销授权：${source.name}')
                        : _label(context, 'Enable source: ${source.name}', '启用书源：${source.name}')),
                    ),
                  if (_access.allows(source) && !_access.canRead(source))
                    TextButton(onPressed: _busy ? null : () => _toggle(source, upgrade: true),
                      child: Text(_label(context, 'Enable reading', '启用阅读'))),
                  Text('${source.key} · ${source.format} · v${source.version}'),
                  Text(source.status == 'disabled'
                    ? _label(context, 'Disabled', '已禁用')
                    : source.isReviewCurrent()
                      ? _label(context, 'Reviewed', '已复核')
                      : _label(context, 'Review expired. Import an updated catalog.', '复核已过期，请导入新版书源。')),
                  Text('${_label(context, "Review date", "复核日期")}: ${source.lastReviewed}'),
                  Text(_label(context, 'Catalog URL', '目录地址')),
                  SelectableText(source.catalogUrl.toString()),
                  Text(_label(context, 'Rights and terms', '授权及条款')),
                  SelectableText(source.rightsUrl.toString()),
                  if (source.canAccess() && source.format == 'chapter-json')
                    FilledButton.tonalIcon(
                      onPressed: _busy ? null : () => _browseOnline(source),
                      icon: const Icon(Icons.travel_explore),
                      label: Text(_label(context, 'Browse online novels', '浏览在线小说')),
                    ),
                  if (source.canAccess() && source.format == 'opds2')
                    TextButton(
                      onPressed: _busy ? null : () => _preview(source),
                      child: Text(_label(context, 'Preview metadata', '预览目录元数据')),
                    ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}

class OpdsPreviewPage extends StatefulWidget {
  const OpdsPreviewPage({super.key, required this.source, required this.preview,
    this.bookStore, this.importLoader, this.searchLoader});
  final NovelSourceDescriptor source;
  final OpdsPreview preview;
  final NovelStore? bookStore;
  final Future<NovelBook> Function(OpdsPublication publication)? importLoader;
  final Future<OpdsPreview> Function(String terms)? searchLoader;

  @override
  State<OpdsPreviewPage> createState() => _OpdsPreviewPageState();
}

class _OpdsPreviewPageState extends State<OpdsPreviewPage> {
  bool _busy = false;
  late OpdsPreview _preview;
  final _query = TextEditingController();
  String? _searchError;

  @override
  void initState() {
    super.initState();
    _preview = widget.preview;
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_busy || widget.preview.searchEndpoint == null) return;
    final terms = _query.text.trim();
    if (terms.isEmpty || terms.length > 128 ||
        terms.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      setState(() => _searchError = _label(context,
        'Enter 1–128 search characters.', '请输入 1–128 个搜索字符。'));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_label(context, 'Search online catalog?', '搜索在线目录？')),
        content: Text(_label(context,
          'Send the search “$terms” to ${widget.source.catalogUrl.host} if you are authorized to use this source. Only matching metadata will be requested.',
          '如果你有权使用此来源，将搜索词“$terms”发送到 ${widget.source.catalogUrl.host}。仅请求匹配的目录元数据。')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_label(context, 'Cancel', '取消'))),
          TextButton(onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_label(context, 'Search once', '仅搜索一次'))),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    if (!widget.source.canAccess()) {
      setState(() => _searchError = _label(context,
        'Source review expired. Import an updated catalog.', '书源复核已过期，请导入新版书源。'));
      return;
    }
    setState(() { _busy = true; _searchError = null; });
    try {
      final loader = widget.searchLoader;
      final result = loader == null
          ? await searchOpds(widget.source, widget.preview, terms, consent: true)
          : await loader(terms);
      if (mounted) setState(() => _preview = result);
    } catch (error) {
      if (mounted) setState(() => _searchError = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }


  Future<void> _import(OpdsPublication book) async {
    final store = widget.bookStore;
    if (store == null || book.openTextUrl == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_label(context, 'Import open-access TXT?', '导入开放授权 TXT？')),
        content: SingleChildScrollView(child: Text(_label(context,
          'Confirm that you are authorized to download "${book.title}" from the following URL under this source’s terms. Only this UTF-8 TXT (up to 5 MiB) will be imported into your local library.\n${book.openTextUrl}',
          '请确认你有权按照来源条款从以下地址下载《${book.title}》。仅将这份 UTF-8 TXT（最多 5 MiB）导入本地书架。\n${book.openTextUrl}'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_label(context, 'Cancel', '取消'))),
          TextButton(onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_label(context, 'Import once', '仅导入一次'))),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final loader = widget.importLoader;
      final result = loader == null
          ? await OpdsShelf(store).obtain(widget.source, book,
              () => importOpdsText(widget.source, book, store, consent: true))
          : (book: await loader(book), linked: true);
      final imported = result.book;
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(result.linked
          ? _label(context, 'Imported ${imported.title}', '已导入《${imported.title}》')
          : _label(context, 'Imported. Open from Bookshelf. Link not saved.', '已导入，关联保存失败，请从书架打开。')),
      ));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$error')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: novelAppbar(context, Text(widget.source.name)),
      body: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(_label(context,
              'Metadata preview only. An eligible open-access TXT may be imported with separate confirmation; no automatic downloads.',
              '仅预览目录元数据。符合条件的开放授权 TXT 可单独确认后导入；不会自动下载。')),
          ),
          if (widget.preview.searchEndpoint != null && widget.source.canAccess())
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                TextField(
                  controller: _query,
                  enabled: !_busy,
                  maxLength: 128,
                  textInputAction: TextInputAction.search,
                  decoration: novelSearchDecoration(context,
                    _label(context, 'Title or author', '书名或作者')),
                  onSubmitted: (_) => _search(),
                ),
                Wrap(spacing: 8, children: [
                  FilledButton.tonalIcon(
                    onPressed: _busy ? null : _search,
                    icon: const Icon(Icons.search),
                    label: Text(_label(context, 'Search catalog', '搜索目录')),
                  ),
                  if (!identical(_preview, widget.preview))
                    TextButton(onPressed: _busy ? null : () => setState(() {
                      _preview = widget.preview; _searchError = null;
                      _query.clear();
                    }), child: Text(_label(context, 'Back to catalog', '返回目录'))),
                ]),
              ]),
            ),
          if (_searchError != null)
            Padding(padding: const EdgeInsets.all(12),
              child: Text(_searchError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error))),
          if (_busy) const LinearProgressIndicator(),
          if (_preview.truncated)
            Text(_label(context, 'Results limited to the first 200 publications.', '最多显示前 200 项。')),
          if (_preview.publications.isEmpty)
            Text(_label(context, 'No publications in this feed page.', '此目录页无书籍条目。')),
          for (final book in _preview.publications)
            ListTile(title: Text(book.title),
              subtitle: book.authors.isEmpty ? null : Text(book.authors.join(', ')),
              trailing: widget.bookStore == null || book.openTextUrl == null ? null : IconButton(
                tooltip: _label(context, 'Import open-access TXT', '导入开放授权 TXT'),
                onPressed: _busy ? null : () => _import(book),
                icon: const Icon(Icons.download),
              )),
        ],
      ),
    ),
  );
}
