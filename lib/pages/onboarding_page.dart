import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/utils.dart';
import '../core/widgets.dart';
import '../data/models.dart';
import '../providers.dart';

class OnboardingPage extends ConsumerStatefulWidget {
  const OnboardingPage({super.key});

  @override
  ConsumerState<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends ConsumerState<OnboardingPage> {
  String _exam = '国考';
  late DateTime _targetDate;
  int _minutes = 30;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _targetDate = DateTime(
      now.year,
      now.month,
      now.day,
    ).add(const Duration(days: 90));
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _targetDate,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 3, 12, 31),
      helpText: '选择目标考试日期',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (picked != null) {
      setState(() => _targetDate = picked);
    }
  }

  Future<void> _finish() async {
    if (_busy) return;
    setState(() => _busy = true);
    final settings = AppSettings.defaults().copyWith(
      onboarded: true,
      targetExam: _exam,
      targetDate: _targetDate,
      dailyMinutes: _minutes,
      dailyGoalQuestions: math.max(5, (_minutes * 0.7).round()),
    );
    try {
      await ref.read(settingsControllerProvider.notifier).update(settings);
    } catch (error) {
      if (mounted) {
        showAppSnack(context, '保存设置失败：$error', error: true);
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              scheme.surface,
              Theme.of(context).scaffoldBackgroundColor,
              scheme.primary.withValues(alpha: 0.035),
            ],
          ),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 30),
            child: PageContainer(
              maxWidth: 1120,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 840;
                  if (!wide) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _OnboardingIntro(compact: true),
                        const SizedBox(height: 26),
                        _SetupCard(
                          exam: _exam,
                          targetDate: _targetDate,
                          minutes: _minutes,
                          busy: _busy,
                          onExamChanged: (value) =>
                              setState(() => _exam = value),
                          onDateTap: _pickDate,
                          onMinutesChanged: (value) =>
                              setState(() => _minutes = value),
                          onFinish: _finish,
                        ),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const Expanded(flex: 11, child: _OnboardingIntro()),
                      const SizedBox(width: 64),
                      Expanded(
                        flex: 9,
                        child: _SetupCard(
                          exam: _exam,
                          targetDate: _targetDate,
                          minutes: _minutes,
                          busy: _busy,
                          onExamChanged: (value) =>
                              setState(() => _exam = value),
                          onDateTap: _pickDate,
                          onMinutesChanged: (value) =>
                              setState(() => _minutes = value),
                          onFinish: _finish,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OnboardingIntro extends StatelessWidget {
  const _OnboardingIntro({this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AppBrand(size: 44),
        SizedBox(height: compact ? 32 : 70),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Text(
            '为行测而生的本地刷题工具',
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.56),
              letterSpacing: 1.2,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '把零散时间，\n炼成上岸的底气。',
          style:
              (compact
                      ? theme.textTheme.displaySmall
                      : theme.textTheme.displayMedium)
                  ?.copyWith(
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                    letterSpacing: -1,
                  ),
        ),
        const SizedBox(height: 16),
        Text(
          '按知识点夯实基础，用真题卷校准节奏。\n错题不是收藏，而是安排它在正确的时间再出现。',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: scheme.onSurface.withValues(alpha: 0.56),
            height: 1.8,
          ),
        ),
        SizedBox(height: compact ? 28 : 44),
        const _FeatureLine(
          icon: Icons.route_rounded,
          title: '一条会调整的学习路径',
          description: '根据正确率、题量和剩余天数，动态安排基础、强化与冲刺。',
        ),
        const SizedBox(height: 18),
        const _FeatureLine(
          icon: Icons.replay_circle_filled_rounded,
          title: '错题滚动，而不是只进收藏夹',
          description: '当场回炉 + 1/3/7/14/30 天间隔复习，把易错点真正变成得分点。',
        ),
        const SizedBox(height: 18),
        const _FeatureLine(
          icon: Icons.shield_outlined,
          title: '离线优先，数据留在自己手里',
          description: '刷题、错题、进度都保存在本机；需要跨设备时用完整备份迁移。',
        ),
      ],
    );
  }
}

class _FeatureLine extends StatelessWidget {
  const _FeatureLine({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SoftIcon(icon: icon, size: 40, radius: 12),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 3),
              Text(
                description,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurface.withValues(alpha: 0.5),
                  height: 1.65,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SetupCard extends StatelessWidget {
  const _SetupCard({
    required this.exam,
    required this.targetDate,
    required this.minutes,
    required this.busy,
    required this.onExamChanged,
    required this.onDateTap,
    required this.onMinutesChanged,
    required this.onFinish,
  });

  final String exam;
  final DateTime targetDate;
  final int minutes;
  final bool busy;
  final ValueChanged<String> onExamChanged;
  final VoidCallback onDateTap;
  final ValueChanged<int> onMinutesChanged;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final days = daysUntil(targetDate);
    final goalQuestions = math.max(5, (minutes * 0.7).round());
    return SurfaceCard(
      padding: const EdgeInsets.all(26),
      radius: 24,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Eyebrow('Step 01', color: scheme.secondary),
          const SizedBox(height: 7),
          Text(
            '先定一个小目标',
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '这些设置之后都可以在「我的」里修改。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.48),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            '目标考试',
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 9),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in const ['国考', '省考', '事业单位', '选调生'])
                ChoiceChip(
                  label: Text(item),
                  selected: exam == item,
                  onSelected: (_) => onExamChanged(item),
                ),
            ],
          ),
          const SizedBox(height: 22),
          Text(
            '考试日期',
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 9),
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onDateTap,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: scheme.outlineVariant),
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.32),
                ),
                child: Row(
                  children: [
                    Icon(Icons.event_outlined, size: 20, color: scheme.primary),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        formatFullDate(targetDate),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      days >= 0 ? '还有 $days 天' : '已过期',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.secondary,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: scheme.onSurface.withValues(alpha: 0.3),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 22),
          Text(
            '每天大约投入',
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 9),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in const [15, 30, 60, 90])
                ChoiceChip(
                  label: Text('$item 分钟'),
                  selected: minutes == item,
                  onSelected: (_) => onMinutesChanged(item),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Icon(Icons.today_outlined, size: 19, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '每日目标约 $goalQuestions 题，约 $minutes 分钟。\n先保持连续，再追求速度。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      height: 1.6,
                      color: scheme.onSurface.withValues(alpha: 0.66),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          FilledButton.icon(
            onPressed: busy ? null : onFinish,
            icon: busy
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.arrow_forward_rounded),
            label: const Text('进入砺题'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 52),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.lock_outline_rounded,
                size: 13,
                color: scheme.onSurface.withValues(alpha: 0.35),
              ),
              const SizedBox(width: 5),
              Text(
                '默认完全离线；AI 解析由你自行配置',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurface.withValues(alpha: 0.35),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
