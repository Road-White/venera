import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/discovery.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
import 'package:venera/foundation/novel/opds_shelf.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/pages/novel/novel_page.dart' show NovelReaderPage;
import 'package:venera/pages/novel/novel_widgets.dart';
import 'package:venera/pages/novel/online_page.dart';

String _l(BuildContext c, String en, String zh) =>
    Localizations.localeOf(c).languageCode == 'zh' ? zh : en;

String _status(BuildContext c, NovelSearchResult result) => switch (result.status) {
  'ongoing' => _l(c, 'Ongoing', '连载中'),
  'completed' => _l(c, 'Completed', '已完结'),
  _ => _l(c, 'Unknown status', '状态未知'),
};

class NovelResultCard extends StatelessWidget {
  const NovelResultCard({super.key, required this.result, this.onTap, this.cover});
  final NovelSearchResult result;
  final VoidCallback? onTap;
  final Uint8List? cover;

  @override
  Widget build(BuildContext context) => Card(
    child: InkWell(
      onTap: onTap,
      child: Padding(padding: const EdgeInsets.all(12), child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          cover == null ? const NovelCover(online: true) : Image.memory(cover!,
            width: 40, height: 52, fit: BoxFit.cover, cacheWidth: 80,
            errorBuilder: (_, __, ___) => const NovelCover(online: true)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(result.title, style: Theme.of(context).textTheme.titleMedium,
              maxLines: 2, overflow: TextOverflow.ellipsis),
            Text(result.authors.isEmpty ? _l(context,'Unknown author','作者未知') :
              result.authors.join(', '), maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(result.description ?? _l(context, 'No description provided', '书源未提供简介'),
              maxLines: 2, overflow: TextOverflow.ellipsis),
            Text(result.tags.isEmpty ? _l(context, 'No tags provided', '书源未提供标签') :
              result.tags.join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(result.latestChapter ?? _l(context, 'Latest chapter not provided', '书源未提供最新章节'),
              maxLines: 1, overflow: TextOverflow.ellipsis),
            Text('${_status(context, result)} · ${result.source.name}',
              maxLines: 1, overflow: TextOverflow.ellipsis),
          ])),
        ],
      )),
    ),
  );
}

Future<void> openNovelDetail(BuildContext context, NovelSearchResult result,
    {required NovelStore store, OnlineNovelClient? client, NovelCatalogStore? catalog}) {
  final duration = MediaQuery.disableAnimationsOf(context)
      ? Duration.zero : const Duration(milliseconds: 300);
  return Navigator.of(context).push<void>(PageRouteBuilder<void>(
    transitionDuration: duration,
    reverseTransitionDuration: duration,
    pageBuilder: (_, _, _) => NovelDetailPage(
      result: result, store: store, client: client, catalog: catalog),
    transitionsBuilder: (_, animation, _, child) => SlideTransition(
      position: Tween(begin: const Offset(0, 1), end: Offset.zero)
          .chain(CurveTween(curve: Curves.easeOutCubic)).animate(animation),
      child: child,
    ),
  ));
}

class NovelDetailPage extends StatefulWidget {
  const NovelDetailPage({super.key, required this.result, required this.store, this.client, this.catalog, this.opdsFetch});
  final OpdsFetch? opdsFetch;
  final NovelCatalogStore? catalog;
  final NovelSearchResult result;
  final NovelStore store;
  final OnlineNovelClient? client;

  @override
  State<NovelDetailPage> createState() => _NovelDetailPageState();
}

class _NovelDetailPageState extends State<NovelDetailPage> {
  NovelSearchResult get result => widget.result;
  OnlineShelfStore get shelf => OnlineShelfStore(widget.store.directory);
  OnlineNovelClient get client => widget.client ?? OnlineNovelClient(result.source);
  List<OnlineChapter>? chapters;
  bool busy = false;
  String? error;
  Uint8List? cover;

  bool? _added;
  bool _lookupFailed = false;
  bool _interrupted = false;
  bool _unlinked = false;
  int _check = 0;

  Future<void> _refreshShelf() async {
    final check = ++_check;
    try {
      final added = result.book != null
          ? await shelf.lookupExact(result.source, result.book!) != null
          : await OpdsShelf(widget.store).lookup(result.source, result.publication!) != null;
      if (mounted && check == _check) {
        setState(() { _added = added; _lookupFailed = _interrupted = false; });
      }
    } catch (error) {
      if (mounted && check == _check) {
        setState(() {
          _lookupFailed = true;
          _interrupted = error is InterruptedOpdsImport;
        });
      }
    }
  }

