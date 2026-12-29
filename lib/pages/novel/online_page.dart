import 'package:flutter/material.dart';
import 'package:venera/pages/novel/novel_widgets.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/pages/novel/novel_page.dart' show NovelReaderPage;

String _label(BuildContext context, String en, String zh) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

Future<bool> _consent(BuildContext context, Uri url) async =>
  await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
    title: Text(_label(context, 'Access online source?', '访问在线书源？')),
    content: SingleChildScrollView(child: Text(_label(context,
      'Continue only if you are authorized under the source’s terms. Make one HTTPS request to:\n$url',
      '请仅在符合来源条款且有权访问时继续。将发出一次 HTTPS 请求：\n$url'))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(dialogContext, false),
        child: Text(_label(context, 'Cancel', '取消'))),
      TextButton(onPressed: () => Navigator.pop(dialogContext, true),
        child: Text(_label(context, 'Continue', '继续'))),
    ],
  )) == true;

/// Online books have independent source IDs and are never imported as local TXT.
class OnlineNovelPage extends StatefulWidget {
  const OnlineNovelPage({super.key, required this.client});
  final OnlineNovelClient client;

  @override
  State<OnlineNovelPage> createState() => _OnlineNovelPageState();
}

class _OnlineNovelPageState extends State<OnlineNovelPage> {
  List<OnlineNovel>? _books;
  String _query = '';
  bool _busy = false;
  String? _error;

  Future<void> _load() async {
    if (!await _consent(context, widget.client.source.catalogUrl) || !mounted) return;
    setState(() { _busy = true; _error = null; });
    try {
      final books = await widget.client.books(consent: true);
      if (mounted) setState(() => _books = books);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(OnlineNovel book) async {
    if (!await _consent(context, book.chaptersUrl) || !mounted) return;
    setState(() { _busy = true; _error = null; });
    try {
      final chapters = await widget.client.chapters(book, consent: true);
      if (!mounted) return;
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => OnlineChaptersPage(client: widget.client, book: book,
          chapters: chapters),
      ));
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final books = _books?.where((b) =>
      '${b.title} ${b.author}'.toLowerCase().contains(_query.toLowerCase())) ??
      const <OnlineNovel>[];
    return PopScope(canPop: !_busy, child: Scaffold(
      appBar: novelAppbar(context, Text(widget.client.source.name)),
      body: Column(children: [
        FilledButton.tonalIcon(onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh),
          label: Text(_label(context, 'Load online catalog', '加载在线书库'))),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        Padding(padding: const EdgeInsets.all(12), child: TextField(
          decoration: novelSearchDecoration(context, _label(context,
            'Search title or author', '搜索书名或作者')),
          onChanged: (text) => setState(() => _query = text),
        )),
        Expanded(child: ListView(children: [
          if (_books != null && books.isEmpty)
            Text(_label(context, 'No matching books', '未找到书籍')),
          for (final book in books)
            ListTile(leading: const NovelCover(online: true), title: Text(book.title), subtitle: Text(book.author),
              onTap: _busy ? null : () => _open(book)),
        ])),
      ]),
    ));
  }
}

class OnlineChaptersPage extends StatefulWidget {
  const OnlineChaptersPage({super.key, required this.client,
    required this.book, required this.chapters});
  final OnlineNovelClient client;
  final OnlineNovel book;
  final List<OnlineChapter> chapters;

  @override
  State<OnlineChaptersPage> createState() => _OnlineChaptersPageState();
}

class _OnlineChaptersPageState extends State<OnlineChaptersPage> {
  final _progress = <String, int>{};
  bool _busy = false;
  String? _error;

  Future<void> _read(OnlineChapter chapter) async {
    if (!await _consent(context, chapter.textUrl) || !mounted) return;
    setState(() { _busy = true; _error = null; });
    try {
      final pages = await widget.client.readChapter(chapter, consent: true);
      if (!mounted) return;
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => NovelReaderPage(title: chapter.title, pages: pages,
          initialPage: _progress[chapter.id] ?? 0,
          onProgress: (page) async { _progress[chapter.id] = page; }),
      ));
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(canPop: !_busy, child: Scaffold(
    appBar: novelAppbar(context, Text(widget.book.title)),
    body: ListView(children: [
      if (_busy) const LinearProgressIndicator(),
      if (_error != null) Text(_error!),
      if (widget.chapters.isEmpty) Text(_label(context, 'No chapters', '暂无章节')),
      for (final chapter in widget.chapters)
        ListTile(leading: const Icon(Icons.article_outlined), title: Text(chapter.title),
          subtitle: _progress.containsKey(chapter.id)
            ? Text('${_label(context, "Page", "页")} ${_progress[chapter.id]! + 1}') : null,
          onTap: _busy ? null : () => _read(chapter)),
    ]),
  ));
}
