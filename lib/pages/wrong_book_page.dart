import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/utils.dart';
import '../core/widgets.dart';
import '../data/models.dart';
import '../domain/analytics.dart';
import '../domain/review_scheduler.dart';
import '../providers.dart';
import 'practice_flow.dart';
import 'question_widgets.dart';

class WrongBookPage extends ConsumerStatefulWidget {
  const WrongBookPage({super.key});

  @override
  ConsumerState<WrongBookPage> createState() => _WrongBookPageState();
}

class _WrongBookPageState extends ConsumerState<WrongBookPage> {
  int _tab = 0;
  bool _starting = false;

  Future<void> _startReview() async {
    if (_starting) return;
    setState(() => _starting = true);
    try {
      final config = await ref.read(practiceBuilderProvider).dueReview();
      if (!mounted) return;
      await launchPractice(context, ref, config);
    } catch (error) {
      if (mounted) showAppSnack(context, '$error', error: true);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  void _openQuestion(AnalyticsSnapshot data, ReviewEntry entry) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => QuestionDetailSheet(question: entry.question),
    ).then((_) => refreshStudyData(ref));
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(analyticsProvider);
    return SafeArea(
      bottom: false,
      child: async.when(
        loading: () => const LoadingBlock(label: '正在整理错题本…'),
        error: (error, stackTrace) => Center(
          child: ErrorBlock(
            message: error.toString(),
            onRetry: () => ref.invalidate(analyticsProvider),
          ),
        ),
        data: (data) {
          final due = data.dueReviews();
          final learning = data.learningReviews;
          final mastered = data.masteredReviews;
          final list = switch (_tab) {
            0 => due,
            1 => learning,
            _ => mastered,
          };
          return SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 30),
            child: PageContainer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppPageHeader(
                    eyebrow: 'Rolling Review',
                    title: '错题本',
                    subtitle: '${data.wrongBookCount} 道仍在复习周期 · 完成间隔复习后才算真正掌握',
                    compact: true,
                  ),
                  const SizedBox(height: 18),
                  _ReviewHero(
                    dueCount: due.length,
                    learningCount: learning.length,
                    masteredCount: mastered.length,
                    starting: _starting,
                    onStart: due.isEmpty ? null : _startReview,
                  ),
                  const SizedBox(height: 18),
                  SegmentedButton<int>(
                    segments: [
                      ButtonSegment(value: 0, label: const Text('待复习')),
                      ButtonSegment(value: 1, label: const Text('学习中')),
                      ButtonSegment(value: 2, label: const Text('已掌握')),
                    ],
                    selected: {_tab},
                    showSelectedIcon: false,
                    onSelectionChanged: (value) =>
                        setState(() => _tab = value.first),
                  ),
                  const SizedBox(height: 14),
                  if (list.isEmpty)
                    EmptyState(
                      icon: _tab == 0
                          ? Icons.task_alt_rounded
                          : Icons.inbox_outlined,
                      title: _tab == 0
                          ? '当前没有到期错题'
                          : (_tab == 1 ? '暂无学习中的错题' : '还没有已掌握的错题'),
                      message: _tab == 0
                          ? '错题会按 1、3、7、14、30 天的间隔出现。答对当前节点后会进入下一轮。'
                          : '继续刷题和复习，这里会自动积累记录。',
                      action: _tab == 0
                          ? OutlinedButton.icon(
                              onPressed: () =>
                                  ref.read(mainTabProvider.notifier).state = 0,
                              icon: const Icon(Icons.home_outlined, size: 18),
                              label: const Text('回到首页练习'),
                            )
                          : null,
                    )
                  else
                    for (var i = 0; i < list.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _ReviewCard(
                          index: i + 1,
                          entry: list[i],
                          catalog: ref.watch(contentCatalogProvider),
                          onTap: () => _openQuestion(data, list[i]),
                        ),
                      ),
                  const SizedBox(height: 16),
                  const InfoBanner(
                    message:
                        '滚动机制：本轮答错后会马上在末尾再出现；跨练习的自动复习从第二天开始，'
                        '之后按 1 → 3 → 7 → 14 → 30 天推进。再次答错会从第二天重新开始，'
                        '系统不鼓励一次性刷完就丢。',
                    icon: Icons.loop_rounded,
                    color: AppColors.cinnabar,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ReviewHero extends StatelessWidget {
  const _ReviewHero({
    required this.dueCount,
    required this.learningCount,
    required this.masteredCount,
    required this.starting,
    required this.onStart,
  });

  final int dueCount;
  final int learningCount;
  final int masteredCount;
  final bool starting;
  final VoidCallback? onStart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final total = dueCount + learningCount + masteredCount;
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.inkDeep,
            const Color(0xFF57346A),
            const Color(0xFF8B5A68),
          ],
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: AppColors.inkDeep.withValues(alpha: 0.2),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '今天需要再看一遍的错题',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.65),
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  dueCount == 0 ? '清空啦' : '$dueCount 道',
                  style: theme.textTheme.displaySmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    height: 1,
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  dueCount == 0 ? '今天没有到期错题，保持节奏。' : '先处理到期项，再继续新题；记忆窗口比数量更重要。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.72),
                    height: 1.6,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: starting ? null : onStart,
                  icon: starting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.replay_rounded, size: 18),
                  label: const Text('开始滚动复习'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: AppColors.inkDeep,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            children: [
              _CountBubble(value: total, label: '错题总数', scheme: scheme),
              const SizedBox(height: 9),
              _CountBubble(value: masteredCount, label: '已掌握', scheme: scheme),
            ],
          ),
        ],
      ),
    );
  }
}

