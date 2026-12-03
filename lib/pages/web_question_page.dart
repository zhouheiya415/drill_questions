import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/utils.dart';
import '../core/widgets.dart';
import '../data/ai_service.dart';
import '../data/import_service.dart';
import '../data/models.dart';
import '../data/web_content_service.dart';
import '../data/web_question_service.dart';
import '../providers.dart';
import 'ai_settings_page.dart';
import 'import_preview_card.dart';

class WebQuestionPage extends ConsumerStatefulWidget {
  const WebQuestionPage({super.key});

  @override
  ConsumerState<WebQuestionPage> createState() => _WebQuestionPageState();
}

class _WebQuestionPageState extends ConsumerState<WebQuestionPage> {
  final _searchController = TextEditingController();
  final _urlController = TextEditingController();
  List<WebSearchResult> _results = const [];
  WebArticle? _article;
  ImportPreview? _preview;
  bool _searching = false;
  bool _loadingArticle = false;
  bool _generating = false;
  bool _importing = false;
  int _count = 5;
  String? _error;
  String? _status;

  bool get _busy => _searching || _loadingArticle || _generating || _importing;

  @override
  void dispose() {
    _searchController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_busy) return;
    final query = _searchController.text.trim();
    if (query.isEmpty) {
      showAppSnack(context, '请输入科普、百科或新闻关键词。', error: true);
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
      _status = '正在通过 Bing 搜索“$query”…';
      _results = const [];
      _preview = null;
    });
    try {
      final results = await ref.read(webContentServiceProvider).search(query);
      if (!mounted) return;
      setState(() {
        _results = results;
        _status = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _loadUrl(String rawUrl) async {
    if (_busy) return;
    final url = rawUrl.trim();
    if (url.isEmpty) {
      showAppSnack(context, '请先填写网页链接。', error: true);
      return;
    }
    setState(() {
      _loadingArticle = true;
      _error = null;
      _article = null;
      _preview = null;
      _status = '正在读取网页正文…';
    });
    try {
      final article = await ref
          .read(webContentServiceProvider)
          .fetchArticle(url);
      if (!mounted) return;
      setState(() {
        _article = article;
        _urlController.text = article.url;
        _status = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loadingArticle = false);
    }
  }

  Future<({AiConfig config, String apiKey})?> _ensureAiReady() async {
    final repo = ref.read(aiConfigRepositoryProvider);
    var config = await repo.loadConfig();
    var key = await repo.loadApiKey();
    if (config.isConfigured && key != null && key.trim().isNotEmpty) {
      return (config: config, apiKey: key.trim());
    }
    if (!mounted) return null;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('需要先配置 AI 出题'),
        content: const Text(
          '网页正文需要发送到你配置的 OpenAI 兼容模型，'
          '由模型根据文章内容生成题目、答案和解析。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('去配置'),
          ),
        ],
      ),
    );
    if (go == true && mounted) {
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const AiSettingsPage()));
      if (!mounted) return null;
      config = await repo.loadConfig();
      key = await repo.loadApiKey();
      if (config.isConfigured && key != null && key.trim().isNotEmpty) {
        return (config: config, apiKey: key.trim());
      }
    }
    return null;
  }

  Future<void> _generateQuestions() async {
    final article = _article;
    if (article == null || _busy) return;
    final ready = await _ensureAiReady();
    if (ready == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('用这篇文章生成题目？'),
        content: Text(
          '文章：${article.title}\n'
          '字数：约 ${article.characterCount} 字\n'
          '目标题量：$_count 道\n\n'
          '正文会发送到你配置的 AI 接口。生成的题目属于 AI 原创模拟题，'
          '不是原站点真题；导入前会显示预览，答案请自行核对。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('开始生成'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _generating = true;
      _error = null;
      _status = 'AI 正在阅读文章并出题…';
    });
    try {
      final result = await ref
          .read(webQuestionImportServiceProvider)
          .generate(
            article: article,
            config: ready.config,
            apiKey: ready.apiKey,
            count: _count,
          );
      if (!mounted) return;
      setState(() {
        _preview = result.preview;
        _status = result.truncated
            ? '文章较长，只使用了前 ${result.usedCharacters} 字供 AI 出题。'
            : '已生成 ${result.preview.validCount} 道可用题，请预览核对。';
      });
    } on AiServiceException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on WebQuestionException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) setState(() => _error = '出题失败：$error');
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _import() async {
    final preview = _preview;
    if (preview == null || !preview.canImport || _importing) return;
    setState(() => _importing = true);
    try {
      final result = await ref.read(importServiceProvider).commit(preview);
      refreshStudyData(ref);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('网页出题导入完成'),
          content: Text(
            '成功导入 ${result.importedQuestions} 道 AI 原创模拟题。'
            '${result.duplicateCount > 0 ? '\n已跳过 ${result.duplicateCount} 道重复题。' : ''}'
            '\n\n这些题不是真题，请结合原文核对事实；'
            '题目解析中保留了文章来源，缺解析时也可再调用 AI 补全。',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) showAppSnack(context, '导入失败：$error', error: true);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _resetArticle() {
    if (_busy) return;
    setState(() {
      _article = null;
      _preview = null;
      _error = null;
      _status = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    var content = <Widget>[];
    if (_article != null) {
      content = [
        _ArticleCard(
          article: _article!,
          count: _count,
          generating: _generating,
          enabled: !_busy,
          onCountChanged: (value) => setState(() => _count = value),
          onGenerate: _generateQuestions,
          onReset: _resetArticle,
        ),
      ];
    } else {
      content = [
        SurfaceCard(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle(
                title: '搜索科普 / 百科',
                subtitle: '通过 Bing 搜索结果找到文章，再读取正文',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _searchController,
                enabled: !_busy,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  labelText: '关键词',
                  hintText: '例如：二十四节气、量子计算、民法典',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: IconButton(
                    tooltip: '搜索',
                    onPressed: _busy ? null : _search,
                    icon: _searching
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.arrow_forward_rounded),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '搜索查询会发送给 Bing；搜索结果版权归原站点所有。'
                '应用只读取你选中的公开页面，不绕过登录、付费墙或验证码。',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurface.withValues(alpha: 0.45),
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 12),
              const SectionTitle(
                title: '或者直接粘贴网页链接',
                subtitle: '适用于百科、科普文章、政府公开信息等',
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _urlController,
                enabled: !_busy,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '网页 URL',
                  hintText: 'https://…',
                  prefixIcon: Icon(Icons.link_rounded),
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _busy ? null : () => _loadUrl(_urlController.text),
                icon: const Icon(Icons.article_outlined, size: 18),
                label: const Text('读取网页正文'),
              ),
            ],
          ),
        ),
        if (_results.isNotEmpty) ...[
          const SizedBox(height: 16),
          const SectionTitle(title: '搜索结果', subtitle: '点击一篇公开文章读取正文'),
          const SizedBox(height: 6),
          Text(
            '优先选择百科条目或文章详情页；站点首页、列表页和视频页通常无法提取正文。',
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.45),
              height: 1.6,
            ),
          ),
          const SizedBox(height: 10),
          for (final result in _results)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _SearchResultCard(
                result: result,
                enabled: !_busy,
                onTap: () => _loadUrl(result.url),
              ),
            ),
        ],
      ];
    }

    if (_busy) {
      content.add(const SizedBox(height: 18));
      content.add(
        _ProgressCard(
          label: _status ?? '正在处理…',
          searching: _searching,
          loading: _loadingArticle,
          generating: _generating,
        ),
      );
    }

    if (_error != null) {
      content.add(const SizedBox(height: 16));
      content.add(
        SurfaceCard(
          padding: const EdgeInsets.all(18),
          child: Text(
            _error!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.error,
              height: 1.6,
            ),
          ),
        ),
      );
    }

    if (_status != null && !_busy) {
      content.add(const SizedBox(height: 12));
      content.add(
        Text(
          _status!,
          style: theme.textTheme.labelSmall?.copyWith(
            color: scheme.onSurface.withValues(alpha: 0.45),
          ),
        ),
      );
    }

    if (_preview != null) {
      content.add(const SizedBox(height: 16));
      content.add(
        ImportPreviewCard(
          preview: _preview!,
          importing: _importing,
          onImport: _import,
          onPickAgain: null,
          origin: _article?.title,
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        title: const Text('网页 / 百科出题'),
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 32),
          child: PageContainer(
            maxWidth: 880,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const InfoBanner(
                  message:
                      '适合从科普、百科、政府公开信息等页面生成常识题。'
                      '生成题会标记为 AI 原创模拟题，不是真题；'
                      '请确认页面允许你用于个人学习，并核对题目的真实性。',
                  icon: Icons.travel_explore_rounded,
                  color: AppColors.goldDeep,
                ),
                const SizedBox(height: 18),
                ...content,
                if (_article == null && _results.isEmpty) ...[
                  const SizedBox(height: 22),
                  EmptyState(
                    icon: Icons.auto_stories_outlined,
                    title: '从一篇文章开始',
                    message: '先搜索一个常识主题，或者直接把百科/科普文章链接粘贴进来。',
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchResultCard extends StatelessWidget {
  const _SearchResultCard({
    required this.result,
    required this.enabled,
    required this.onTap,
  });

  final WebSearchResult result;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SurfaceCard(
      onTap: enabled ? onTap : null,
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SoftIcon(icon: Icons.language_rounded, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  result.title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  result.site,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.secondary,
                  ),
                ),
                if (result.snippet.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    result.snippet,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.52),
                      height: 1.6,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 6),
          Icon(
            Icons.chevron_right_rounded,
            size: 19,
            color: scheme.onSurface.withValues(alpha: 0.3),
          ),
        ],
      ),
    );
  }
}

