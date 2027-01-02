import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:venera/components/components.dart' show AppTabBar;
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/foundation/novel/discovery.dart';
import 'package:venera/foundation/novel/novel_search_history.dart';
import 'package:venera/foundation/novel/novel_search_service.dart';
import 'package:venera/foundation/novel/store.dart';
import 'package:venera/foundation/novel/online_shelf.dart';
import 'package:venera/foundation/novel/source_switch.dart';
import 'package:venera/pages/novel/novel_detail_page.dart';
import 'package:venera/pages/novel/novel_widgets.dart';

String _label(BuildContext context, String en, String zh) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

List<NovelSearchResult> _results(NovelSourceBooks group) => [
  for (final book in group.books) NovelSearchResult.chapter(group.source, book),
  for (final publication in group.publications)
    NovelSearchResult.opds(group.source, publication),
];

Future<void> _open(BuildContext context, NovelStore store,
    NovelCatalogStore catalog, NovelSearchResult result,
    {List<NovelSearchResult> matches = const []}) async {
  try {
    final access = await catalog.access();
    if (!access.allows(result.source)) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_label(context, 'Source changed or removed. Refresh first.', '书源已变更或移除，请先刷新。'))));
      return;
    }
    final chosen = await preferredEdition(result, matches, access, OnlineShelfStore(store.directory));
    if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
      await openNovelDetail(context, chosen, store: store, catalog: catalog);
    }
  } catch (_) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(_label(context, 'Could not open book. Please retry.', '无法打开书籍，请重试。'))));
  }
}

class NovelHomePage extends StatefulWidget {
  const NovelHomePage({super.key, required this.store,
    this.service = const NovelDiscoveryService(), this.catalog, this.history});
  final NovelStore store;
  final NovelDiscoveryService service;
  final NovelCatalogStore? catalog;
  final NovelSearchHistory? history;

  @override
  State<NovelHomePage> createState() => _NovelHomePageState();
}