  ReadingGrant? _session;
  Future<ReadingGrant> grant() async {
    final session = _session ??= await ReadingGrant.open(
      widget.catalog ?? NovelCatalogStore(widget.store.directory), result.source);
    await session.check(result.source);
    return session;
  }

  @override
  void initState() {
    super.initState();
    _refreshShelf();
    if (result.book != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) run(() async { await loadChapters(); });
      });
    }
  }

  Future<void> run(Future<void> Function() action, {bool adding = false}) async {
    if (busy) return;
    setState(() { busy = true; error = null; });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(() {
          if (e is ReadingAccessRequired) {
            chapters = null;
            _session = null;
          }
          error = e is ReadingAccessRequired
              ? _l(context, 'Enable reading in Source management.', '请在书源管理中启用阅读。')
              : adding ? _l(context, 'Could not add to bookshelf. Please retry.', '加入书架失败，请重试。')
              : _l(context, 'Could not open this book. Please retry.', '无法打开书籍，请重试。');
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool>? _tocRequest;
  Future<bool> loadChapters() =>
      _tocRequest ??= _fetchChapters().whenComplete(() => _tocRequest = null);

  Future<bool> _fetchChapters() async {
    final session = await grant();
    if (chapters != null) return true;
    final loaded = await session.request(client.source, () => mounted,
      () => client.chapters(result.book!, consent: true));
    if (!mounted) return false;
    setState(() => chapters = loaded);
    return true;
  }

  Future<void> loadCover() async {
    final uri = result.coverUrl;
    if (uri == null || !result.source.canAccess()) return;
    if (sameOriginTextUrl(result.source.catalogUrl, uri.toString()) != uri) {
      throw const FormatException('Invalid cover address');
    }
    final mime = uri.path.toLowerCase().endsWith('.png') ? 'image/png' :
      RegExp(r'\.jpe?g$').hasMatch(uri.path.toLowerCase()) ? 'image/jpeg' : null;
    if (mime == null) throw const FormatException('Only PNG and JPEG covers are supported');
    final session = await grant();
    final bytes = await session.request(result.source, () => mounted,
      () => fetchNovelResource(uri, mime, 1024 * 1024));
    if (mounted) setState(() => cover = Uint8List.fromList(bytes));
  }

  Future<void> _retryInterrupted() async {
    await grant();
    if (!mounted) return;
    final confirmed = await showDialog<bool>(context: context, builder: (ctx) =>
      AlertDialog(
        title: Text(_l(ctx, 'Retry interrupted import?', '重试未完成的导入？')),
        content: SingleChildScrollView(child: Text(
          '${result.title} · ${result.source.name}\n${result.publication!.openTextUrl}\n\n'
          '${_l(ctx, "Check Bookshelf first. Retry only if the book is unavailable. This may download the TXT again. Saved progress is kept.", "请先检查书架。仅在书架中找不到可用书籍时重试，可能重新下载正文，已有进度会保留。")}')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false),
            child: Text(_l(ctx, 'Cancel', '取消'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true),
            child: Text(_l(ctx, 'Retry once', '重试一次'))),
        ],
      ));
    if (mounted && confirmed == true) {
      try {
        await _import(retryInterrupted: true);
      } catch (_) {
        if (mounted) await _refreshShelf();
        rethrow;
      }
    }
  }

  Future<NovelBook> _import({bool retryInterrupted = false}) async {
    final session = await grant();
    final saved = await OpdsShelf(widget.store).obtain(result.source, result.publication!,
      () => importOpdsText(result.source, result.publication!, widget.store, consent: true,
        fetch: (url) => session.request(result.source, () => mounted,
          () => widget.opdsFetch?.call(url) ??
            fetchNovelResource(url, 'text/plain', NovelStore.maxBytes))),
      retryInterrupted: retryInterrupted);
    if (mounted) {
      _check++;
      setState(() { _added = true; _unlinked = !saved.linked; _lookupFailed = _interrupted = false; });
    }
    return saved.book;
  }

  Future<void> add() async {
    if (_added != false) return;
    if (result.book != null) {
      await grant();
      if (!mounted) return;
      await shelf.ensureAdded(result.source, result.book!);
      if (mounted) setState(() => _added = true);
    } else {
      await _import();
    }
  }

  Future<void> read([OnlineChapter? selected]) async {
    if (result.book != null) {
      if (!await loadChapters() || !mounted) return;
      final loaded = chapters!;
      if (loaded.isEmpty) throw const FormatException('No chapters available');
      final entry = await shelf.loadExact(result.source, result.book!);
      if (!mounted) return;
      final initial = selected ?? resumeChapter(entry, loaded);
      if (initial == null) {
        setState(() => error = _l(context,
          'Saved chapter missing. Select a chapter to continue.',
          '上次章节已不存在，请从目录选择章节。'));
        return;
      }
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => OnlineChaptersPage(client: client, book: result.book!,
          chapters: loaded, entry: entry, shelf: shelf, grant: _session!, initialChapter: initial)));
    } else {
      final book = await _import();
      final pages = await widget.store.readPages(book);
      if (!mounted) return;
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => NovelReaderPage(title: book.title, pages: pages,
          initialPage: book.page, onProgress: (page) => widget.store.save(book.copyWith(page: page)))));
    }
    if (mounted && !_unlinked) await _refreshShelf();
  }

  @override
  Widget build(BuildContext context) {
    final canRead = result.source.canAccess() &&
        (result.book != null || result.publication?.openTextUrl != null);
    return Scaffold(
      appBar: novelAppbar(context, Text(_l(context, 'Book details', '书籍详情'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        NovelResultCard(result: result, cover: cover),
        // Keep optional sections in stable child slots. Inserting/removing a
        // sibling before the TOC would otherwise discard its expansion state.
        if (result.coverUrl != null && cover == null)
          TextButton(onPressed: busy || !result.source.canAccess() ? null : () => run(loadCover),
            child: Text(_l(context, 'Load source cover', '加载书源封面')))
        else const SizedBox.shrink(),
        const SizedBox(height: 16),
        Text(_l(context, 'Description', '简介'), style: Theme.of(context).textTheme.titleMedium),
        Text(result.description ?? _l(context, 'No description provided', '书源未提供简介')),
        const SizedBox(height: 16),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (busy) const LinearProgressIndicator(),
          if (_interrupted)
            TextButton(onPressed: busy || !canRead ? null : () => run(_retryInterrupted, adding: true),
              child: Text(_l(context, 'Interrupted import · Check Bookshelf or retry',
                '导入未完成，请先检查书架或点击重试')))
          else if (_lookupFailed)
            TextButton(onPressed: busy ? null : () => run(_refreshShelf),
              child: Text(_l(context, 'Shelf status unknown. Check Bookshelf or retry.',
                '无法确认入架状态，请查看书架或点击重试。')))
          else if (_unlinked)
            Text(_l(context, 'Added. Link not saved. Open from Bookshelf.',
              '已入架，关联保存失败，请从书架打开。'))
          else if (result.publication?.openTextUrl != null && _added == false)
            Text(_l(context, 'No local link. If previously imported, open from Bookshelf.',
              '未找到本地关联。若曾导入，请从书架打开。')),
          if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ]),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(
            style: _added == true ? OutlinedButton.styleFrom(
              disabledForegroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
            ) : null,
            onPressed: busy || !canRead || _lookupFailed || _added != false ? null : () => run(add, adding: true),
            icon: Icon(_added == true ? Icons.check_circle : Icons.bookmark_add_outlined),
            label: Text(_lookupFailed ? _l(context, 'Check bookshelf', '请检查书架') :
              switch (_added) {
                true => _l(context, 'Added to bookshelf', '已加入书架'),
                false => _l(context, 'Add to bookshelf', '加入书架'),
                null => _l(context, 'Checking bookshelf…', '正在检查书架…'),
              })),
          FilledButton.icon(onPressed: busy || !canRead || _interrupted ? null : () => run(() => read()),
            icon: const Icon(Icons.menu_book), label: Text(_l(context, 'Start reading', '开始阅读'))),
        ]),
        if (result.book != null) ExpansionTile(
          key: const PageStorageKey<String>('novel-detail-toc'),
          title: Text(_l(context, 'Table of contents', '目录')),
          children: [
            if (!busy && chapters == null)
              TextButton(onPressed: busy || !canRead ? null : () => run(() async { await loadChapters(); }),
                child: Text(_l(context, 'Retry chapters', '重试加载目录'))),
            if (chapters?.isEmpty == true) Text(_l(context, 'No chapters available', '暂无章节')),
            for (final chapter in chapters ?? const <OnlineChapter>[])
              ListTile(title: Text(chapter.title), onTap: busy || !canRead ? null : () => run(() => read(chapter))),
          ],
        ) else Text(_l(context, 'No chapter list in this OPDS publication.', '该 OPDS 条目未提供章节目录。')),
      ]),
    );
  }
}
