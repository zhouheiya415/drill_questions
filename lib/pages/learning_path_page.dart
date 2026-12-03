import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/utils.dart';
import '../core/widgets.dart';
import '../data/models.dart';
import '../domain/analytics.dart';
import '../providers.dart';
import 'practice_flow.dart';
import 'practice_setup_page.dart';

class LearningPathPage extends ConsumerStatefulWidget {
  const LearningPathPage({super.key});

  @override
  ConsumerState<LearningPathPage> createState() => _LearningPathPageState();
}

class _LearningPathPageState extends ConsumerState<LearningPathPage> {
  String? _selectedModuleId;
  String? _busyKey;

  Future<void> _start({
    required String key,
    required ModuleProgress module,
    KnowledgeProgress? point,
    PracticeMode mode = PracticeMode.fragment,
  }) async {
    if (_busyKey != null) return;
    setState(() => _busyKey = key);
    try {
      final config = await ref
          .read(practiceBuilderProvider)
          .forModule(
            moduleId: module.module.id,
            mode: mode,
            questionCount: 10,
            durationMinutes: mode == PracticeMode.timed ? 15 : null,
            moduleName: module.module.name,
            knowledgePointId: point?.point.id,
            knowledgePointName: point?.point.name,
          );
      if (!mounted) return;
      await launchPractice(context, ref, config);
    } catch (error) {
      if (mounted) showAppSnack(context, '$error', error: true);
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  Future<void> _customSetup(ModuleProgress module) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PracticeSetupPage(
          moduleId: module.module.id,
          initialMode: PracticeMode.fragment,
          lockScope: true,
        ),
      ),
    );
    refreshStudyData(ref);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(analyticsProvider);
    return SafeArea(
      bottom: false,
      child: async.when(
        loading: () => const LoadingBlock(),
        error: (error, stackTrace) => Center(
          child: ErrorBlock(
            message: error.toString(),
            onRetry: () => ref.invalidate(analyticsProvider),
          ),
        ),
        data: (data) {
          final selected = data.moduleProgress.firstWhere(
            (module) => module.module.id == _selectedModuleId,
            orElse: () {
              final withQuestions = data.moduleProgress
                  .where((module) => module.totalQuestions > 0)
                  .toList();
              if (withQuestions.isEmpty) return data.moduleProgress.first;
              withQuestions.sort((a, b) => a.mastery.compareTo(b.mastery));
              return withQuestions.first;
            },
          );
          return SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 30),
            child: PageContainer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppPageHeader(
                    eyebrow: 'Learning Path',
                    title: '学习路径',
                    subtitle:
                        '${data.settings.targetExam} · ${formatTargetCountdown(data.targetDaysLeft)} · 按照掌握度动态推进',
                    compact: true,
                  ),
                  const SizedBox(height: 20),
                  _PhaseTimeline(
                    phases: ref.watch(contentCatalogProvider).phases,
                    currentIndex: data.phaseIndex,
                  ),
                  const SizedBox(height: 16),
                  _OverviewCard(data: data),
                  const SizedBox(height: 24),
                  const SectionTitle(
                    title: '五大模块',
                    subtitle: '点击模块查看知识点路径与专项训练',
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final columns = constraints.maxWidth >= 1050
                          ? 3
                          : (constraints.maxWidth >= 650 ? 2 : 1);
                      return Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          for (final module in data.moduleProgress)
                            SizedBox(
                              width:
                                  (constraints.maxWidth - (columns - 1) * 12) /
                                  columns,
                              child: _ModuleCard(
                                progress: module,
                                selected:
                                    module.module.id == selected.module.id,
                                onTap: () => setState(
                                  () => _selectedModuleId = module.module.id,
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 26),
                  _KnowledgePath(
                    progress: selected,
                    busyKey: _busyKey,
                    onCustomSetup: () => _customSetup(selected),
                    onStartPoint: (point, mode) => _start(
                      key:
                          '${selected.module.id}-${point.point.id}-${mode.name}',
                      module: selected,
                      point: point,
                      mode: mode,
                    ),
                    onStartModule: (mode) => _start(
                      key: '${selected.module.id}-${mode.name}',
                      module: selected,
                      mode: mode,
                    ),
                  ),
                  const SizedBox(height: 16),
                  const InfoBanner(
                    message:
                        '路径不锁内容：你可以随时直接刷任意模块或真题卷。系统只是根据表现，把“现在更值得练什么”放到更前面。',
                    icon: Icons.alt_route_rounded,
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

class _PhaseTimeline extends StatelessWidget {
  const _PhaseTimeline({required this.phases, required this.currentIndex});

  final List<PhaseInfo> phases;
  final int currentIndex;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 680;
        final items = [
          for (var i = 0; i < phases.length; i++)
            _phaseItem(context, i, phases[i], compact),
        ];
        if (compact) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  SizedBox(width: 168, child: items[i]),
                  if (i != items.length - 1) const SizedBox(width: 8),
                ],
              ],
            ),
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              Expanded(child: items[i]),
              if (i != items.length - 1)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 17),
                    child: Container(
                      height: 1,
                      color: i < currentIndex
                          ? scheme.primary.withValues(alpha: 0.4)
                          : scheme.outlineVariant,
                    ),
                  ),
                ),
            ],
          ],
        );
      },
    );
  }

  Widget _phaseItem(
    BuildContext context,
    int index,
    PhaseInfo phase,
    bool compact,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final active = index == currentIndex;
    final done = index < currentIndex;
    final color = active
        ? scheme.primary
        : (done
              ? scheme.primary.withValues(alpha: 0.6)
              : scheme.onSurface.withValues(alpha: 0.3));
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: active
            ? scheme.primary.withValues(alpha: 0.06)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: active
              ? scheme.primary.withValues(alpha: 0.25)
              : Colors.transparent,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: active
                      ? scheme.primary
                      : scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: active ? scheme.primary : scheme.outlineVariant,
                  ),
                ),
                child: done
                    ? Icon(Icons.check_rounded, size: 14, color: scheme.primary)
                    : Text(
                        '${index + 1}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: active
                              ? scheme.onPrimary
                              : scheme.onSurface.withValues(alpha: 0.45),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
              const SizedBox(width: 8),
              Text(
                phase.name,
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: color, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Text(
            phase.subtitle,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: scheme.onSurface.withValues(alpha: active ? 0.58 : 0.38),
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _OverviewCard extends ConsumerWidget {
  const _OverviewCard({required this.data});
  final AnalyticsSnapshot data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final catalog = ref.watch(contentCatalogProvider);
    final phaseIndex = data.phaseIndex.clamp(0, catalog.phases.length - 1);
    final phase = catalog.phases[phaseIndex];
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          MasteryRing(
            value: data.overallMastery,
            color: scheme.primary,
            size: 82,
            strokeWidth: 7,
            child: Text(
              formatPercent(data.overallMastery),
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${phase.name} · ${phase.subtitle}',
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 5),
                Text(
                  phase.description,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.55),
                    height: 1.7,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 16,
                  runSpacing: 6,
                  children: [
                    _textStat(
                      context,
                      '已练知识点',
                      '${data.moduleProgress.expand((module) => module.points).where((point) => point.attempts > 0).length}',
                    ),
                    _textStat(context, '待复习错题', '${data.wrongBookCount}'),
                    _textStat(
                      context,
                      '目标日期',
                      formatShortDate(data.settings.targetDate),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _textStat(BuildContext context, String label, String value) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurface
                .withValues(alpha: 0.4),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          value,
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}

class _ModuleCard extends StatelessWidget {
  const _ModuleCard({
    required this.progress,
    required this.selected,
    required this.onTap,
  });

  final ModuleProgress progress;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = AppColors.parseHex(progress.module.color);
    return SurfaceCard(
      onTap: onTap,
      padding: const EdgeInsets.all(16),
      color: selected ? color.withValues(alpha: 0.055) : null,
      borderColor: selected
          ? color.withValues(alpha: 0.4)
          : scheme.outlineVariant,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SoftIcon(
                icon: moduleIcon(progress.module.icon),
                color: color,
                size: 38,
                radius: 11,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      progress.module.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${progress.attemptedQuestions}/${progress.totalQuestions} 题已练',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.42),
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                Icon(Icons.check_circle_rounded, color: color, size: 18),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Text(
                formatPercent(progress.mastery),
                style: theme.textTheme.titleMedium?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                '掌握度',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurface.withValues(alpha: 0.4),
                ),
              ),
              const Spacer(),
              Text(
                progress.attempts == 0
                    ? '尚未开始'
                    : '正确率 ${formatPercent(progress.accuracy)}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurface.withValues(alpha: 0.42),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ThinProgressBar(value: progress.mastery, color: color, height: 6),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(
                Icons.lightbulb_outline_rounded,
                size: 14,
                color: color.withValues(alpha: 0.7),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  progress.weakestPoint?.point.name ?? '暂无知识点数据',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.4),
                  ),
                ),
              ),
              if (progress.weakPointCount > 0)
                AppPill(
                  label: '${progress.weakPointCount} 个待补',
                  color: color,
                  dense: true,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _KnowledgePath extends StatelessWidget {
  const _KnowledgePath({
    required this.progress,
    required this.busyKey,
    required this.onCustomSetup,
    required this.onStartPoint,
    required this.onStartModule,
  });

  final ModuleProgress progress;
  final String? busyKey;
  final VoidCallback onCustomSetup;
  final void Function(KnowledgeProgress point, PracticeMode mode) onStartPoint;
  final void Function(PracticeMode mode) onStartModule;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = AppColors.parseHex(progress.module.color);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          title: '${progress.module.shortName}知识点路径',
          subtitle: progress.module.description,
          trailing: TextButton(
            onPressed: onCustomSetup,
            child: const Text('自定专项'),
          ),
        ),
        const SizedBox(height: 12),
        SurfaceCard(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '按顺序打牢每个知识点，也可以直接挑薄弱项练。',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.48),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: busyKey != null
                        ? null
                        : () => onStartModule(PracticeMode.timed),
                    icon: const Icon(Icons.timer_outlined, size: 17),
                    label: const Text('模块计时'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (progress.points.isEmpty)
                const EmptyState(
                  icon: Icons.schema_outlined,
                  title: '这个模块还没有知识点',
                  message: '导入题目并指定知识点后，会自动出现在这里。',
                )
              else
                for (var i = 0; i < progress.points.length; i++)
                  _PointRow(
                    index: i + 1,
                    point: progress.points[i],
                    accent: color,
                    busy: busyKey != null,
                    onStart: (mode) => onStartPoint(progress.points[i], mode),
                  ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PointRow extends StatelessWidget {
  const _PointRow({
    required this.index,
    required this.point,
    required this.accent,
    required this.busy,
    required this.onStart,
  });

  final int index;
  final KnowledgeProgress point;
  final Color accent;
  final bool busy;
  final void Function(PracticeMode mode) onStart;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final statusColorValue = statusColor(point.statusLabel, context);
    return Material(
      color: Colors.transparent,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
          childrenPadding: const EdgeInsets.fromLTRB(0, 0, 0, 12),
          leading: Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$index',
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: accent, fontWeight: FontWeight.w700),
            ),
          ),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  point.point.name,
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              AppPill(
                label: point.statusLabel,
                color: statusColorValue,
                dense: true,
              ),
              const SizedBox(width: 6),
              Text(
                '${point.attempts} 次',
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: scheme.onSurface.withValues(alpha: 0.35)),
              ),
            ],
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Expanded(
                  child: ThinProgressBar(
                    value: point.masteryScore,
                    color: statusColorValue,
                    height: 5,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${point.availableQuestions} 题',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.4),
                  ),
                ),
              ],
            ),
          ),
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.38),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    point.point.summary.isEmpty
                        ? '暂无学习目标说明。'
                        : point.point.summary,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.66),
                      height: 1.7,
                    ),
                  ),
                  if (point.point.tips.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    for (final tip in point.point.tips)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Container(
                                width: 5,
                                height: 5,
                                decoration: BoxDecoration(
                                  color: accent,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                tip,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      height: 1.65,
                                      color: scheme.onSurface.withValues(
                                        alpha: 0.62,
                                      ),
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: busy
                            ? null
                            : () => onStart(PracticeMode.fragment),
                        icon: const Icon(Icons.bolt_rounded, size: 17),
                        label: const Text('专项快刷'),
                      ),
                      OutlinedButton.icon(
                        onPressed: busy
                            ? null
                            : () => onStart(PracticeMode.timed),
                        icon: const Icon(Icons.timer_outlined, size: 17),
                        label: const Text('限时 10 题'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
