import 'dart:math' as math;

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

class DashboardPage extends ConsumerStatefulWidget {
  const DashboardPage({super.key});

  @override
  ConsumerState<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends ConsumerState<DashboardPage> {
  String? _busyAction;

  Future<void> _guard(String key, Future<void> Function() action) async {
    if (_busyAction != null) return;
    setState(() => _busyAction = key);
    try {
      await action();
    } catch (error) {
      if (mounted) {
        showAppSnack(context, '$error', error: true);
      }
    } finally {
      if (mounted) setState(() => _busyAction = null);
    }
  }

  Future<void> _startSmart({int count = 10}) async {
    await _guard('smart', () async {
      final config = await ref
          .read(practiceBuilderProvider)
          .smart(
            mode: PracticeMode.fragment,
            questionCount: count,
            title: '今日智能练习 · $count 题',
          );
      if (!mounted) return;
      await launchPractice(context, ref, config);
    });
  }

  Future<void> _startFragmentMinutes(int minutes) async {
    await _guard('fragment-$minutes', () async {
      final config = await ref
          .read(practiceBuilderProvider)
          .smart(
            mode: PracticeMode.fragment,
            questionCount: minutes,
            title: '碎片快刷 · $minutes 分钟',
          );
      if (!mounted) return;
      await launchPractice(context, ref, config);
    });
  }

  Future<void> _startDiagnostic() async {
    await _guard('diagnostic', () async {
      final config = await ref.read(practiceBuilderProvider).diagnostic();
      if (!mounted) return;
      await launchPractice(context, ref, config);
    });
  }

  Future<void> _startDueReview() async {
    await _guard('review', () async {
      final config = await ref.read(practiceBuilderProvider).dueReview();
      if (!mounted) return;
      await launchPractice(context, ref, config);
    });
  }

  Future<void> _resume(PracticeState state) async {
    await _guard('resume', () async {
      if (!mounted) return;
      await resumePractice(context, ref, state);
    });
  }

  Future<void> _openSetup(PracticeMode mode) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PracticeSetupPage(initialMode: mode),
      ),
    );
    refreshStudyData(ref);
  }

  void _goToTab(int index) {
    ref.read(mainTabProvider.notifier).state = index;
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
        data: (data) => RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(analyticsProvider);
            await ref.read(analyticsProvider.future);
          },
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 28),
            child: PageContainer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _TopBar(data: data, onAvatarTap: () => _goToTab(4)),
                  const SizedBox(height: 22),
                  _TodayHero(
                    data: data,
                    busy: _busyAction != null,
                    onStart: data.activeSession != null
                        ? () => _resume(data.activeSession!)
                        : () => _startSmart(
                            count: math.max(
                              5,
                              math.min(
                                15,
                                data.todayGoalRemaining == 0
                                    ? 10
                                    : data.todayGoalRemaining,
                              ),
                            ),
                          ),
                    onSetup: _busyAction == null
                        ? () => _openSetup(PracticeMode.fragment)
                        : null,
                    onReview: data.dueReviewCount > 0 ? _startDueReview : null,
                  ),
                  if (data.activeSession != null) ...[
                    const SizedBox(height: 14),
                    _ContinueCard(
                      state: data.activeSession!,
                      enabled: _busyAction == null,
                      onTap: () => _resume(data.activeSession!),
                    ),
                  ],
                  if (!data.settings.diagnosticDone) ...[
                    const SizedBox(height: 14),
                    _DiagnosticBanner(
                      enabled: _busyAction == null,
                      busy: _busyAction == 'diagnostic',
                      onTap: _startDiagnostic,
                    ),
                  ],
                  const SizedBox(height: 26),
                  const SectionTitle(
                    title: '选择今天的节奏',
                    subtitle: '两种场景，都能随时保存进度',
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 680;
                      final cards = [
                        _ScenarioCard(
                          eyebrow: 'FRAGMENT',
                          icon: Icons.bolt_rounded,
                          color: AppColors.goldDeep,
                          title: '碎片时间 · 快刷',
                          description: '3–15 分钟随取随练，答完立即看解析，错题当场回炉。',
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final minutes in const [3, 5, 10, 15])
                                ActionChip(
                                  label: Text('$minutes 分钟'),
                                  onPressed: _busyAction == null
                                      ? () => _startFragmentMinutes(minutes)
                                      : null,
                                ),
                            ],
                          ),
                        ),
                        _ScenarioCard(
                          eyebrow: 'TIMED',
                          icon: Icons.timer_outlined,
                          color: AppColors.ink,
                          title: '计时训练 · 模拟',
                          description: '按题量倒计时，答题卡自由跳题，交卷后统一复盘。',
                          child: Row(
                            children: [
                              FilledButton.icon(
                                onPressed: _busyAction == null
                                    ? () => _openSetup(PracticeMode.timed)
                                    : null,
                                icon: const Icon(
                                  Icons.play_arrow_rounded,
                                  size: 19,
                                ),
                                label: const Text('设置一场训练'),
                              ),
                            ],
                          ),
                        ),
                      ];
                      if (!wide) {
                        return Column(
                          children: [
                            cards[0],
                            const SizedBox(height: 12),
                            cards[1],
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: cards[0]),
                          const SizedBox(width: 14),
                          Expanded(child: cards[1]),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 26),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 850;
                      final tasks = _TodayTasks(
                        data: data,
                        busy: _busyAction != null,
                        onReview: _startDueReview,
                        onSmart: () => _startSmart(
                          count: math.max(
                            5,
                            math.min(15, data.todayGoalRemaining),
                          ),
                        ),
                        onTimed: () => _openSetup(PracticeMode.timed),
                      );
                      final side = _SidePanel(
                        data: data,
                        onLearningTap: () => _goToTab(1),
                        onWrongTap: () => _goToTab(3),
                      );
                      if (!wide) {
                        return Column(
                          children: [tasks, const SizedBox(height: 14), side],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 7, child: tasks),
                          const SizedBox(width: 14),
                          Expanded(flex: 4, child: side),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.data, required this.onAvatarTap});

  final AnalyticsSnapshot data;
  final VoidCallback onAvatarTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = DateTime.now();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '${formatShortDate(now)} · ${formatWeekday(now)}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.45),
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (data.currentStreak > 0)
                    AppPill(
                      label: '连续 ${data.currentStreak} 天',
                      icon: Icons.local_fire_department_rounded,
                      color: AppColors.goldDeep,
                      dense: true,
                    ),
                ],
              ),
              const SizedBox(height: 7),
              Text(
                '${greetingForNow()}，今天也向目标近一点。',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '${data.settings.targetExam} · ${formatTargetCountdown(data.targetDaysLeft)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurface.withValues(alpha: 0.5),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        InkWell(
          onTap: onAvatarTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: scheme.primary.withValues(alpha: 0.15)),
            ),
            child: Icon(
              Icons.person_outline_rounded,
              color: scheme.primary,
              size: 22,
            ),
          ),
        ),
      ],
    );
  }
}