class _NovelHomePageState extends State<NovelHomePage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  NovelCatalogStore get _catalog => widget.catalog ?? NovelCatalogStore(widget.store.directory);
  List<NovelSourceDescriptor> _sources = const [];
  final _groups = <String, NovelSourceBooks>{};
  TabController? _tabs;
  bool _busy = false;
  bool _loading = true;
  String? _error;
  int _generation = 0;
  int _revision = 0;

  NovelSourceDescriptor? get _selected =>
      _tabs == null ? null : _sources[_tabs!.index];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reload();
  }

  @override
  void didUpdateWidget(NovelHomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.catalog != oldWidget.catalog || widget.store != oldWidget.store) {
      _reload();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tabs?.dispose();
    super.dispose();
  }

  NovelAccess _access = const NovelAccess([], {});
  String? _shown;
  String _identity(NovelSourceDescriptor source) =>
      _access.revision(source) ?? NovelAccess.fingerprint(source);

  // Read local descriptors only. Never carry a preview to a changed descriptor.
  Future<void> _reload() async {
    final revision = ++_revision;
    try {
      final access = await _catalog.access();
      final sources = access.enabled;
      if (!mounted || revision != _revision) return;
      setState(() {
        _loading = false;
        _error = null;
        final oldIds = _sources.map(_identity).toList();
        final previous = _selected == null ? null : _identity(_selected!);
        _access = access;
        final ids = sources.map(_identity).toList();
        if (listEquals(ids, oldIds)) return;
        final selected = _selected;
        final index = sources.indexWhere((s) => s.key == selected?.key);
        if (selected == null || index < 0 || ids[index] != previous) {
          _generation++;
          _busy = false;
        }
        _groups.removeWhere((_, group) => !access.allows(group.source) || !oldIds.contains(_identity(group.source)));
        _tabs?.dispose();
        _sources = sources;
        _tabs = sources.isEmpty ? null : TabController(
          vsync: this, length: sources.length, initialIndex: index < 0 ? 0 : index,
        );
        _tabs?.addListener(_onSelection);
      });
      _onSelection();
    } catch (_) {
      if (!mounted || revision != _revision) return;
      setState(() {
        _generation++;
        _busy = _loading = false;
        _tabs?.dispose();
        _tabs = null;
        _shown = null;
        _sources = const [];
        _groups.clear();
        _error = _label(context, 'Unable to load sources. Please retry.', '无法读取书源，请重试。');
      });
    }
  }

  void _onSelection() {
    final source = _selected;
    final id = source == null ? null : _identity(source);
    if (id == _shown) return;
    _shown = id;
    if (_busy) _cancel();
    if (source != null && !_groups.containsKey(source.key)) _refresh();
  }

  Future<void> _refresh() async {
    if (_busy) return;
    final source = _selected;
    if (source == null) {
      await _reload();
      return;
    }
    final generation = ++_generation;
    final access = _access;
    setState(() => _busy = true);
    bool current() => mounted && generation == _generation;
    try {
      final granted = access.allows(source);
      if (!granted) {
        await _reload();
        return;
      }
      final result = await widget.service.load([source], consent: granted,
        isCurrent: current, stillPresent: (s) async => (await _catalog.access()).retains(access, s));
      if (!current()) return;
      await _reload();
      if (current() && result.isNotEmpty &&
          (await _catalog.access()).retains(access, source) && current()) {
        setState(() => _groups[source.key] = result.single);
      }
    } catch (_) {
      if (current()) setState(() => _groups[source.key] = NovelSourceBooks(source, failed: true));
    } finally {
      if (current()) setState(() => _busy = false);
    }
  }

  void _cancel() {
    ++_generation;
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: novelAppbar(context, Text(_label(context, 'Novel home', '小说主页'))),
    body: Padding(padding: const EdgeInsets.fromLTRB(12, 12, 12, 0), child: Column(children: [
      InkWell(
        onTap: () => Navigator.of(context).push<void>(MaterialPageRoute(
          builder: (_) => NovelSearchPage(store: widget.store, service: widget.service,
            catalog: _catalog, history: widget.history))),
        borderRadius: BorderRadius.circular(12),
        child: InputDecorator(
          decoration: novelSearchDecoration(context,
            _label(context, 'Search online novels', '搜索在线小说')),
          child: Text(_label(context, 'Title, author or keyword', '书名、作者或关键词')),
        ),
      ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: Text(_label(context, 'Discover', '发现书籍'),
          style: Theme.of(context).textTheme.titleLarge)),
        if (_busy) TextButton(onPressed: _cancel,
          child: Text(_label(context, 'Cancel', '取消')))
        else TextButton.icon(onPressed: _loading ? null : _refresh, icon: const Icon(Icons.refresh),
          label: Text(_label(context, 'Refresh', '刷新'))),
      ]),
      if (_loading || _busy) const LinearProgressIndicator(),
      if (_error != null) Text(_error!),
      if (_tabs case final tabs?) ...[
        AppTabBar(
          key: PageStorageKey(_sources.map((s) => s.key).join(',')),
          controller: tabs,
          tabs: [for (final source in _sources) _sourceTab(source)],
        ),
        Expanded(child: TabBarView(
          key: ObjectKey(tabs),
          controller: tabs,
          children: [for (final source in _sources) _page(source, _groups[source.key])],
        )),
      ] else if (!_loading && _error == null)
        Expanded(child: ListView(children: [Text(_label(context,
          'No eligible sources. Enable a reviewed source in Source management.',
          '暂无可用书源，请在书源管理中启用已复核的书源。'))])),
    ])),
  );

  Tab _sourceTab(NovelSourceDescriptor source) {
    final duplicate = _sources.any((s) => s.name == source.name && s.key != source.key);
    final label = duplicate ? '${source.name} · ${source.key}' : source.name;
    return Tab(key: ValueKey(source.key), child: Tooltip(
      message: label,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .7),
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    ));
  }

  Widget _page(NovelSourceDescriptor source, NovelSourceBooks? group) => ListView(
    key: PageStorageKey(_identity(source)),
    padding: const EdgeInsets.symmetric(vertical: 8),
    children: [
      if (group == null)
        Text(_busy ? '' : _label(context, 'Refresh to retry.', '点击刷新重试。'))
      else
        Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (group.failed)
              Text(_label(context, 'Source unavailable. Refresh to retry.', '此书源加载失败，可刷新重试。'))
            else ...[
              if (group.recommendations.isEmpty && group.rankings.isEmpty && group.updates.isEmpty)
                Text(_label(context,
                  'Recommendations, rankings and updates are not provided by this catalog.',
                  '当前书源未提供推荐、榜单和更新栏目。')),
              for (final section in [
                (_label(context, 'Source recommendations', '书源推荐'), group.recommendations),
                (_label(context, 'Source rankings', '书源榜单'), group.rankings),
                (_label(context, 'Source updates', '书源更新'), group.updates),
              ])
                if (section.$2.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(section.$1, style: Theme.of(context).textTheme.titleMedium),
                  for (final book in section.$2.take(6))
                    NovelResultCard(result: NovelSearchResult.chapter(group.source, book),
                      onTap: () => _open(context, widget.store, _catalog,
                        NovelSearchResult.chapter(group.source, book))),
                  if (section.$2.length > 6)
                    Text(_label(context, 'Limited preview', '仅预览部分书籍')),
                ],
              Text(_label(context, 'Source catalog', '书源书目'),
                style: Theme.of(context).textTheme.titleMedium),
              if (_results(group).isEmpty) Text(_label(context, 'No books returned', '未返回书籍')),
              for (final result in _results(group).take(10))
                NovelResultCard(result: result, onTap: () => _open(context, widget.store, _catalog, result)),
              if (_results(group).length > 10 || group.truncated)
                Text(_label(context, 'Limited preview. Use search for more.', '仅预览部分书籍，可进入搜索。')),
            ],
          ],
        ))),
    ],
  );
}

