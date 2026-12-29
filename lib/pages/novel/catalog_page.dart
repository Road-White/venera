import 'package:flutter/material.dart';
import 'package:venera/pages/novel/novel_widgets.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/pages/novel/online_page.dart';
import 'package:venera/utils/io.dart';

String _label(BuildContext context, String en, String zh) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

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
  var _sources = <NovelSourceDescriptor>[];
  bool _busy = true;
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
      final sources = await widget.store.load();
      if (mounted) setState(() { _sources = sources; _error = null; });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmReplace(List<int> bytes) async {
    final sources = decodeNovelCatalog(bytes);
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_label(context, 'Replace source catalog?', '替换小说来源目录？')),
        content: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_label(context,
              'Import ${sources.length} source descriptors. This replaces the previous catalog but will not connect to any source or download books.',
              '导入 ${sources.length} 个来源配置。将替换原目录，不会连接来源或下载书籍。')),
            for (final source in sources.take(10))
              Text('${source.name} · ${source.catalogUrl.host} · ${source.status}'),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_label(context, 'Cancel', '取消'))),
          TextButton(onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_label(context, 'Import', '导入'))),
        ],
      ),
    );
    if (confirmed == true && mounted) await widget.store.replace(bytes);
  }

  Future<void> _import() async {
    setState(() { _busy = true; _actionError = null; });
    try {
      final selected = await selectFile(ext: ['json', 'JSON']);
      if (selected == null) return;
      if (await File(selected.path).length() > maxNovelCatalogBytes) {
        throw const FormatException('Catalog exceeds 256 KiB');
      }
      await _confirmReplace(await selected.readAsBytes());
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
    setState(() { _busy = true; _actionError = null; _urlDraft = value; });
    try {
      final bytes = await fetchNovelCatalog(value, consent: true,
        fetch: widget.urlLoader);
      await _confirmReplace(bytes);
    } catch (error) {
      if (mounted) setState(() => _actionError = '$error');
    } finally {
      await _load();
    }
  }

  Future<void> _browseOnline(NovelSourceDescriptor source) async {
    if (!source.canAccess()) {
      setState(() => _actionError = _label(context, 'Source review expired. Import an updated catalog.', '书源复核已过期，请导入新版书源。'));
      return;
    }
    final client = widget.onlineClient?.call(source) ?? OnlineNovelClient(source);
    if (!mounted) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => OnlineNovelPage(client: client,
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
          'Importing descriptors does not connect to any source. Reviewed sources can be browsed online after confirmation.',
          '导入配置不会连接任何来源。已复核的来源可以在确认后在线浏览。')),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        if (_actionError != null) Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Card(color: Theme.of(context).colorScheme.errorContainer,
            child: ListTile(
              leading: const Icon(Icons.error_outline),
              title: Text(_label(context, 'Source import failed', '书源导入失败')),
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
                  ]),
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
    this.bookStore, this.importLoader});
  final NovelSourceDescriptor source;
  final OpdsPreview preview;
  final NovelStore? bookStore;
  final Future<NovelBook> Function(OpdsPublication publication)? importLoader;

  @override
  State<OpdsPreviewPage> createState() => _OpdsPreviewPageState();
}

class _OpdsPreviewPageState extends State<OpdsPreviewPage> {
  bool _busy = false;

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
      final imported = loader == null
          ? await importOpdsText(widget.source, book, store, consent: true)
          : await loader(book);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_label(context, 'Imported ${imported.title}', '已导入《${imported.title}》')),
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
          if (_busy) const LinearProgressIndicator(),
          if (widget.preview.truncated)
            Text(_label(context, 'Results limited to the first 200 publications.', '最多显示前 200 项。')),
          if (widget.preview.publications.isEmpty)
            Text(_label(context, 'No publications in this feed page.', '此目录页无书籍条目。')),
          for (final book in widget.preview.publications)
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
