import 'package:flutter/material.dart';
import 'package:venera/pages/novel/novel_widgets.dart';
import 'package:venera/foundation/novel/online.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/source_switch.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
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

/// The separate manual preview retains one-shot consent. A shelf reopen
/// additionally verifies the saved edition against the current catalog.
Future<void> openOnlineBook(BuildContext context, OnlineNovelClient client,
    OnlineNovel book, {OnlineShelfStore? shelf, ReadingGrant? grant,
    bool resume = false}) async {
  if (resume) {
    if (grant == null) throw const ReadingAccessRequired();
    final books = await grant.request(client.source, () => context.mounted,
      () => client.books(consent: true));
    if (books.where((b) => sameOnlineEdition(b, book)).length != 1) {
      throw const FormatException('Saved edition unavailable. Progress kept. / 原版本不可用，已保留进度。');
    }
  }
  if (grant == null && (!await _consent(context, book.chaptersUrl) || !context.mounted)) return;
  final chapters = grant == null ? await client.chapters(book, consent: true) :
    await grant.request(client.source, () => context.mounted, () => client.chapters(book, consent: true));
  final entry = grant == null ? await shelf?.load(client.source, book) :
      await shelf?.loadExact(client.source, book);
  if (!context.mounted) return;
  await Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (_) => OnlineChaptersPage(client: client, book: book,
      chapters: chapters, shelf: shelf, entry: entry, grant: grant,
      initialChapter: resume && entry?.chapterId != null ? resumeChapter(entry!, chapters) : null),
  ));
}

