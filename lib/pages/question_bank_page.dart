import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/utils.dart';
import '../core/widgets.dart';
import '../data/ai_service.dart';
import '../domain/analytics.dart';
import '../data/models.dart';
import '../providers.dart';
import 'ai_settings_page.dart';
import 'import_page.dart';
import 'practice_flow.dart';
import 'question_widgets.dart';

class QuestionBankPage extends ConsumerStatefulWidget {
  const QuestionBankPage({super.key});

  @override
  ConsumerState<QuestionBankPage> createState() => _QuestionBankPageState();
}

class _QuestionBankPageState extends ConsumerState<QuestionBankPage> {
  final _searchController = TextEditingController();
  int _tab = 0;
  String? _moduleId;
  bool _missingOnly = false;
  int _visibleCount = 40;
  bool _aiBusy = false;
  int _aiProgress = 0;
  int _aiTotal = 0;
  String? _busyPaperId;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      if (mounted) {
        setState(() => _visibleCount = 40);
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openImport() async {
    await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => const ImportPage()));
    refreshStudyData(ref);
  }

  Future<void> _startPaper(Paper paper) async {
    if (_busyPaperId != null) return;
    setState(() => _busyPaperId = paper.id);
    try {
      final config = await ref.read(practiceBuilderProvider).fromPaper(paper);
      if (!mounted) return;
      await launchPractice(context, ref, config);
    } catch (error) {
      if (mounted) showAppSnack(context, '$error', error: true);
    } finally {
      if (mounted) setState(() => _busyPaperId = null);
    }
  }

  Future<bool> _ensureAiReady() async {
    final repo = ref.read(aiConfigRepositoryProvider);
    final config = await repo.loadConfig();
    final key = await repo.loadApiKey();
    if (config.isConfigured && key != null && key.trim().isNotEmpty) {
      return true;
    }
    if (!mounted) return false;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('还没有可用的 AI 配置'),
        content: const Text(
          '配置 OpenAI 兼容接口后，可以批量补全缺少解析的题目。'
          'API Key 只保存在系统安全存储中。',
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
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const AiSettingsPage()));
    }
    return false;
  }

  Future<void> _batchAi(List<Question> allQuestions) async {
    if (_aiBusy) return;
    final missing = allQuestions
        .where((question) => !question.hasExplanation)
        .take(20)
        .toList();
    if (missing.isEmpty) {
      showAppSnack(context, '当前题库没有缺少解析的题目。');
      return;
    }
    if (!await _ensureAiReady()) return;
    final repo = ref.read(aiConfigRepositoryProvider);
    final config = await repo.loadConfig();
    final key = await repo.loadApiKey();
    if (!config.isConfigured || key == null || key.isEmpty) return;
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('批量补全解析'),
        content: Text(
          '将按题库顺序处理 ${missing.length} 道缺少解析的题目'
          '（单次最多 20 道），逐题调用你配置的 AI 接口。'
          '这会消耗模型额度，生成后可在题目详情中核对。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('开始'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _aiBusy = true;
      _aiProgress = 0;
      _aiTotal = missing.length;
    });
    var failed = 0;
    final catalog = ref.read(contentCatalogProvider);
    for (final question in missing) {
      try {
        final kp = catalog.knowledgePointById(question.knowledgePointId);
        final module = catalog.moduleById(question.moduleId);
        final explanation = await ref
            .read(aiServiceProvider)
            .generateExplanation(
              config: config,
              apiKey: key,
              question: question,
              moduleName: module?.name,
              knowledgePointName: kp?.name,
            );
        await ref
            .read(questionRepositoryProvider)
            .updateExplanation(
              question.id,
              explanation.formattedText,
              source: 'ai',
            );
      } on AiServiceException catch (error) {
        failed++;
        if (!mounted) return;
        showAppSnack(context, error.message, error: true);
      } catch (_) {
        failed++;
      }
      if (mounted) setState(() => _aiProgress++);
    }
    refreshStudyData(ref);
    if (mounted) {
      setState(() => _aiBusy = false);
      showAppSnack(
        context,
        failed == 0
            ? '已完成 ${missing.length} 道题的 AI 解析。'
            : '完成 ${missing.length - failed} 道，$failed 道失败。',
        error: failed > 0,
      );
    }
  }

  void _openQuestion(Question question) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => QuestionDetailSheet(question: question),
    ).then((_) => refreshStudyData(ref));
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(analyticsProvider);
    return SafeArea(
      bottom: false,
      child: async.when(
        loading: () => const LoadingBlock(label: '正在读取题库…'),
        error: (error, stackTrace) => Center(
          child: ErrorBlock(
            message: error.toString(),
            onRetry: () => ref.invalidate(analyticsProvider),
          ),
        ),
        data: (data) {
          final filtered = data.questions.where((question) {
            if (_moduleId != null && question.moduleId != _moduleId) {
              return false;
            }
            if (_missingOnly && question.hasExplanation) return false;
            final keyword = _searchController.text.trim().toLowerCase();
            if (keyword.isNotEmpty) {
              final haystack =
                  '${question.stem} ${question.material ?? ''} ${question.source ?? ''}'
                      .toLowerCase();
              if (!haystack.contains(keyword)) return false;
            }
            return true;
          }).toList();
          final missingCount = data.questions
              .where((question) => !question.hasExplanation)
              .length;
          return SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 30),
            child: PageContainer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppPageHeader(
                    eyebrow: 'Question Bank',
                    title: '题库',
                    subtitle:
                        '${data.totalQuestions} 道题 · $missingCount 道缺解析 · 支持真题与知识点混排',
                    compact: true,
                    actions: [
                      Tooltip(
                        message: '补充题库（Ctrl+I）',
                        child: OutlinedButton.icon(
                          onPressed: _openImport,
                          icon: const Icon(Icons.upload_file_rounded, size: 18),
                          label: const Text('补充题库'),
                        ),
                      ),
                      if (missingCount > 0)
                        OutlinedButton.icon(
                          onPressed: _aiBusy
                              ? null
                              : () => _batchAi(data.questions),
                          icon: const Icon(
                            Icons.auto_awesome_rounded,
                            size: 18,
                          ),
                          label: Text(_aiBusy ? 'AI 处理中' : 'AI 补全'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(
                          value: 0,
                          icon: Icon(Icons.list_alt_rounded, size: 18),
                          label: Text('题目'),
                        ),
                        ButtonSegment(
                          value: 1,
                          icon: Icon(Icons.description_outlined, size: 18),
                          label: Text('试卷'),
                        ),
                      ],
                      selected: {_tab},
                      showSelectedIcon: false,
                      onSelectionChanged: (values) =>
                          setState(() => _tab = values.first),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_aiBusy) ...[
                    _AiProgressCard(done: _aiProgress, total: _aiTotal),
                    const SizedBox(height: 14),
                  ],
                  if (_tab == 0)
                    _buildQuestionLibrary(context, data, filtered)
                  else
                    _buildPapers(context),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildQuestionLibrary(
    BuildContext context,
    AnalyticsSnapshot data,
    List<Question> filtered,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final catalog = ref.watch(contentCatalogProvider);
    final displayed = filtered.take(_visibleCount).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _searchController,
          decoration: InputDecoration(
            hintText: '搜索题干、材料或来源',
            prefixIcon: const Icon(Icons.search_rounded, size: 20),
            suffixIcon: _searchController.text.isEmpty
                ? null
                : IconButton(
                    onPressed: _searchController.clear,
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
          ),
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ChoiceChip(
                label: const Text('全部模块'),
                selected: _moduleId == null,
                onSelected: (_) => setState(() {
                  _moduleId = null;
                  _visibleCount = 40;
                }),
              ),
              const SizedBox(width: 7),
              for (final module in catalog.modules) ...[
                ChoiceChip(
                  label: Text(module.shortName),
                  selected: _moduleId == module.id,
                  onSelected: (_) => setState(() {
                    _moduleId = module.id;
                    _visibleCount = 40;
                  }),
                ),
                const SizedBox(width: 7),
              ],
              FilterChip(
                label: const Text('只看缺解析'),
                selected: _missingOnly,
                onSelected: (value) => setState(() => _missingOnly = value),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Text(
              '显示 ${displayed.length} / 共 ${filtered.length} 道',
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: scheme.onSurface.withValues(alpha: 0.45)),
            ),
            const Spacer(),
            if (filtered.isNotEmpty)
              Text(
                '按题库顺序',
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: scheme.onSurface.withValues(alpha: 0.32)),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (filtered.isEmpty)
          EmptyState(
            icon: Icons.search_off_rounded,
            title: '没有匹配的题目',
            message: _missingOnly
                ? '当前筛选下没有缺少解析的题目，可以关闭“只看缺解析”。'
                : '换一个关键词或模块试试。',
            action: OutlinedButton(
              onPressed: () {
                _searchController.clear();
                setState(() {
                  _moduleId = null;
                  _missingOnly = false;
                  _visibleCount = 40;
                });
              },
              child: const Text('清除筛选'),
            ),
          )
        else
          for (final question in displayed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _QuestionLibraryCard(
                question: question,
                moduleName:
                    catalog.moduleById(question.moduleId)?.name ??
                    question.moduleId,
                pointName:
                    catalog
                        .knowledgePointById(question.knowledgePointId)
                        ?.name ??
                    question.knowledgePointId,
                attempts: data.questionStats[question.id]?.attempts ?? 0,
                onTap: () => _openQuestion(question),
              ),
            ),
        if (displayed.length < filtered.length)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: OutlinedButton.icon(
              onPressed: () => setState(
                () => _visibleCount = (_visibleCount + 40).clamp(
                  40,
                  filtered.length,
                ),
              ),
              icon: const Icon(Icons.expand_more_rounded, size: 18),
              label: Text(
                '再加载 40 道（还剩 ${filtered.length - displayed.length} 道）',
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPapers(BuildContext context) {
    final async = ref.watch(papersProvider);
    return async.when(
      loading: () => const LoadingBlock(label: '正在读取试卷…'),
      error: (error, stackTrace) => ErrorBlock(
        message: error.toString(),
        onRetry: () => ref.invalidate(papersProvider),
      ),
      data: (papers) {
        if (papers.isEmpty) {
          return EmptyState(
            icon: Icons.description_outlined,
            title: '还没有套卷',
            message: '在导入题库时填写“试卷名称”和“试卷时长”，即可自动生成套卷。',
            action: OutlinedButton.icon(
              onPressed: _openImport,
              icon: const Icon(Icons.upload_file_rounded, size: 18),
              label: const Text('去导入'),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SectionTitle(
              title: '真题 / 示范卷',
              subtitle: '交卷后统一查看解析，错题自动进入滚动复习',
            ),
            const SizedBox(height: 12),
            for (final paper in papers)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _PaperCard(
                  paper: paper,
                  busy: _busyPaperId == paper.id,
                  enabled: _busyPaperId == null,
                  onStart: () => _startPaper(paper),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _AiProgressCard extends StatelessWidget {
  const _AiProgressCard({required this.done, required this.total});
  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    return SurfaceCard(
      padding: const EdgeInsets.all(16),
      color: AppColors.goldDeep.withValues(alpha: 0.07),
      borderColor: AppColors.goldDeep.withValues(alpha: 0.2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.auto_awesome_rounded,
                size: 18,
                color: AppColors.goldDeep,
              ),
              const SizedBox(width: 8),
              Text(
                'AI 正在补全解析 $done/$total',
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ThinProgressBar(
            value: total == 0 ? 0 : done / total,
            color: AppColors.goldDeep,
          ),
        ],
      ),
    );
  }
}

class _QuestionLibraryCard extends StatelessWidget {
  const _QuestionLibraryCard({
    required this.question,
    required this.moduleName,
    required this.pointName,
    required this.attempts,
    required this.onTap,
  });

  final Question question;
  final String moduleName;
  final String pointName;
  final int attempts;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = AppColors.moduleColor(question.moduleId);
    return SurfaceCard(
      onTap: onTap,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ModuleBadge(label: moduleName, color: color),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  pointName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.42),
                  ),
                ),
              ),
              if (!question.hasExplanation)
                const AppPill(
                  label: '缺解析',
                  color: AppColors.cinnabar,
                  dense: true,
                )
              else if (question.isAiExplanation)
                const AppPill(
                  label: 'AI 解析',
                  color: AppColors.goldDeep,
                  dense: true,
                  outlined: true,
                ),
            ],
          ),
          const SizedBox(height: 11),
          Text(
            question.stem,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              height: 1.65,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(
                Icons.sell_outlined,
                size: 13,
                color: scheme.onSurface.withValues(alpha: 0.32),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  question.source ?? '未标注来源',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.4),
                  ),
                ),
              ),
              if (attempts > 0)
                Text(
                  '练过 $attempts 次',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.38),
                  ),
                ),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: 17,
                color: scheme.onSurface.withValues(alpha: 0.25),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PaperCard extends StatelessWidget {
  const _PaperCard({
    required this.paper,
    required this.busy,
    required this.enabled,
    required this.onStart,
  });

  final Paper paper;
  final bool busy;
  final bool enabled;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SoftIcon(
                icon: Icons.description_rounded,
                color: scheme.primary,
                size: 42,
                radius: 12,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      paper.title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        if (paper.year != null) '${paper.year}',
                        if (paper.region != null) paper.region!,
                        paper.examType,
                        '${paper.questionIds.length} 题',
                        '${paper.durationMinutes} 分钟',
                      ].join(' · '),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.43),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (paper.description.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              paper.description,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurface.withValues(alpha: 0.55),
                height: 1.65,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              if (paper.id.startsWith('sample-'))
                const AppPill(
                  label: '示范卷',
                  color: AppColors.goldDeep,
                  dense: true,
                  outlined: true,
                ),
              const Spacer(),
              FilledButton.icon(
                onPressed: enabled && !busy ? onStart : null,
                icon: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('开始计时训练'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
