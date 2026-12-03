import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/utils.dart';
import '../core/widgets.dart';
import '../providers.dart';
import 'ai_settings_page.dart';
import 'import_page.dart';
import 'settings_page.dart';

class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(analyticsProvider);
    return SafeArea(
      bottom: false,
      child: async.when(
        loading: () => const LoadingBlock(label: '正在整理学习档案…'),
        error: (error, stackTrace) => Center(
          child: ErrorBlock(
            message: error.toString(),
            onRetry: () => ref.invalidate(analyticsProvider),
          ),
        ),
        data: (data) {
          final theme = Theme.of(context);
          final scheme = theme.colorScheme;
          final catalog = ref.watch(contentCatalogProvider);
          final phaseIndex = data.phaseIndex.clamp(
            0,
            catalog.phases.length - 1,
          );
          final phase = catalog.phases[phaseIndex];
          final totalStudyMs = data.attempts.fold<int>(
            0,
            (sum, item) => sum + item.elapsedMs,
          );
          final labels = data.weekActivity
              .map(
                (activity) => formatWeekday(activity.date).replaceAll('周', ''),
              )
              .toList();
          final values = data.weekActivity
              .map((activity) => activity.answered)
              .toList();
          return SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 30),
            child: PageContainer(
              maxWidth: 980,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppPageHeader(
                    eyebrow: 'My Study',
                    title: '我的',
                    subtitle: '学习档案、AI 设置与本地数据管理',
                    compact: true,
                  ),
                  const SizedBox(height: 18),
                  _ProfileHero(
                    targetExam: data.settings.targetExam,
                    targetDate: data.settings.targetDate,
                    phaseName: phase.name,
                    phaseSubtitle: phase.subtitle,
                    streak: data.currentStreak,
                    targetDays: data.targetDaysLeft,
                    onSettings: () => _openSettings(context),
                  ),
                  const SizedBox(height: 16),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final columns = constraints.maxWidth >= 760 ? 4 : 2;
                      final width =
                          (constraints.maxWidth - (columns - 1) * 10) / columns;
                      return Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          SizedBox(
                            width: width,
                            child: MetricTile(
                              label: '累计答题',
                              value: '${data.totalAttempts}',
                              icon: Icons.checklist_rounded,
                              caption: '刷题总次数',
                            ),
                          ),
                          SizedBox(
                            width: width,
                            child: MetricTile(
                              label: '总正确率',
                              value: formatPercent(data.overallAccuracy),
                              icon: Icons.track_changes_rounded,
                              caption: '含错题复习',
                              accent: AppColors.success,
                            ),
                          ),
                          SizedBox(
                            width: width,
                            child: MetricTile(
                              label: '学习时长',
                              value: formatStudyDuration(totalStudyMs),
                              icon: Icons.hourglass_bottom_rounded,
                              caption: '按答题计时累计',
                              accent: AppColors.gold,
                            ),
                          ),
                          SizedBox(
                            width: width,
                            child: MetricTile(
                              label: '已掌握错题',
                              value: '${data.masteredReviews.length}',
                              icon: Icons.verified_outlined,
                              caption: '完成完整复习周期',
                              accent: AppColors.cinnabar,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 16),
                  SurfaceCard(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SectionTitle(
                          title: '本周学习节奏',
                          subtitle: '连续比爆发更重要',
                        ),
                        const SizedBox(height: 8),
                        WeekBars(values: values, labels: labels, height: 100),
                        const Divider(height: 22),
                        Row(
                          children: [
                            Expanded(
                              child: _QuickStat(
                                label: '今日完成',
                                value:
                                    '${data.todayAttempts}/${data.dailyGoal} 题',
                              ),
                            ),
                            Expanded(
                              child: _QuickStat(
                                label: '今日正确率',
                                value: formatPercent(data.todayAccuracy),
                              ),
                            ),
                            Expanded(
                              child: _QuickStat(
                                label: '待复习',
                                value: '${data.dueReviewCount} 道',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  SurfaceCard(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SectionTitle(
                          title: '模块掌握度',
                          subtitle: '按知识点练习量、正确率与覆盖度综合评估',
                        ),
                        const SizedBox(height: 16),
                        for (final module in data.moduleProgress) ...[
                          Row(
                            children: [
                              Icon(
                                moduleIcon(module.module.icon),
                                size: 17,
                                color: AppColors.parseHex(module.module.color),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  module.module.name,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Text(
                                module.attempts == 0
                                    ? '未开始'
                                    : '${formatPercent(module.mastery)} · ${formatPercent(module.accuracy)}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: scheme.onSurface.withValues(
                                    alpha: 0.45,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 7),
                          ThinProgressBar(
                            value: module.mastery,
                            color: AppColors.parseHex(module.module.color),
                            height: 6,
                          ),
                          const SizedBox(height: 14),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  SurfaceCard(
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      children: [
                        ActionTile(
                          icon: Icons.settings_outlined,
                          title: '学习设置',
                          subtitle: '目标考试、日期、每日题量与主题',
                          onTap: () => _openSettings(context),
                        ),
                        const Divider(height: 1),
                        ActionTile(
                          icon: Icons.auto_awesome_rounded,
                          title: 'AI 解析设置',
                          subtitle: '配置 OpenAI 兼容接口，为缺解析题目补全',
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const AiSettingsPage(),
                            ),
                          ),
                        ),
                        const Divider(height: 1),
                        ActionTile(
                          icon: Icons.upload_file_rounded,
                          title: '导入题库',
                          subtitle: 'Excel / CSV / JSON，支持试卷与知识点',
                          onTap: () async {
                            await Navigator.of(context).push<bool>(
                              MaterialPageRoute(
                                builder: (_) => const ImportPage(),
                              ),
                            );
                            refreshStudyData(ref);
                          },
                        ),
                        const Divider(height: 1),
                        ActionTile(
                          icon: Icons.inventory_2_outlined,
                          title: '数据备份与恢复',
                          subtitle: '导出完整学习记录，在 Windows / 安卓间迁移',
                          onTap: () => _openSettings(context, dataTab: true),
                        ),
                        const Divider(height: 1),
                        ActionTile(
                          icon: Icons.info_outline_rounded,
                          title: '关于砺题',
                          subtitle: '版本 1.0.0 · 本地优先的公考刷题工具',
                          onTap: () => _showAbout(context),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    '你的学习记录保存在本机。换设备前请先导出完整备份。',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.35),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _openSettings(BuildContext context, {bool dataTab = false}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsPage(showDataSection: dataTab),
      ),
    );
  }

  void _showAbout(BuildContext context) {
    showAboutDialog(
      context: context,
      applicationName: '砺题',
      applicationVersion: '1.0.0',
      applicationIcon: const AppBrand(size: 46, showText: false),
      applicationLegalese: '本地优先的公考刷题工具',
      children: const [
        SizedBox(height: 12),
        Text(
          '砺题帮助你用一条会调整的学习路径，把碎片时间用于薄弱知识点与错题滚动复习。'
          '题库与学习记录保存在本机，AI 解析由你自行配置。',
        ),
      ],
    );
  }
}

class _ProfileHero extends StatelessWidget {
  const _ProfileHero({
    required this.targetExam,
    required this.targetDate,
    required this.phaseName,
    required this.phaseSubtitle,
    required this.streak,
    required this.targetDays,
    required this.onSettings,
  });

  final String targetExam;
  final DateTime targetDate;
  final String phaseName;
  final String phaseSubtitle;
  final int streak;
  final int targetDays;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Row(
        children: [
          Container(
            width: 62,
            height: 62,
            decoration: BoxDecoration(
              color: AppColors.inkDeep,
              borderRadius: BorderRadius.circular(19),
              boxShadow: [
                BoxShadow(
                  color: AppColors.inkDeep.withValues(alpha: 0.15),
                  blurRadius: 16,
                  offset: const Offset(0, 7),
                ),
              ],
            ),
            alignment: Alignment.center,
            child: const Text(
              '砺',
              style: TextStyle(
                color: Colors.white,
                fontSize: 30,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 15),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '$targetExam · 备考中',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (streak > 0)
                      AppPill(
                        label: '连续 $streak 天',
                        icon: Icons.local_fire_department_rounded,
                        color: AppColors.cinnabar,
                        dense: true,
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '$phaseName · $phaseSubtitle',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${formatTargetCountdown(targetDays)} · ${formatFullDate(targetDate)}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '学习设置',
            onPressed: onSettings,
            icon: const Icon(Icons.tune_rounded),
          ),
        ],
      ),
    );
  }
}

class _QuickStat extends StatelessWidget {
  const _QuickStat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          value,
          style: Theme.of(context).textTheme.titleSmall
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 3),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurface
                .withValues(alpha: 0.4),
          ),
        ),
      ],
    );
  }
}
