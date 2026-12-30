import 'package:flutter/material.dart';
import 'package:venera/foundation/novel/text_search.dart';
import 'package:venera/pages/novel/novel_widgets.dart';

class NovelTextSearchPage extends StatefulWidget {
  const NovelTextSearchPage({
    super.key,
    required this.pages,
    required this.current,
  });
  final List<String> pages;
  final int current;
  @override
  State<NovelTextSearchPage> createState() => _SearchState();
}

class _SearchState extends State<NovelTextSearchPage> {
  final controller = TextEditingController();
  String get query => controller.text;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  NovelResults? results;
  bool busy = false;
  String label(String en, String zh) =>
      Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

  Future<void> submit() async {
    if (busy || query.trim().isEmpty || query.length > novelQueryLimit) return;
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      results = null;
    });
    final found = await searchNovelText(
      widget.pages,
      query,
      cancelled: () => !mounted,
    );
    if (mounted) {
      setState(() {
        results = found;
        busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = results;
    final count = data?.hits.length ?? 0;
    final tooLong = query.length > novelQueryLimit;
    return Scaffold(
      appBar: novelAppbar(context, Text(label('Find text', '查找文字'))),
      body: SafeArea(
        child: ListView.builder(
          padding: const EdgeInsets.all(12),
          itemCount: count + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: controller,
                    autofocus: !busy && data == null,
                    readOnly: busy,
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    textInputAction: TextInputAction.search,
                    decoration:
                        novelSearchDecoration(
                          context,
                          label('Loaded text only', '仅查找已加载的正文'),
                        ).copyWith(
                          errorText: tooLong
                              ? label(
                                  'Shorten your search (max $novelQueryLimit UTF-16 units)',
                                  '请缩短关键词（最多 $novelQueryLimit 个 UTF-16 单元）',
                                )
                              : null,
                          errorMaxLines: 3,
                        ),
                    onChanged: (s) => setState(() {
                      results = null;
                    }),
                    onSubmitted: (_) => submit(),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: busy || query.trim().isEmpty || tooLong
                        ? null
                        : submit,
                    child: Text(label('Find', '查找')),
                  ),
                  if (busy) const LinearProgressIndicator(),
                  if (data != null)
                    Semantics(
                      liveRegion: true,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          count == 0
                              ? label('No matches', '未找到匹配文字')
                              : data.truncated
                              ? label('First $count matches', '仅显示前 $count 处匹配')
                              : label('Matches · $count', '匹配 $count 处'),
                        ),
                      ),
                    ),
                ],
              );
            }
            final hit = data!.hits[index - 1];
            final a = hit.first + 1, b = hit.last + 1;
            return ListTile(
              selected: hit.first == widget.current,
              title: Text(
                a == b
                    ? label('Page $a', '第 $a 页')
                    : label('Pages $a–$b', '第 $a–$b 页'),
              ),
              subtitle: Text(hit.excerpt),
              trailing: hit.first == widget.current
                  ? Icon(
                      Icons.bookmark,
                      semanticLabel: label('Current page', '当前页'),
                    )
                  : null,
              onTap: () => Navigator.pop(context, hit.first),
            );
          },
        ),
      ),
    );
  }
}