class _TodayHero extends StatelessWidget {
  const _TodayHero({
    required this.data,
    required this.busy,
    required this.onStart,
    required this.onSetup,
    required this.onReview,
  });

  final AnalyticsSnapshot data;
  final bool busy;
  final VoidCallback onStart;
  final VoidCallback? onSetup;
  final VoidCallback? onReview;

  @override
  Widget build(BuildContext context) {
    final goal = math.max(1, data.dailyGoal);
    final progress = (data.todayAttempts / goal).clamp(0.0, 1.0);
    final goalDone = data.todayAttempts >= goal;
    const heroText = Colors.white;
    const heroMuted = Color(0xFFCCBFDD);
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.inkDeep, Color(0xFF4B2F66), Color(0xFF6A478B)],
        ),
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: AppColors.inkDeep.withValues(alpha: 0.18),
            blurRadius: 30,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Stack(
          children: [
            Positioned(
              right: -30,
              top: -70,
              child: Container(
                width: 270,
                height: 270,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.055),
                    width: 34,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 32,
              bottom: -45,
              child: Container(
                width: 140,
                height: 140,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.goldBright.withValues(alpha: 0.09),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(24),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final narrow = constraints.maxWidth < 580;
                  final copy = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        goalDone ? '今日目标已完成' : '今日学习',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: AppColors.goldBright,
                          letterSpacing: 2,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        goalDone ? '收工之前，再看一眼错题。' : '稳住节奏，先完成\n今天这一小步。',
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(
                              color: heroText,
                              height: 1.35,
                              fontWeight: FontWeight.w800,
                            ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        goalDone
                            ? '今日已答 ${data.todayAttempts} 题，正确率 ${formatPercent(data.todayAccuracy)}。'
                            : '还差 ${data.todayGoalRemaining} 题完成今日目标。优先安排到期错题和薄弱知识点。',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: heroMuted, height: 1.7),
                      ),
                      const SizedBox(height: 20),
                      Wrap(
                        spacing: 9,
                        runSpacing: 9,
                        children: [
                          FilledButton.icon(
                            onPressed: busy ? null : onStart,
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text(
                              data.activeSession != null
                                  ? '继续上次练习'
                                  : (data.todayAttempts == 0
                                        ? '开始今日练习'
                                        : '继续今日练习'),
                            ),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.goldBright,
                              foregroundColor: AppColors.inkDeep,
                            ),
                          ),
                          if (onReview != null)
                            OutlinedButton.icon(
                              onPressed: busy ? null : onReview,
                              icon: const Icon(Icons.replay_rounded, size: 18),
                              label: Text('先清 ${data.dueReviewCount} 道错题'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: heroText,
                                side: BorderSide(
                                  color: heroText.withValues(alpha: 0.22),
                                ),
                              ),
                            ),
                          if (onSetup != null)
                            TextButton(
                              onPressed: busy ? null : onSetup,
                              style: TextButton.styleFrom(
                                foregroundColor: heroMuted,
                              ),
                              child: const Text('自定题量'),
                            ),
                        ],
                      ),
                    ],
                  );
                  final ring = Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MasteryRing(
                        value: progress,
                        color: AppColors.goldBright,
                        trackColor: Colors.white.withValues(alpha: 0.1),
                        size: 118,
                        strokeWidth: 9,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${data.todayAttempts}',
                              style: Theme.of(context).textTheme.headlineMedium
                                  ?.copyWith(
                                    color: heroText,
                                    fontWeight: FontWeight.w800,
                                    height: 1,
                                  ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '/ $goal 题',
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(color: heroMuted),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _heroMiniStat(
                            context,
                            '${data.currentStreak}',
                            '连续天数',
                          ),
                          Container(
                            width: 1,
                            height: 25,
                            margin: const EdgeInsets.symmetric(horizontal: 12),
                            color: Colors.white.withValues(alpha: 0.13),
                          ),
                          _heroMiniStat(
                            context,
                            formatPercent(data.overallAccuracy),
                            '总正确率',
                          ),
                        ],
                      ),
                    ],
                  );
                  if (narrow) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        copy,
                        const SizedBox(height: 24),
                        Center(child: ring),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(flex: 5, child: copy),
                      const SizedBox(width: 18),
                      ring,
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _heroMiniStat(BuildContext context, String value, String label) {
    return Column(
      children: [
        Text(
          value,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: const Color(0xFFB9AEC9), fontSize: 10),
        ),
      ],
    );
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({
    required this.state,
    required this.enabled,
    required this.onTap,
  });

  final PracticeState state;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final timed = state.config.isTimed;
    return SurfaceCard(
      onTap: enabled ? onTap : null,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
      color: scheme.primary.withValues(alpha: 0.045),
      borderColor: scheme.primary.withValues(alpha: 0.16),
      child: Row(
        children: [
          SoftIcon(
            icon: timed ? Icons.timer_outlined : Icons.bolt_rounded,
            size: 40,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '继续上次练习',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.primary,
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  state.config.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  timed
                      ? '剩余 ${formatClock(state.remaining)} · 已答 ${state.selections.values.where((v) => v.isNotEmpty).length}/${state.baseCount}'
                      : '已答 ${state.answeredBaseCount}/${state.baseCount} 题',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.45),
                  ),
                ),
              ],
            ),
          ),
          Icon(Icons.arrow_forward_rounded, color: scheme.primary, size: 19),
        ],
      ),
    );
  }
}