class NovelSearchPage extends StatefulWidget {
  const NovelSearchPage({super.key, required this.store,
    this.service = const NovelDiscoveryService(), this.catalog, this.history});
  final NovelStore store;
  final NovelDiscoveryService service;
  final NovelCatalogStore? catalog;
  final NovelSearchHistory? history;

  @override
  State<NovelSearchPage> createState() => _NovelSearchPageState();
}

class _NovelSearchPageState extends State<NovelSearchPage> {
  final _query = TextEditingController();
  late final _history = widget.history ?? NovelSearchHistory(widget.store.directory);
  List<String> _terms = [];
  NovelCatalogStore get _catalog => widget.catalog ?? NovelCatalogStore(widget.store.directory);
  List<NovelSourceBooks>? _groups;
  String _submitted = '';
  String? _error;
  bool _busy = false;
  bool _saving = true;
  bool _historyError = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void dispose() {
    ++_generation;
    _query.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final terms = await _history.load();
      if (mounted) setState(() => _terms = terms);
    } catch (_) {
      if (mounted) setState(() => _historyError = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _saveHistory(List<String> terms) async {
    if (_saving || _historyError) return;
    setState(() => _saving = true);
    try {
      await _history.save(terms);
      if (mounted) setState(() => _terms = terms);
    } catch (_) {
      if (mounted) setState(() => _historyError = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _clearHistory() async {
    final confirmed = await showDialog<bool>(context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_label(context, 'Clear search history?', '清空搜索记录？')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_label(context, 'Cancel', '取消'))),
          TextButton(onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_label(context, 'Clear', '清空'))),
        ],
      ));
    if (mounted && confirmed == true) await _saveHistory([]);
  }