/// Online books have independent source IDs and are never imported as local TXT.
class OnlineNovelPage extends StatefulWidget {
  const OnlineNovelPage({super.key, required this.client, this.shelf, this.grant});
  final ReadingGrant? grant;
  final OnlineShelfStore? shelf;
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
    final grant = widget.grant;
    if (grant == null && (!await _consent(context, widget.client.source.catalogUrl) || !mounted)) return;
    setState(() { _busy = true; _error = null; });
    try {
      final books = grant == null ? await widget.client.books(consent: true) :
        await grant.request(widget.client.source, () => mounted,
          () => widget.client.books(consent: true));
      if (mounted) setState(() => _books = books);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(OnlineNovel book) async {
    setState(() { _busy = true; _error = null; });
    try {
      await openOnlineBook(context, widget.client, book, shelf: widget.shelf, grant: widget.grant);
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
    required this.book, required this.chapters, this.shelf, this.entry,
    this.initialChapter, this.loadSources, this.createClient, this.grant});
  final ReadingGrant? grant;
  final OnlineShelfStore? shelf;
  final OnlineShelfEntry? entry;
  final OnlineNovelClient client;
  final OnlineNovel book;
  final List<OnlineChapter> chapters;
  final OnlineChapter? initialChapter;
  final Future<List<NovelSourceDescriptor>> Function()? loadSources;
  final OnlineNovelClient Function(NovelSourceDescriptor)? createClient;

  @override
  State<OnlineChaptersPage> createState() => _OnlineChaptersPageState();
}

class _OnlineChaptersPageState extends State<OnlineChaptersPage> {
  late OnlineShelfEntry _entry;
  ClassicsRecovery? _recovery;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _entry = widget.entry ?? OnlineShelfEntry(sourceKey: widget.client.source.key,
      origin: widget.client.source.catalogUrl, book: widget.book);
    final chapter = widget.initialChapter;
    if (chapter == null && widget.shelf != null) _checkPrevious(_entry);
    if (chapter != null && widget.chapters.contains(chapter)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_busy) _read(chapter);
      });
    }
  }

  Future<void> _checkPrevious(OnlineShelfEntry initial) async {
    try {
      final offer = await ClassicsRecovery.preview(
        widget.shelf!, widget.client, widget.book, widget.chapters);
      if (mounted && offer != null && identical(initial, _entry)) {
        setState(() => _recovery = offer);
      }
    } catch (_) {
      // Unreadable historical metadata must never block reading a new book.
    }
  }

  Future<void> _copyPrevious(ClassicsRecovery offer) async {
    setState(() { _busy = true; _error = null; });
    final old = offer.previous;
    try {
      final favorite = old.favorite
        ? _label(context, 'favorited', '已收藏')
        : _label(context, 'not favorited', '未收藏');
      final confirmed = await showDialog<bool>(context: context, builder: (dialog) =>
        AlertDialog(
          title: Text(_label(dialog, 'Copy previous progress?', '复制旧版进度？')),
          content: SingleChildScrollView(child: Text(_label(dialog,
            '${old.book.title} · page ${old.page + 1} · $favorite\n'
            'Classics 1.0.0 → 1.1.0. Keep the old record. No network request.',
            '${old.book.title} · 第 ${old.page + 1} 页 · $favorite\n'
            '公版经典 1.0.0 → 1.1.0。保留旧记录，复制进度和收藏状态，不联网。'))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false),
              child: Text(_label(dialog, 'Cancel', '取消'))),
            FilledButton(onPressed: () => Navigator.pop(dialog, true),
              child: Text(_label(dialog, 'Copy', '确认复制'))),
          ],
        ));
      if (!mounted || confirmed != true) return;
      _entry = await offer.copy();
      _recovery = null;
    } catch (_) {
      if (mounted) {
        _error = _label(context, 'Could not copy. Reopen the catalog to check the source and records.',
          '复制失败，请重新打开书库核对书源和记录。');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(OnlineShelfEntry entry) async {
    await widget.shelf?.save(entry);
    _entry = entry;
    _recovery = null;
  }

  Future<void> _favorite() async {
    setState(() { _busy = true; _error = null; });
    try {
      await _save(_entry.copyWith(favorite: !_entry.favorite));
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Called from the reader; the original route and its progress stay intact
  /// until the user deliberately opens an independently identified chapter.
  Future<void> _chooseSource(BuildContext readerContext, OnlineChapter current) async {
    final book = widget.book;
    void notice(String en, String zh) {
      if (readerContext.mounted) ScaffoldMessenger.of(readerContext).showSnackBar(
        SnackBar(content: Text(_label(readerContext, en, zh))));
    }
    if (book.canonicalWorkId == null) {
      notice('This source does not provide a verified cross-source work ID.',
        '当前书源未提供可核对的跨源作品标识。');
      return;
    }
    final load = widget.loadSources;
    final shelf = widget.shelf;
    if (load == null && shelf == null) {
      notice('No configured alternate sources are available.', '没有可用的其他已配置书源。');
      return;
    }
    final session = widget.grant;
    final access = await session?.store.access();
    final sources = access != null ? access.enabled.where(access.canRead).toList() :
      await (load != null ? load() : NovelCatalogStore(shelf!.directory.parent).load());
    if (!readerContext.mounted) return;
    final available = sources.where((source) =>
      source.key != widget.client.source.key &&
      source.catalogUrl != widget.client.source.catalogUrl &&
      source.format == 'chapter-json' && source.canAccess(today: widget.client.today)).toList();
    if (available.isEmpty) {
      notice('No other available chapter sources.', '没有其他可用的章节书源。');
      return;
    }
    final source = await showDialog<NovelSourceDescriptor>(
      context: readerContext,
      builder: (dialogContext) => SimpleDialog(
        title: Text(_label(dialogContext, 'Check another source for this work', '在其他书源核对同一作品')),
        children: [
          for (final source in available)
            SimpleDialogOption(onPressed: () => Navigator.pop(dialogContext, source),
              child: Text('${source.name}\n${source.catalogUrl.host}')),
          SimpleDialogOption(onPressed: () => Navigator.pop(dialogContext),
            child: Text(_label(dialogContext, 'Cancel', '取消'))),
        ],
      ),
    );
    if (source == null || !readerContext.mounted) return;
    final grant = session == null ? null : await ReadingGrant.open(session.store, source);
    if (grant == null &&
        (!await _consent(readerContext, source.catalogUrl) || !readerContext.mounted)) {
      return;
    }
    final client = widget.createClient?.call(source) ?? OnlineNovelClient(source);
    final books = (grant == null ? await client.books(consent: true) :
      await grant.request(client.source, () => readerContext.mounted, () => client.books(consent: true)))
      .where((candidate) => matchesNovelWork(book, candidate)).toList();
    if (!readerContext.mounted) return;
    if (books.isEmpty) {
      notice('No verified matching work in that source.', '该书源未找到标识一致的作品。');
      return;
    }
    final candidate = books.length == 1 ? books.single : await showDialog<OnlineNovel>(
      context: readerContext,
      builder: (dialogContext) => SimpleDialog(
        title: Text(_label(dialogContext, 'Choose matching edition', '选择匹配版本')),
        children: [
          for (final candidate in books)
            SimpleDialogOption(onPressed: () => Navigator.pop(dialogContext, candidate),
              child: Text('${candidate.title} · ${candidate.id}')),
          SimpleDialogOption(onPressed: () => Navigator.pop(dialogContext),
            child: Text(_label(dialogContext, 'Cancel', '取消'))),
        ],
      ),
    );
    if (candidate == null || !readerContext.mounted) return;
    if (grant == null &&
        (!await _consent(readerContext, candidate.chaptersUrl) || !readerContext.mounted)) {
      return;
    }
    final chapters = grant == null ? await client.chapters(candidate, consent: true) :
      await grant.request(client.source, () => readerContext.mounted,
        () => client.chapters(candidate, consent: true));
    if (!readerContext.mounted) return;
    if (chapters.isEmpty) {
      notice('The alternate source has no chapters.', '其他书源暂无章节。');
      return;
    }
    final entry = grant == null ? await shelf?.load(source, candidate) :
      await shelf?.loadExact(source, candidate);
    if (!readerContext.mounted) return;
    final match = matchingNovelChapter(current, chapters);
    // No cross-source page copying: a target book resumes only its own progress.
    // If a chapter cannot be verified, the destination TOC allows manual choice.
    await Navigator.of(readerContext).push<void>(MaterialPageRoute(
      builder: (_) => OnlineChaptersPage(client: client, book: candidate,
        chapters: chapters, shelf: shelf, entry: entry, initialChapter: match, grant: grant,
        loadSources: widget.loadSources, createClient: widget.createClient),
    ));
  }

  Future<void> _read(OnlineChapter chapter) async {
    var index = widget.chapters.indexOf(chapter);
    setState(() { _busy = true; _error = null; });
    try {
      while (mounted && index >= 0 && index < widget.chapters.length) {
        final current = widget.chapters[index];
        final grant = widget.grant;
        if (grant == null && (!await _consent(context, current.textUrl) || !mounted)) break;
        final pages = grant == null ? await widget.client.readChapter(current, consent: true) :
          await grant.request(widget.client.source, () => mounted,
            () => widget.client.readChapter(current, consent: true));
        if (!mounted) break;
        final initial = _entry.chapterId == current.id ? _entry.page : 0;
        if (initial >= pages.length) {
          setState(() => _error = _label(context, 'Saved page unavailable. Progress kept.',
            '原页码已不可用，已保留进度。'));
          break;
        }
        await _save(_entry.copyWith(chapterId: current.id, page: initial));
        if (!mounted) break;
        final shift = await Navigator.of(context).push<int>(MaterialPageRoute(
          builder: (readerContext) => NovelReaderPage(title: current.title, pages: pages,
            initialPage: initial,
            currentSourceName: widget.client.source.name,
            onChooseSource: () => _chooseSource(readerContext, current),
            previousChapter: index > 0 ? () => Navigator.of(readerContext).pop(-1) : null,
            nextChapter: index + 1 < widget.chapters.length ? () => Navigator.of(readerContext).pop(1) : null,
            onProgress: (page) => _save(_entry.copyWith(chapterId: current.id, page: page))),
        ));
        if (shift == null || (shift != -1 && shift != 1)) break;
        index += shift;
      }
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(canPop: !_busy, child: Scaffold(
    appBar: novelAppbar(context, Text(widget.book.title), actions: [
      IconButton(tooltip: _label(context, 'Toggle online favorite', '切换在线收藏'),
        onPressed: _busy ? null : _favorite,
        icon: Icon(_entry.favorite ? Icons.star : Icons.star_border)),
    ]),
    body: ListView(children: [
      if (_busy) const LinearProgressIndicator(),
      if (_error != null) Text(_error!),
      if (_recovery case final offer?)
        ListTile(leading: const Icon(Icons.history),
          title: Text(_label(context, 'Copy progress from Classics 1.0.0', '复制公版经典 1.0.0 的进度')),
          onTap: _busy ? null : () => _copyPrevious(offer)),
      if (_entry.chapterId != null && resumeChapter(_entry, widget.chapters) == null)
        Text(_label(context, 'Saved chapter missing. Select a chapter to continue.',
          '上次章节已不存在，请从目录选择章节。')),
      if (widget.chapters.isEmpty) Text(_label(context, 'No chapters', '暂无章节')),
      for (final chapter in widget.chapters)
        ListTile(leading: const Icon(Icons.article_outlined), title: Text(chapter.title),
          subtitle: _entry.chapterId == chapter.id
            ? Text('${_label(context, "Continue at page", "继续阅读第")} ${_entry.page + 1}') : null,
          onTap: _busy ? null : () => _read(chapter)),
    ]),
  ));
}
