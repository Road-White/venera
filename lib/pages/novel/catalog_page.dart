import 'package:flutter/material.dart';
import 'package:venera/foundation/novel/catalog.dart';
import 'package:venera/utils/io.dart';

String _label(BuildContext context, String en, String zh) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

class NovelCatalogPage extends StatefulWidget {
  const NovelCatalogPage({super.key, required this.store});
  final NovelCatalogStore store;

  @override
  State<NovelCatalogPage> createState() => _NovelCatalogPageState();
}

class _NovelCatalogPageState extends State<NovelCatalogPage> {
  var _sources = <NovelSourceDescriptor>[];
  bool _busy = true;
  String? _error;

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

  Future<void> _import() async {
    setState(() => _busy = true);
    try {
      final selected = await selectFile(ext: ['json', 'JSON']);
      if (selected == null) return;
      if (await File(selected.path).length() > maxNovelCatalogBytes) {
        throw const FormatException('Catalog exceeds 256 KiB');
      }
      final bytes = await selected.readAsBytes();
      final sources = decodeNovelCatalog(bytes);
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(_label(context, 'Replace source catalog?', '替换小说来源目录？')),
          content: Text(_label(context,
            'Import ${sources.length} source descriptors. This replaces the previous catalog but will not connect to any source or download books.',
            '导入 ${sources.length} 个来源配置。将替换原目录，不会连接来源或下载书籍。')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(_label(context, 'Cancel', '取消')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(_label(context, 'Import', '导入')),
            ),
          ],
        ),
      );
      if (confirmed == true) await widget.store.replace(bytes);
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$error')),
      );
    } finally {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_label(context, 'Novel sources', '小说来源')),
      actions: [
        IconButton(
          tooltip: _label(context, 'Import source JSON', '导入来源 JSON'),
          onPressed: _busy ? null : _import,
          icon: const Icon(Icons.file_open),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text(_label(context,
          'Local descriptors only. Active status means a catalog review is recorded, not that network access is enabled. No remote requests are made.',
          '仅保存本地来源配置。active 表示目录已复核，不代表已启用联网。不会向任何来源发送请求。')),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Text(_error!),
        if (!_busy && _error == null && _sources.isEmpty)
          Text(_label(context, 'Import a version 1 catalog JSON to begin.', '导入 v1 目录 JSON 开始配置。')),
        for (final source in _sources)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(source.name, style: Theme.of(context).textTheme.titleMedium),
                  Text('${source.key} · ${source.format} · v${source.version}'),
                  Text(source.status == 'disabled'
                    ? _label(context, 'Disabled', '已禁用')
                    : _label(context, 'Reviewed (offline)', '已复核（离线）')),
                  Text('${_label(context, "Review date", "复核日期")}: ${source.lastReviewed}'),
                  Text(_label(context, 'Catalog URL', '目录地址')),
                  SelectableText(source.catalogUrl.toString()),
                  Text(_label(context, 'Rights and terms', '授权及条款')),
                  SelectableText(source.rightsUrl.toString()),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}