  Future<void> _submit(String input) async {
    if (_busy || _saving) return;
    if (!validNovelQuery(input)) {
      setState(() => _error = _label(context, 'Enter 1–128 search characters.', '请输入 1–128 个搜索字符。'));
      return;
    }
    final terms = input.trim();
    // Make room for results on narrow mobile screens.
    FocusScope.of(context).unfocus();
    final generation = ++_generation;
    setState(() { _busy = true; _error = null; });
    bool current() => mounted && generation == _generation;
    try {
      final access = await _catalog.access();
      final sources = access.enabled;
      if (!current()) return;
      if (sources.isEmpty) {
        setState(() => _error = _label(context,
          'No eligible sources. Enable a reviewed source in Source management.', '暂无可用书源，请在书源管理中启用已复核的书源。'));
        return;
      }
      await _saveHistory(NovelSearchHistory.withQuery(_terms, terms));
      if (!current()) return;
      setState(() { _submitted = terms; _groups = null; });
      final groups = await widget.service.load(sources, consent: sources.every(access.allows), query: terms,
        isCurrent: current, stillPresent: (source) async => (await _catalog.access()).retains(access, source));
      if (!current()) return;
      final latest = await _catalog.access();
      if (current()) {
        setState(() => _groups =
            groups.where((g) => latest.retains(access, g.source)).toList());
      }
    } catch (_) {
      if (current()) setState(() => _error = _label(context, 'Search failed. Please retry.', '搜索失败，请重试。'));
    } finally {
      if (current()) setState(() => _busy = false);
    }
  }

  void _cancel() {
    ++_generation;
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final results = rankNovelResults([
      for (final group in _groups ?? <NovelSourceBooks>[])
        ...rankNovelResults(_results(group), _submitted,
          preserveRemoteMatches: group.remoteMatches),
    ], _submitted, preserveRemoteMatches: true);
    return Scaffold(
      appBar: novelAppbar(context, Text(_label(context, 'Search novels', '小说搜索'))),
      body: Column(children: [
        Padding(padding: const EdgeInsets.all(12), child: TextField(
          controller: _query,
          autofocus: true,
          textInputAction: TextInputAction.search,
          maxLength: 128,
          onSubmitted: _submit,
          decoration: novelSearchDecoration(context, _label(context, 'Search novels', '搜索小说'))
            .copyWith(suffixIcon: IconButton(
              tooltip: _label(context, 'Search', '搜索'),
              onPressed: _busy || _saving ? null : () => _submit(_query.text),
              icon: const Icon(Icons.search))),
        )),
        if (_busy) ...[
          const LinearProgressIndicator(),
          TextButton(onPressed: _cancel, child: Text(_label(context, 'Cancel search', '取消搜索'))),
        ],
        if (_error != null) Text(_error!),
        Expanded(child: ListView(padding: const EdgeInsets.all(12), children: [
          if (_historyError) Text(_label(context, 'Search history unavailable', '搜索记录暂不可用')),
          if (_terms.isNotEmpty) ...[
            Row(children: [
              Expanded(child: Text(_label(context, 'Recent searches', '最近搜索'))),
              TextButton(onPressed: _saving || _busy ? null : _clearHistory,
                child: Text(_label(context, 'Clear history', '清空记录'))),
            ]),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final term in _terms)
                InputChip(label: Text(term, overflow: TextOverflow.ellipsis),
                  onPressed: _busy || _saving ? null : () {
                    _query.text = term;
                    _submit(term);
                  },
                  onDeleted: _busy || _saving ? null :
                    () => _saveHistory(_terms.where((value) => value != term).toList())),
            ]),
          ],
          if (_groups != null) ...[
            Text(_label(context, 'Results for “$_submitted”', '“$_submitted”的搜索结果'),
              style: Theme.of(context).textTheme.titleMedium),
            for (final group in _groups!.where((g) => g.failed))
              Text(_label(context, '${group.source.name}: failed; submit again to retry.',
                '${group.source.name}：加载失败，可重新提交重试。')),
            if (_groups!.any((g) => g.truncated))
              Text(_label(context, 'Some source catalogs returned limited metadata.',
                '部分书源仅返回有限书目元数据。')),
            if (results.isEmpty) Text(_label(context, 'No matching novels', '未找到匹配小说')),
            for (final result in results)
              NovelResultCard(result: result, onTap: () => _open(context, widget.store, _catalog, result, matches: results)),
          ],
        ])),
      ]),
    );
  }
}
