import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/utils.dart';
import '../core/widgets.dart';
import '../data/models.dart';
import '../providers.dart';
import 'ai_settings_page.dart';
import 'practice_flow.dart';
import 'question_widgets.dart';

class PracticeResultPage extends ConsumerStatefulWidget {
  const PracticeResultPage({
    super.key,
    required this.state,
    required this.questions,
  });

  final PracticeState state;
  final List<Question> questions;

  @override
  ConsumerState<PracticeResultPage> createState() => _PracticeResultPageState();
}

class _PracticeResultPageState extends ConsumerState<PracticeResultPage> {
  late Map<String, Question> _questionById;
  bool _aiBusy = false;
  int _aiDone = 0;
  int _aiTotal = 0;

  PracticeState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _questionById = {
      for (final question in widget.questions) question.id: question,
    };
  }

  List<Question> get _baseQuestions => [
    for (final id in state.config.questionIds)
      if (_questionById[id] != null) _questionById[id]!,
  ];

  List<Question> get _wrongQuestions => [
    for (final question in _baseQuestions)
      if (state.firstAnswers[question.id] != null &&
          state.firstAnswers[question.id]!.isCorrect == false)
        question,
  ];

  int get _answeredCount => _baseQuestions
      .where((question) => state.firstAnswers.containsKey(question.id))
      .length;

  int get _correctCount => _baseQuestions
      .where((question) => state.firstAnswers[question.id]?.isCorrect == true)
      .length;

  int get _unansweredCount => _baseQuestions.length - _answeredCount;

  double get _accuracy =>
      _answeredCount == 0 ? 0 : _correctCount / _answeredCount;

  int get _elapsedMs {
    if (state.config.isTimed) {
      final end = state.completedAt ?? DateTime.now();
      return end.difference(state.startedAt).inMilliseconds;
    }
    return state.elapsedByQuestion.values.fold<int>(0, (a, b) => a + b);
  }

  List<Question> get _missingExplanation => [
    for (final question in _baseQuestions)
      if (!question.hasExplanation) question,
  ];

  Future<void> _startWrongReview() async {
    final ids = _wrongQuestions.map((question) => question.id).toList();
    if (ids.isEmpty) return;
    final config = PracticeConfig(
      title: '错题滚动复习',
      mode: PracticeMode.review,
      sourceType: 'review',
      questionIds: ids,
    );
    await launchPractice(context, ref, config, replaceCurrent: true);
  }

  void _goHome() {
    refreshStudyData(ref);
    Navigator.of(context).popUntil((route) => route.isFirst);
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
        content: const Text('配置接口和 API Key 后，才能批量补全缺失解析。'),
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

  Future<void> _batchExplain() async {
    if (_aiBusy) return;
    final missing = _missingExplanation;
    if (missing.isEmpty) return;
    if (!await _ensureAiReady()) return;
    final repo = ref.read(aiConfigRepositoryProvider);
    final config = await repo.loadConfig();
    final key = await repo.loadApiKey();
    if (config.isConfigured == false || key == null || key.isEmpty) return;
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('批量补全解析'),
        content: Text(
          '本卷还有 ${missing.length} 道题缺少解析，将逐题调用你配置的 AI 接口。'
          '这会消耗相应模型额度，生成结果会标记为 AI 解析。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('开始补全'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _aiBusy = true;
      _aiDone = 0;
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
        final updated = question.copyWith(
          explanation: explanation.formattedText,
          explanationSource: 'ai',
          updatedAt: DateTime.now(),
        );
        _questionById[question.id] = updated;
      } catch (_) {
        failed++;
      }
      if (mounted) {
        setState(() => _aiDone++);
      }
    }
    refreshStudyData(ref);
    if (mounted) {
      setState(() => _aiBusy = false);
      showAppSnack(
        context,
        failed == 0
            ? '已补全 ${missing.length} 道题的 AI 解析，请核对后使用。'
            : '已处理 ${missing.length - failed} 道，$failed 道失败，可稍后重试。',
        error: failed > 0,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final headline = _accuracy >= 0.85
        ? '手感很稳，继续保持'
        : (_accuracy >= 0.6 ? '基础不错，错题再滚一轮' : '把错题吃透，比多刷一套更值');
    final wrong = _wrongQuestions;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: IconButton(
          onPressed: _goHome,
          icon: const Icon(Icons.close_rounded),
        ),
        title: const Text('练习结果'),
        actions: [
          TextButton(onPressed: _goHome, child: const Text('回到首页')),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 36),
          child: PageContainer(
            maxWidth: 900,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ResultHero(
                  accuracy: _accuracy,
                  headline: headline,
                  correct: _correctCount,
                  answered: _answeredCount,
                  total: _baseQuestions.length,
                  wrongCount: wrong.length,
                  unanswered: _unansweredCount,
                  elapsedMs: _elapsedMs,
                  mode: state.config.mode,
                  diagnostic: state.config.purpose == SessionPurpose.diagnostic,
                  targetExam:
                      ref
                          .watch(settingsControllerProvider)
                          .valueOrNull
                          ?.targetExam ??
                      '公考',
                ),
                if (state.config.purpose == SessionPurpose.diagnostic) ...[
                  const SizedBox(height: 16),
                  const InfoBanner(
                    message: '摸底结果已写入学习画像。首页和学习路径会根据各模块正确率，优先安排薄弱知识点与限时训练。',
                    icon: Icons.route_rounded,
                  ),
                ],
                const SizedBox(height: 22),
                _ModuleBreakdown(
                  questions: _baseQuestions,
                  answers: state.firstAnswers,
                  catalog: ref.watch(contentCatalogProvider),
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    Expanded(
                      child: SectionTitle(
                        title: '错题回炉',
                        subtitle: wrong.isEmpty
                            ? '这一轮没有错题'
                            : '${wrong.length} 道题已进入今日错题复习队列',
                      ),
                    ),
                    if (_missingExplanation.isNotEmpty)
                      TextButton.icon(
                        onPressed: _aiBusy ? null : _batchExplain,
                        icon: _aiBusy
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.auto_awesome_rounded, size: 17),
                        label: Text(
                          _aiBusy
                              ? 'AI 处理 $_aiDone/$_aiTotal'
                              : '补全缺失解析（${_missingExplanation.length}）',
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (wrong.isEmpty)
                  SurfaceCard(
                    padding: const EdgeInsets.all(22),
                    child: Row(
                      children: [
                        const SoftIcon(
                          icon: Icons.verified_rounded,
                          color: AppColors.success,
                          size: 46,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '本轮没有新增错题',
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '可以继续按学习路径推进，或做一组计时训练巩固手感。',
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: scheme.onSurface.withValues(
                                        alpha: 0.55,
                                      ),
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Column(
                    children: [
                      for (var i = 0; i < wrong.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _WrongQuestionCard(
                            index: i + 1,
                            question: wrong[i],
                            answer: state.firstAnswers[wrong[i].id],
                            moduleName:
                                ref
                                    .watch(contentCatalogProvider)
                                    .moduleById(wrong[i].moduleId)
                                    ?.name ??
                                wrong[i].moduleId,
                            onQuestionUpdated: (updated) {
                              setState(() {
                                _questionById[updated.id] = updated;
                              });
                            },
                          ),
                        ),
                    ],
                  ),
                const SizedBox(height: 22),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final narrow = constraints.maxWidth < 560;
                    final reviewButton = FilledButton.icon(
                      onPressed: wrong.isEmpty ? null : _startWrongReview,
                      icon: const Icon(Icons.replay_rounded, size: 19),
                      label: const Text('马上滚动复习错题'),
                    );
                    final homeButton = OutlinedButton.icon(
                      onPressed: _goHome,
                      icon: const Icon(Icons.home_outlined, size: 19),
                      label: const Text('回到首页'),
                    );
                    if (narrow) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          reviewButton,
                          const SizedBox(height: 10),
                          homeButton,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: reviewButton),
                        const SizedBox(width: 12),
                        Expanded(child: homeButton),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                Text(
                  '本轮结果已保存到本机。错题会在后续 1、3、7、14、30 天的复习节点再次出现。',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.4),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ResultHero extends StatelessWidget {
  const _ResultHero({
    required this.accuracy,
    required this.headline,
    required this.correct,
    required this.answered,
    required this.total,
    required this.wrongCount,
    required this.unanswered,
    required this.elapsedMs,
    required this.mode,
    required this.diagnostic,
    required this.targetExam,
  });

  final double accuracy;
  final String headline;
  final int correct;
  final int answered;
  final int total;
  final int wrongCount;
  final int unanswered;
  final int elapsedMs;
  final PracticeMode mode;
  final bool diagnostic;
  final String targetExam;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final heroText = isDark ? AppColors.inkDeep : Colors.white;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? [const Color(0xFFD9C3F2), const Color(0xFFB18BD8)]
              : [AppColors.inkDeep, const Color(0xFF4F316B)],
        ),
        borderRadius: BorderRadius.circular(26),
        boxShadow: [
          BoxShadow(
            color: AppColors.inkDeep.withValues(alpha: isDark ? 0.15 : 0.18),
            blurRadius: 26,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -40,
            top: -50,
            child: Container(
              width: 220,
              height: 220,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: heroText.withValues(alpha: 0.1),
                  width: 24,
                ),
              ),
            ),
          ),
          Positioned(
            right: 24,
            bottom: -30,
            child: Icon(
              Icons.auto_stories_rounded,
              size: 120,
              color: heroText.withValues(alpha: 0.06),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(24),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                MasteryRing(
                  value: accuracy,
                  color: isDark ? AppColors.inkDeep : AppColors.goldBright,
                  size: 112,
                  strokeWidth: 9,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        formatPercent(accuracy),
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(
                              color: heroText,
                              fontWeight: FontWeight.w800,
                              height: 1,
                            ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '正确率',
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: heroText.withValues(alpha: 0.65)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        diagnostic ? '摸底测评完成' : '${mode.label}完成',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: heroText.withValues(alpha: 0.6),
                          letterSpacing: 2,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        headline,
                        style: Theme.of(context).textTheme.headlineSmall
                            ?.copyWith(
                              color: heroText,
                              fontWeight: FontWeight.w800,
                              height: 1.35,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        diagnostic
                            ? '目标：$targetExam · 结果已用于生成学习路径'
                            : '本卷 $total 题 · 已答 $answered 题',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: heroText.withValues(alpha: 0.65)),
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _heroPill(context, '答对 $correct', heroText),
                          _heroPill(context, '错题 $wrongCount', heroText),
                          if (unanswered > 0)
                            _heroPill(context, '未答 $unanswered', heroText),
                          _heroPill(
                            context,
                            '用时 ${formatStudyDuration(elapsedMs)}',
                            heroText,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _heroPill(BuildContext context, String label, Color textColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: textColor.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: textColor.withValues(alpha: 0.16)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: textColor.withValues(alpha: 0.8),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _ModuleBreakdown extends StatelessWidget {
  const _ModuleBreakdown({
    required this.questions,
    required this.answers,
    required this.catalog,
  });

  final List<Question> questions;
  final Map<String, AnswerState> answers;
  final ContentCatalog catalog;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final groups = <String, List<bool>>{};
    for (final question in questions) {
      final answer = answers[question.id];
      if (answer == null) continue;
      groups.putIfAbsent(question.moduleId, () => []).add(answer.isCorrect);
    }
    if (groups.isEmpty) return const SizedBox.shrink();
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionTitle(title: '模块表现', subtitle: '看清强项与短板，下一组练习更有方向'),
          const SizedBox(height: 16),
          for (final module in catalog.modules)
            if (groups[module.id] != null) ...[
              _ModuleRow(
                name: module.name,
                color: AppColors.parseHex(module.color),
                correct: groups[module.id]!.where((v) => v).length,
                total: groups[module.id]!.length,
              ),
              const SizedBox(height: 14),
            ],
          if (groups.keys.any(
            (id) => catalog.modules.every((module) => module.id != id),
          ))
            Text(
              '部分导入题目使用了自定义模块，未在上方显示。',
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: scheme.onSurface.withValues(alpha: 0.4)),
            ),
        ],
      ),
    );
  }
}

class _ModuleRow extends StatelessWidget {
  const _ModuleRow({
    required this.name,
    required this.color,
    required this.correct,
    required this.total,
  });

  final String name;
  final Color color;
  final int correct;
  final int total;

  @override
  Widget build(BuildContext context) {
    final ratio = total == 0 ? 0.0 : correct / total;
    return Column(
      children: [
        Row(
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                name,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            Text(
              '$correct/$total · ${formatPercent(ratio)}',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurface
                    .withValues(alpha: 0.5),
              ),
            ),
          ],
        ),
        const SizedBox(height: 7),
        ThinProgressBar(value: ratio, color: color, height: 6),
      ],
    );
  }
}

class _WrongQuestionCard extends StatelessWidget {
  const _WrongQuestionCard({
    required this.index,
    required this.question,
    required this.answer,
    required this.moduleName,
    required this.onQuestionUpdated,
  });

  final int index;
  final Question question;
  final AnswerState? answer;
  final String moduleName;
  final ValueChanged<Question> onQuestionUpdated;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = answer?.selected ?? '';
    final isCorrect = answer?.isCorrect ?? false;
    return SurfaceCard(
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.transparent,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 4,
            ),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            leading: Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: scheme.error.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$index',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: scheme.error,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            title: Text(
              question.stem,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(fontWeight: FontWeight.w600, height: 1.5),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                spacing: 7,
                runSpacing: 5,
                children: [
                  Text(
                    moduleName,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.45),
                    ),
                  ),
                  Text(
                    selected.isEmpty
                        ? '未作答'
                        : '你的答案 ${normalizeAnswer(selected)} · 正确 ${normalizeAnswer(question.answer)}',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: selected.isEmpty
                          ? scheme.onSurface.withValues(alpha: 0.45)
                          : scheme.error,
                    ),
                  ),
                ],
              ),
            ),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (question.material != null &&
                        question.material!.trim().isNotEmpty) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest.withValues(
                            alpha: 0.45,
                          ),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          question.material!,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(height: 1.65),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    Text(
                      question.stem,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(height: 1.7),
                    ),
                    const SizedBox(height: 14),
                    for (final option in question.options)
                      AnswerOptionTile(
                        label: option.key,
                        text: option.text,
                        state:
                            normalizeAnswer(question.answer)
                                .contains(option.key)
                            ? OptionVisualState.correct
                            : (normalizeAnswer(selected).contains(option.key)
                                  ? OptionVisualState.wrong
                                  : OptionVisualState.muted),
                      ),
                    const SizedBox(height: 4),
                    ExplanationPanel(
                      question: question,
                      selectedAnswer: selected,
                      isCorrect: isCorrect,
                      onUpdated: onQuestionUpdated,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
