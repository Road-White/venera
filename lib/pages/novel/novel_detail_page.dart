import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:venera/foundation/novel/discovery.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/foundation/novel/opds_preview.dart';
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
    {required NovelStore store, OnlineNovelClient? client}) =>
  Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (_) => NovelDetailPage(result: result, store: store, client: client)));

class NovelDetailPage extends StatefulWidget {
  const NovelDetailPage({super.key, required this.result, required this.store, this.client});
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

  Future<bool> consent(Uri uri) async =>
    await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      title: Text(_l(context, 'Access online source?', '访问在线书源？')),
      content: SingleChildScrollView(child: Text(_l(context,
        'Continue only if authorized to access under the source terms. One HTTPS request:\n$uri',
        '仅在符合来源条款且有权访问时继续。将发出一次 HTTPS 请求：\n$uri'))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(_l(context, 'Cancel', '取消'))),
        TextButton(onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(_l(context, 'Continue', '继续'))),
      ],
    )) == true;

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() { busy = true; error = null; });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> loadChapters() async {
    if (!result.source.canAccess()) throw const FormatException('Source is not available');
    if (chapters != null) return true;
    if (!await consent(result.book!.chaptersUrl) || !mounted) return false;
    final loaded = await client.chapters(result.book!, consent: true);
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
    if (!await consent(uri) || !mounted) return;
    final bytes = await fetchNovelResource(uri, mime, 1024 * 1024);
    if (mounted) setState(() => cover = Uint8List.fromList(bytes));
  }

  Future<void> add() async {
    if (result.book != null) {
      final entry = await shelf.load(result.source, result.book!);
      await shelf.save(entry);
    } else {
      final link = result.publication?.openTextUrl;
      if (link == null || !await consent(link) || !mounted) return;
      await importOpdsText(result.source, result.publication!, widget.store, consent: true);
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(_l(context, 'Added to bookshelf', '已加入书架'))));
  }

  Future<void> read([OnlineChapter? selected]) async {
    if (result.book != null) {
      if (!await loadChapters() || !mounted) return;
      final loaded = chapters!;
      if (loaded.isEmpty) throw const FormatException('No chapters available');
      final entry = await shelf.load(result.source, result.book!);
      if (!mounted) return;
      final initial = selected ?? loaded.firstWhere(
        (chapter) => chapter.id == entry.chapterId, orElse: () => loaded.first);
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => OnlineChaptersPage(client: client, book: result.book!,
          chapters: loaded, entry: entry, shelf: shelf, initialChapter: initial)));
    } else {
      final link = result.publication?.openTextUrl;
      if (link == null || !await consent(link) || !mounted) return;
      final book = await importOpdsText(result.source, result.publication!, widget.store, consent: true);
      final pages = await widget.store.readPages(book);
      if (!mounted) return;
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => NovelReaderPage(title: book.title, pages: pages,
          initialPage: book.page, onProgress: (page) => widget.store.save(book.copyWith(page: page)))));
    }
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
          if (error != null) Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ]),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(onPressed: busy || !canRead ? null : () => run(add),
            icon: const Icon(Icons.bookmark_add_outlined), label: Text(_l(context, 'Add to bookshelf', '加入书架'))),
          FilledButton.icon(onPressed: busy || !canRead ? null : () => run(() => read()),
            icon: const Icon(Icons.menu_book), label: Text(_l(context, 'Start reading', '开始阅读'))),
        ]),
        if (result.book != null) ExpansionTile(
          key: const PageStorageKey<String>('novel-detail-toc'),
          title: Text(_l(context, 'Table of contents', '目录')),
          children: [
            if (chapters == null)
              TextButton(onPressed: busy || !canRead ? null : () => run(() async { await loadChapters(); }),
                child: Text(_l(context, 'Load chapters', '加载目录'))),
            if (chapters?.isEmpty == true) Text(_l(context, 'No chapters available', '暂无章节')),
            for (final chapter in chapters ?? const <OnlineChapter>[])
              ListTile(title: Text(chapter.title), onTap: busy || !canRead ? null : () => run(() => read(chapter))),
          ],
        ) else Text(_l(context, 'No chapter list in this OPDS publication.', '该 OPDS 条目未提供章节目录。')),
      ]),
    );
  }
}