class _ArticleCard extends StatelessWidget {
  const _ArticleCard({
    required this.article,
    required this.count,
    required this.generating,
    required this.enabled,
    required this.onCountChanged,
    required this.onGenerate,
    required this.onReset,
  });

  final WebArticle article;
  final int count;
  final bool generating;
  final bool enabled;
  final ValueChanged<int> onCountChanged;
  final VoidCallback onGenerate;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SoftIcon(icon: Icons.article_rounded, size: 42),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      article.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${article.site} · ${article.characterCount} 字'
                      '${article.truncated ? ' · 已截断' : ''}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.45),
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: enabled ? onReset : null,
                child: const Text('换一篇'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            constraints: const BoxConstraints(maxHeight: 150),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.32),
              borderRadius: BorderRadius.circular(12),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                article.text.length > 1400
                    ? '${article.text.substring(0, 1400)}\n…'
                    : article.text,
                style: theme.textTheme.bodySmall?.copyWith(height: 1.65),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '生成题量',
            style: theme.textTheme.labelMedium?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.55),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final value in const [3, 5, 8, 10])
                ChoiceChip(
                  label: Text('$value 道'),
                  selected: count == value,
                  onSelected: enabled ? (_) => onCountChanged(value) : null,
                ),
            ],
          ),
          const SizedBox(height: 16),
          const InfoBanner(
            message:
                'AI 会依据文章事实原创选择题，并写入文章来源。'
                '文章过短或事实不足时会少出题；导入前请逐题核对。',
            icon: Icons.auto_awesome_rounded,
            color: AppColors.goldDeep,
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: enabled ? onGenerate : null,
            icon: generating
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.auto_awesome_rounded, size: 18),
            label: Text(generating ? 'AI 正在出题…' : '用这篇文章生成 $count 道题'),
          ),
        ],
      ),
    );
  }
}

class _ProgressCard extends StatelessWidget {
  const _ProgressCard({
    required this.label,
    required this.searching,
    required this.loading,
    required this.generating,
  });

  final String label;
  final bool searching;
  final bool loading;
  final bool generating;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            minHeight: 4,
            color: generating ? AppColors.goldDeep : scheme.primary,
          ),
        ],
      ),
    );
  }
}