class _DiagnosticBanner extends StatelessWidget {
  const _DiagnosticBanner({
    required this.enabled,
    required this.busy,
    required this.onTap,
  });

  final bool enabled;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SurfaceCard(
      padding: const EdgeInsets.all(17),
      color: AppColors.goldDeep.withValues(alpha: 0.08),
      borderColor: AppColors.goldDeep.withValues(alpha: 0.25),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SoftIcon(
            icon: Icons.radar_rounded,
            color: AppColors.goldDeep,
            size: 42,
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '还不知道自己的起点？',
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  '做一组 12 分钟摸底题，系统会按模块正确率调整学习路径。',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.55),
                    height: 1.6,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          TextButton(
            onPressed: enabled ? onTap : null,
            child: busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('开始摸底'),
          ),
        ],
      ),
    );
  }
}

class _ScenarioCard extends StatelessWidget {
  const _ScenarioCard({
    required this.eyebrow,
    required this.icon,
    required this.color,
    required this.title,
    required this.description,
    required this.child,
  });

  final String eyebrow;
  final IconData icon;
  final Color color;
  final String title;
  final String description;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SoftIcon(icon: icon, color: color, size: 38, radius: 11),
              const Spacer(),
              Text(
                eyebrow,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: color.withValues(alpha: 0.6),
                  letterSpacing: 1.6,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 5),
          Text(
            description,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.5),
              height: 1.6,
            ),
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

