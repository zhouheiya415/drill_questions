import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../core/utils.dart';
import '../core/widgets.dart';
import '../data/models.dart';
import '../data/sync_service.dart';
import '../providers.dart';
import 'ai_settings_page.dart';
import 'import_page.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key, this.showDataSection = false});

  final bool showDataSection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(settingsControllerProvider);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        title: const Text('学习设置'),
      ),
      body: async.when(
        loading: () => const LoadingBlock(label: '正在读取设置…'),
        error: (error, stackTrace) => Center(
          child: ErrorBlock(
            message: error.toString(),
            onRetry: () => ref.read(settingsControllerProvider.notifier).load(),
          ),
        ),
        data: (settings) =>
            _SettingsForm(settings: settings, showDataSection: showDataSection),
      ),
    );
  }
}

class _SettingsForm extends ConsumerStatefulWidget {
  const _SettingsForm({required this.settings, required this.showDataSection});

  final AppSettings settings;
  final bool showDataSection;

  @override
  ConsumerState<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends ConsumerState<_SettingsForm> {
  late final TextEditingController _examController;
  late DateTime _targetDate;
  late int _dailyMinutes;
  late int _dailyGoal;
  late ThemePreference _theme;
  late final ScrollController _scrollController;
  bool _saving = false;
  bool _backupBusy = false;
  bool _syncBusy = false;
  SyncLocation? _syncFolder;

  @override
  void initState() {
    super.initState();
    _examController = TextEditingController(text: widget.settings.targetExam);
    _targetDate = widget.settings.targetDate;
    _dailyMinutes = widget.settings.dailyMinutes;
    _dailyGoal = widget.settings.dailyGoalQuestions;
    _theme = widget.settings.theme;
    _scrollController = ScrollController();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadSavedFolder());
    if (widget.showDataSection) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) {
          _scrollController.animateTo(
            _scrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 420),
            curve: Curves.easeOutCubic,
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _examController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _targetDate,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 4, 12, 31),
      helpText: '选择目标考试日期',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (picked != null) setState(() => _targetDate = picked);
  }

  Future<void> _save() async {
    if (_saving) return;
    final exam = _examController.text.trim();
    if (exam.isEmpty) {
      showAppSnack(context, '目标考试名称不能为空。', error: true);
      return;
    }
    setState(() => _saving = true);
    try {
      final updated = widget.settings.copyWith(
        targetExam: exam,
        targetDate: _targetDate,
        dailyMinutes: _dailyMinutes,
        dailyGoalQuestions: _dailyGoal,
        theme: _theme,
      );
      await ref.read(settingsControllerProvider.notifier).update(updated);
      refreshStudyData(ref);
      if (mounted) showAppSnack(context, '设置已保存。');
    } catch (error) {
      if (mounted) showAppSnack(context, '保存失败：$error', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _loadSavedFolder() async {
    try {
      final folder = await ref.read(syncServiceProvider).loadSavedFolder();
      if (mounted && folder != null) setState(() => _syncFolder = folder);
    } catch (_) {}
  }

  Future<void> _pickSyncFolder() async {
    if (_syncBusy) return;
    try {
      final folder = await SyncService.pickFolder();
      if (!mounted || folder == null) return;
      await ref.read(syncServiceProvider).saveFolder(folder);
      if (!mounted) return;
      setState(() => _syncFolder = folder);
      showAppSnack(context, '已记住同步文件夹：${folder.displayName}，以后点一次即可同步。');
    } catch (error) {
      if (mounted) showAppSnack(context, '选择文件夹失败：$error', error: true);
    }
  }

  Future<void> _syncNow() async {
    if (_syncBusy) return;
    final folder = _syncFolder;
    if (folder == null) {
      showAppSnack(context, '请先选择 Syncthing 共享文件夹。', error: true);
      return;
    }
    setState(() => _syncBusy = true);
    try {
      final summary = await ref
          .read(syncServiceProvider)
          .sync(folderPath: folder.path, folderLabel: folder.displayName);
      refreshStudyData(ref);
      if (!mounted || summary == null) return;
      showAppSnack(
        context,
        '同步完成：新增 ${summary.questions} 题、'
        '${summary.attempts} 条答题记录、'
        '${summary.reviewItems} 条错题进度。',
      );
    } on SyncException catch (error) {
      if (mounted) showAppSnack(context, error.message, error: true);
    } catch (error) {
      if (mounted) showAppSnack(context, '同步失败：$error', error: true);
    } finally {
      if (mounted) setState(() => _syncBusy = false);
    }
  }

  Future<void> _exportBackup() async {
    if (_backupBusy) return;
    setState(() => _backupBusy = true);
    try {
      final content = await ref.read(backupServiceProvider).exportJson();
      final stamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
      final uri = await FilePicker.saveFile(
        fileName: 'liti_backup_$stamp.json',
        bytes: Uint8List.fromList(utf8.encode(content)),
        mimeType: 'application/json',
        dialogTitle: '保存砺题学习备份',
      );
      if (uri != null && mounted) {
        showAppSnack(context, '备份已保存。文件包含题库、错题和学习记录，不包含 API Key。');
      }
    } catch (error) {
      if (mounted) showAppSnack(context, '导出失败：$error', error: true);
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _restoreBackup() async {
    if (_backupBusy) return;
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: '选择砺题备份文件',
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final raw = utf8.decode(bytes);
      final backup = ref.read(backupServiceProvider);
      final summary = await backup.inspectBackup(raw);
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('恢复备份会覆盖当前数据'),
          content: Text(
            '备份包含 ${summary.questions} 道题、${summary.papers} 套试卷、'
            '${summary.attempts} 条答题记录和 ${summary.reviewItems} 条错题复习记录。'
            '${summary.exportedAt == null ? '' : '\n导出时间：${DateFormat('yyyy-MM-dd HH:mm').format(summary.exportedAt!.toLocal())}'}'
            '\n\n恢复后，本机现有题库和学习记录会被替换，且无法撤销。'
            'AI Key 不在备份中，需要重新填写。是否继续？',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
              child: const Text('确认覆盖并恢复'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      setState(() => _backupBusy = true);
      await backup.restore(raw);
      await ref.read(settingsControllerProvider.notifier).load();
      refreshStudyData(ref);
      if (mounted) {
        showAppSnack(context, '备份已恢复。');
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (mounted) {
        showAppSnack(context, '恢复失败：$error', error: true);
        setState(() => _backupBusy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final data = ref.watch(analyticsProvider).valueOrNull;
    return SingleChildScrollView(
      controller: _scrollController,
      padding: const EdgeInsets.only(bottom: 32),
      child: PageContainer(
        maxWidth: 800,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SurfaceCard(
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionTitle(
                    title: '目标与节奏',
                    subtitle: '学习路径的推荐会根据这里的设置调整',
                  ),
                  const SizedBox(height: 18),
                  TextField(
                    controller: _examController,
                    decoration: const InputDecoration(
                      labelText: '目标考试',
                      hintText: '例如：国考、省考、事业单位',
                    ),
                  ),
                  const SizedBox(height: 14),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: _pickDate,
                      borderRadius: BorderRadius.circular(14),
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: '考试日期',
                          suffixIcon: Icon(Icons.event_outlined),
                        ),
                        child: Text(
                          DateFormat('yyyy年M月d日').format(_targetDate),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    '每天学习时长',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 9),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final minutes in const [15, 30, 45, 60, 90])
                        ChoiceChip(
                          label: Text('$minutes 分钟'),
                          selected: _dailyMinutes == minutes,
                          onSelected: (_) =>
                              setState(() => _dailyMinutes = minutes),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '每日目标题量',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        '$_dailyGoal 题',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: _dailyGoal.toDouble(),
                    min: 5,
                    max: 60,
                    divisions: 55,
                    label: '$_dailyGoal 题',
                    onChanged: (value) =>
                        setState(() => _dailyGoal = value.round()),
                  ),
                  Text(
                    '建议先保持每天 15–25 题，形成稳定节奏后再提高。',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.4),
                    ),
                  ),
                  const Divider(height: 30),
                  Text(
                    '外观',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 9),
                  SegmentedButton<ThemePreference>(
                    segments: const [
                      ButtonSegment(
                        value: ThemePreference.system,
                        label: Text('跟随系统'),
                      ),
                      ButtonSegment(
                        value: ThemePreference.light,
                        label: Text('浅色'),
                      ),
                      ButtonSegment(
                        value: ThemePreference.dark,
                        label: Text('深色'),
                      ),
                    ],
                    selected: {_theme},
                    showSelectedIcon: false,
                    onSelectionChanged: (values) =>
                        setState(() => _theme = values.first),
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: const Text('保存设置'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SurfaceCard(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  ActionTile(
                    icon: Icons.auto_awesome_rounded,
                    title: 'AI 解析设置',
                    subtitle: '接口、模型与 API Key',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const AiSettingsPage(),
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  ActionTile(
                    icon: Icons.upload_file_rounded,
                    title: '补充题库',
                    subtitle: '本地表格/PDF/Word 或在线题库源',
                    onTap: () async {
                      await Navigator.of(context).push<bool>(
                        MaterialPageRoute(builder: (_) => const ImportPage()),
                      );
                      refreshStudyData(ref);
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SurfaceCard(
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionTitle(
                    title: '数据与迁移',
                    subtitle: 'Windows 与安卓之间可通过完整备份手动迁移',
                  ),
                  const SizedBox(height: 14),
                  if (data != null)
                    Container(
                      padding: const EdgeInsets.all(13),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest.withValues(
                          alpha: 0.35,
                        ),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _dataStat(
                              context,
                              '${data.totalQuestions}',
                              '题目',
                            ),
                          ),
                          Expanded(
                            child: _dataStat(
                              context,
                              '${data.totalAttempts}',
                              '答题记录',
                            ),
                          ),
                          Expanded(
                            child: _dataStat(
                              context,
                              '${data.reviewEntries.length}',
                              '错题条目',
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 18),
                  const Divider(height: 1),
                  const SizedBox(height: 14),
                  const SectionTitle(
                    title: 'Syncthing 同步',
                    subtitle: '把同步文件放进 Syncthing 共享目录，电脑和手机互相合并数据',
                  ),
                  const SizedBox(height: 10),
                  if (_syncFolder == null) ...[
                    InfoBanner(
                      message:
                          '第一次使用，按三步走：\n'
                          '1. 电脑和手机都安装 Syncthing，并添加同一个共享文件夹；\n'
                          '2. 两端都等文件夹显示“已同步”；\n'
                          '3. 在这里选择该文件夹，之后只需点“一键同步”。',
                      icon: Icons.sync_rounded,
                      color: scheme.primary,
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _syncBusy ? null : _pickSyncFolder,
                      icon: const Icon(Icons.folder_shared_outlined),
                      label: const Text('选择 Syncthing 文件夹'),
                    ),
                  ] else ...[
                    Row(
                      children: [
                        const Icon(Icons.check_circle_rounded, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '已连接：${_syncFolder!.displayName}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _syncBusy ? null : _pickSyncFolder,
                          child: const Text('更换'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: _syncBusy ? null : _syncNow,
                      icon: _syncBusy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.sync_rounded),
                      label: Text(_syncBusy ? '正在同步…' : '一键同步'),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    '一键同步会合并两端的题库、答题记录和错题进度，不会整库覆盖，'
                    '也不包含 API Key。两端都打开应用并各点一次，数据才会合到一起。',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.45),
                      height: 1.7,
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Divider(height: 1),
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    onPressed: _backupBusy ? null : _exportBackup,
                    icon: _backupBusy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.ios_share_rounded),
                    label: const Text('导出完整备份'),
                  ),
                  const SizedBox(height: 10),
                  TextButton.icon(
                    onPressed: _backupBusy ? null : _restoreBackup,
                    icon: const Icon(Icons.restore_rounded),
                    label: const Text('从备份恢复（覆盖本机数据）'),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '备份为 JSON 文件，包含题库、试卷、答题记录和错题复习计划。'
                    'API Key 存储在系统安全存储中，不会写入备份。',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.42),
                      height: 1.7,
                    ),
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
                  const SectionTitle(title: '隐私说明'),
                  const SizedBox(height: 10),
                  Text(
                    '砺题默认不联网，题库、学习记录与设置均保存在本机。'
                    '只有在你主动点击 AI 补全时，题目内容才会发送到你配置的 AI 接口。'
                    '应用不包含自建账号或云端同步服务。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.55),
                      height: 1.75,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '砺题 · v1.4.0',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.32),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dataStat(BuildContext context, String value, String label) {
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
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurface
                .withValues(alpha: 0.42),
          ),
        ),
      ],
    );
  }
}