class _CountBubble extends StatelessWidget {
  const _CountBubble({
    required this.value,
    required this.label,
    required this.scheme,
  });

  final int value;
  final String label;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 74,
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
      ),
      child: Column(
        children: [
          Text(
            '$value',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              height: 1,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Colors.white.withValues(alpha: 0.62),
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({
    required this.index,
    required this.entry,
    required this.catalog,
    required this.onTap,
  });

  final int index;
  final ReviewEntry entry;
  final ContentCatalog catalog;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final item = entry.item;
    final question = entry.question;
    final module = catalog.moduleById(question.moduleId);
    final point = catalog.knowledgePointById(question.knowledgePointId);
    final accent = AppColors.moduleColor(question.moduleId);
    final due = item.isDue();
    final progress = ReviewScheduler.masteryProgress(item);
    return SurfaceCard(
      onTap: onTap,
      padding: const EdgeInsets.all(15),
      color: due ? AppColors.cinnabar.withValues(alpha: 0.035) : null,
      borderColor: due
          ? AppColors.cinnabar.withValues(alpha: 0.18)
          : scheme.outlineVariant,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SoftIcon(
                icon: moduleIcon(module?.icon ?? ''),
                color: accent,
                size: 34,
                radius: 10,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${module?.name ?? question.moduleId} · ${point?.name ?? ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.45),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Text(
                          due
                              ? '现在复习'
                              : '下次 ${formatShortDate(item.nextReviewAt)}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: due
                                ? AppColors.cinnabar
                                : scheme.onSurface.withValues(alpha: 0.4),
                            fontWeight: due ? FontWeight.w700 : FontWeight.w400,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '错 ${item.wrongCount} 次',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurface.withValues(alpha: 0.38),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (item.isMastered)
                const AppPill(
                  label: '已掌握',
                  color: AppColors.success,
                  dense: true,
                )
              else
                AppPill(
                  label: ReviewScheduler.nextReviewLabel(item),
                  color: due ? AppColors.cinnabar : scheme.onSurface,
                  dense: true,
                  outlined: !due,
                ),
            ],
          ),
          const SizedBox(height: 11),
          Text(
            question.stem,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              height: 1.6,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 5,
                    color: item.isMastered ? AppColors.success : accent,
                    backgroundColor: scheme.outlineVariant.withValues(
                      alpha: 0.45,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 9),
              Text(
                '阶段 ${item.stage}/${ReviewScheduler.totalStages()}',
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