class _TodayTasks extends StatelessWidget {
  const _TodayTasks({
    required this.data,
    required this.busy,
    required this.onReview,
    required this.onSmart,
    required this.onTimed,
  });

  final AnalyticsSnapshot data;
  final bool busy;
  final VoidCallback onReview;
  final VoidCallback onSmart;
  final VoidCallback onTimed;

  @override
  Widget build(BuildContext context) {
    final smartRemaining = math.max(0, data.dailyGoal - data.todayAttempts);
    final reviewDone = data.dueReviewCount == 0;
    final smartDone = smartRemaining == 0;
    final timedDone = data.todayTimedAttempts > 0;
    final completed = [
      reviewDone,
      smartDone,
      timedDone,
    ].where((item) => item).length;
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionTitle(
            title: '今日三件事',
            subtitle: '已完成 $completed/3 · 少而具体，比无限待办更有效',
            trailing: Text(
              '${data.todayAttempts} 题',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurface
                    .withValues(alpha: 0.4),
              ),
            ),
          ),
          const SizedBox(height: 14),
          _TaskRow(
            icon: Icons.replay_rounded,
            color: AppColors.cinnabar,
            title: '错题回炉',
            subtitle: reviewDone
                ? '今天没有到期错题，保持得不错'
                : '${data.dueReviewCount} 道到期错题等待重新提取',
            done: reviewDone,
            actionLabel: reviewDone ? '已完成' : '开始复习',
            onTap: !reviewDone && !busy ? onReview : null,
          ),
          const SizedBox(height: 4),
          _TaskRow(
            icon: Icons.trending_up_rounded,
            color: AppColors.ink,
            title: '薄弱点突破',
            subtitle: smartDone
                ? '今日题量目标已完成'
                : (data.primaryWeakPoint == null
                      ? '再完成 $smartRemaining 道题就达今日目标'
                      : '优先练「${data.primaryWeakPoint!.point.name}」 · 还差 $smartRemaining 题'),
            done: smartDone,
            actionLabel: smartDone ? '已完成' : '智能组题',
            onTap: !smartDone && !busy ? onSmart : null,
          ),
          const SizedBox(height: 4),
          _TaskRow(
            icon: Icons.timer_outlined,
            color: AppColors.goldDeep,
            title: '限时训练',
            subtitle: timedDone ? '今天已经完成一组计时训练' : '进入考场节奏，建议 20–30 分钟一组',
            done: timedDone,
            actionLabel: timedDone ? '已完成' : '设置训练',
            onTap: !timedDone && !busy ? onTimed : null,
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: completed / 3,
              minHeight: 6,
              backgroundColor: Theme.of(context).colorScheme.outlineVariant
                  .withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.done,
    required this.actionLabel,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final bool done;
  final String actionLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: color.withValues(alpha: done ? 0.05 : 0.09),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              done ? Icons.check_rounded : icon,
              size: 19,
              color: done ? scheme.onSurface.withValues(alpha: 0.27) : color,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: done
                        ? scheme.onSurface.withValues(alpha: 0.38)
                        : scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.45),
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (done)
            Text(
              '完成',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: AppColors.success,
                fontWeight: FontWeight.w600,
              ),
            )
          else
            TextButton(onPressed: onTap, child: Text(actionLabel)),
        ],
      ),
    );
  }
}

