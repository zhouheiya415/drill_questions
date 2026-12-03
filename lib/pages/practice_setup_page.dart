import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/utils.dart';
import '../core/widgets.dart';
import '../data/models.dart';
import '../domain/practice_builder.dart';
import '../providers.dart';
import 'practice_flow.dart';

class PracticeSetupPage extends ConsumerStatefulWidget {
  const PracticeSetupPage({
    super.key,
    this.initialMode = PracticeMode.fragment,
    this.moduleId,
    this.knowledgePointId,
    this.lockScope = false,
  });

  final PracticeMode initialMode;
  final String? moduleId;
  final String? knowledgePointId;
  final bool lockScope;

  @override
  ConsumerState<PracticeSetupPage> createState() => _PracticeSetupPageState();
}

class _PracticeSetupPageState extends ConsumerState<PracticeSetupPage> {
  late PracticeMode _mode;
  late String? _moduleId;
  int _fragmentMinutes = 5;
  int _timedCount = 20;
  int _timedMinutes = 30;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _moduleId = widget.moduleId;
  }

  Future<void> _start() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final catalog = ref.read(contentCatalogProvider);
      final module = _moduleId == null ? null : catalog.moduleById(_moduleId!);
      final point = widget.knowledgePointId == null
          ? null
          : catalog.knowledgePointById(widget.knowledgePointId!);
      final builder = ref.read(practiceBuilderProvider);
      final config = (module != null)
          ? await builder.forModule(
              moduleId: module.id,
              mode: _mode,
              questionCount: _mode == PracticeMode.fragment
                  ? _fragmentMinutes
                  : _timedCount,
              durationMinutes: _mode == PracticeMode.timed
                  ? _timedMinutes
                  : null,
              moduleName: module.name,
              knowledgePointId: point?.id,
              knowledgePointName: point?.name,
            )
          : await builder.smart(
              mode: _mode,
              questionCount: _mode == PracticeMode.fragment
                  ? _fragmentMinutes
                  : _timedCount,
              durationMinutes: _mode == PracticeMode.timed
                  ? _timedMinutes
                  : null,
              title: _mode == PracticeMode.fragment
                  ? '碎片快刷 · $_fragmentMinutes 分钟'
                  : '计时训练 · $_timedCount 题',
            );
      if (!mounted) return;
      await launchPractice(context, ref, config, replaceCurrent: true);
    } on PracticeUnavailableException catch (error) {
      if (mounted) showAppSnack(context, error.message, error: true);
    } catch (error) {
      if (mounted) showAppSnack(context, '无法开始练习：$error', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final catalog = ref.watch(contentCatalogProvider);
    final module = _moduleId == null ? null : catalog.moduleById(_moduleId!);
    final point = widget.knowledgePointId == null
        ? null
        : catalog.knowledgePointById(widget.knowledgePointId!);
    final accent = module == null
        ? scheme.primary
        : AppColors.parseHex(module.color);
    final isFragment = _mode == PracticeMode.fragment;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        title: const Text('开始练习'),
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 32),
          child: PageContainer(
            maxWidth: 780,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SurfaceCard(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Eyebrow(module != null ? '专项练习' : '自适应练习', color: accent),
                      const SizedBox(height: 8),
                      Text(
                        point != null ? point.name : (module?.name ?? '今天练什么？'),
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        point?.summary ??
                            module?.description ??
                            '系统会优先安排到期错题、薄弱知识点和未做过的题，让有限时间用在最需要的地方。',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurface.withValues(alpha: 0.58),
                          height: 1.7,
                        ),
                      ),
                      if (point != null && point.tips.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        InfoBanner(
                          message: point.tips.first,
                          icon: Icons.tips_and_updates_outlined,
                          color: accent,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                if (!widget.lockScope && widget.moduleId == null) ...[
                  SectionTitle(title: '选择范围', subtitle: '不选模块时，按全科薄弱点智能组题'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('智能全科'),
                        selected: _moduleId == null,
                        onSelected: (_) => setState(() => _moduleId = null),
                      ),
                      for (final item in catalog.modules)
                        ChoiceChip(
                          label: Text(item.shortName),
                          selected: _moduleId == item.id,
                          onSelected: (_) =>
                              setState(() => _moduleId = item.id),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                ],
                SectionTitle(title: '练习方式', subtitle: '碎片时间轻量刷，或按考场节奏限时训练'),
                const SizedBox(height: 12),
                SurfaceCard(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    children: [
                      Expanded(
                        child: _ModeOption(
                          selected: isFragment,
                          icon: Icons.bolt_rounded,
                          title: '碎片快刷',
                          subtitle: '即时解析 · 错题回炉',
                          onTap: () =>
                              setState(() => _mode = PracticeMode.fragment),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _ModeOption(
                          selected: !isFragment,
                          icon: Icons.timer_outlined,
                          title: '计时训练',
                          subtitle: '整卷交卷 · 节奏模拟',
                          onTap: () =>
                              setState(() => _mode = PracticeMode.timed),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SurfaceCard(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (isFragment) ...[
                        const SectionTitle(
                          title: '准备投入多久？',
                          subtitle: '按每分钟约 1 题估算，可随时保存离开',
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final minutes in const [3, 5, 10, 15])
                              ChoiceChip(
                                label: Text('$minutes 分钟'),
                                selected: _fragmentMinutes == minutes,
                                onSelected: (_) =>
                                    setState(() => _fragmentMinutes = minutes),
                              ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        _SummaryRow(
                          label: '预计题量',
                          value: '约 $_fragmentMinutes 题',
                        ),
                        const SizedBox(height: 8),
                        const _SummaryRow(label: '解析显示', value: '每题提交后立即查看'),
                      ] else ...[
                        const SectionTitle(
                          title: '题量与时长',
                          subtitle: '建议按正式考试的节奏设置，交卷后统一看解析',
                        ),
                        const SizedBox(height: 14),
                        Text(
                          '题量',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: scheme.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final count in const [10, 20, 30, 50])
                              ChoiceChip(
                                label: Text('$count 题'),
                                selected: _timedCount == count,
                                onSelected: (_) =>
                                    setState(() => _timedCount = count),
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Text(
                          '计时',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: scheme.onSurface.withValues(alpha: 0.5),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final minutes in const [10, 20, 30, 45, 60])
                              ChoiceChip(
                                label: Text('$minutes 分钟'),
                                selected: _timedMinutes == minutes,
                                onSelected: (_) =>
                                    setState(() => _timedMinutes = minutes),
                              ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        _SummaryRow(
                          label: '本场设置',
                          value: '$_timedCount 题 · $_timedMinutes 分钟',
                        ),
                        const SizedBox(height: 8),
                        const _SummaryRow(
                          label: '交卷规则',
                          value: '到时自动交卷，未答按错误计入',
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: _busy ? null : _start,
                  icon: _busy
                      ? const SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.play_arrow_rounded),
                  label: Text(
                    _busy
                        ? '正在组题…'
                        : isFragment
                        ? '开始 $_fragmentMinutes 分钟快刷'
                        : '开始计时训练',
                  ),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 54),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  '到期错题会优先进入本次练习；答错的题会自动加入错题本，并按间隔复习计划滚动出现。',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.4),
                    height: 1.6,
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

class _ModeOption extends StatelessWidget {
  const _ModeOption({
    required this.selected,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: 0.08)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            border: Border.all(
              color: selected ? scheme.primary : scheme.outlineVariant,
            ),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                color: selected
                    ? scheme.primary
                    : scheme.onSurface.withValues(alpha: 0.4),
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.45),
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                Icon(
                  Icons.check_circle_rounded,
                  color: scheme.primary,
                  size: 18,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurface.withValues(alpha: 0.5)),
          ),
        ),
        Text(
          value,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}