class _SidePanel extends ConsumerWidget {
  const _SidePanel({
    required this.data,
    required this.onLearningTap,
    required this.onWrongTap,
  });

  final AnalyticsSnapshot data;
  final VoidCallback onLearningTap;
  final VoidCallback onWrongTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final catalog = ref.watch(contentCatalogProvider);
    final phaseIndex = data.phaseIndex.clamp(0, catalog.phases.length - 1);
    final phase = catalog.phases.isEmpty ? null : catalog.phases[phaseIndex];
    final labels = data.weekActivity
        .map((activity) => formatWeekday(activity.date).replaceAll('周', ''))
        .toList();
    final values = data.weekActivity
        .map((activity) => activity.answered)
        .toList();
    final weak = data.weakestPoints.take(2).toList();
    return Column(
      children: [
        SurfaceCard(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionTitle(title: '本周节奏'),
              const SizedBox(height: 8),
              WeekBars(values: values, labels: labels, height: 90),
              const Divider(height: 20),
              Row(
                children: [
                  Expanded(
                    child: _MiniMetric(
                      label: '累计答题',
                      value: '${data.totalAttempts}',
                    ),
                  ),
                  Expanded(
                    child: _MiniMetric(
                      label: '总正确率',
                      value: formatPercent(data.overallAccuracy),
                    ),
                  ),
                  Expanded(
                    child: _MiniMetric(
                      label: '错题待复习',
                      value: '${data.wrongBookCount}',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SurfaceCard(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '当前阶段',
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  Icon(Icons.route_rounded, size: 17, color: scheme.primary),
                ],
              ),
              const SizedBox(height: 8),
              if (phase != null)
                Text(
                  phase.name,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: scheme.primary,
                  ),
                ),
              if (phase != null)
                Text(
                  phase.subtitle,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.45),
                  ),
                ),
              const SizedBox(height: 14),
              ThinProgressBar(value: data.overallMastery),
              const SizedBox(height: 7),
              Text(
                '整体掌握度 ${formatPercent(data.overallMastery)}',
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: scheme.onSurface.withValues(alpha: 0.42)),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: onLearningTap,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 42),
                ),
                child: const Text('查看学习路径'),
              ),
            ],
          ),
        ),
        if (weak.isNotEmpty) ...[
          const SizedBox(height: 12),
          SurfaceCard(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '优先补强',
                        style: Theme.of(context).textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    TextButton(onPressed: onWrongTap, child: const Text('错题本')),
                  ],
                ),
                for (final point in weak) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: statusColor(point.statusLabel, context),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          point.point.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        formatPercent(point.masteryScore),
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.onSurface.withValues(alpha: 0.42),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _MiniMetric extends StatelessWidget {
  const _MiniMetric({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Text(
          value,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: scheme.onSurface.withValues(alpha: 0.4),
            fontSize: 10,
          ),
        ),
      ],
    );
  }
}
