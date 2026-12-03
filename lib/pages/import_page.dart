import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/utils.dart';
import '../core/widgets.dart';
import '../data/import_service.dart';
import '../providers.dart';

class ImportPage extends ConsumerStatefulWidget {
  const ImportPage({super.key});

  @override
  ConsumerState<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends ConsumerState<ImportPage> {
  ImportPreview? _preview;
  bool _parsing = false;
  bool _importing = false;
  String? _error;

  Future<void> _pickFile() async {
    if (_parsing || _importing) return;
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: '选择题库文件',
        type: FileType.custom,
        allowedExtensions: const ['xlsx', 'csv', 'json'],
      );
      if (file == null) return;
      setState(() {
        _parsing = true;
        _error = null;
        _preview = null;
      });
      final bytes = await file.readAsBytes();
      final preview = await ref
          .read(importServiceProvider)
          .parseFile(fileName: file.name, bytes: bytes);
      if (!mounted) return;
      setState(() => _preview = preview);
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) setState(() => _parsing = false);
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
          title: const Text('导入完成'),
          content: Text(
            '成功导入 ${result.importedQuestions} 道题、'
            '${result.importedPapers} 套试卷，新建 ${result.createdKnowledgePoints} 个知识点。'
            '${result.duplicateCount > 0 ? '\n已跳过 ${result.duplicateCount} 道重复题。' : ''}'
            '\n\n缺少解析的题目可在题库中筛选后调用 AI 批量补全。',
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
      if (mounted) {
        showAppSnack(context, '导入失败：$error', error: true);
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _downloadTemplate() async {
    try {
      final bytes = ref.read(importServiceProvider).buildTemplateBytes();
      final uri = await FilePicker.saveFile(
        fileName: '砺题_题库导入模板.xlsx',
        bytes: bytes,
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        dialogTitle: '保存题库导入模板',
      );
      if (uri != null && mounted) {
        showAppSnack(context, '模板已保存。');
      }
    } catch (error) {
      if (mounted) showAppSnack(context, '保存模板失败：$error', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final preview = _preview;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        title: const Text('导入题库'),
        actions: [
          TextButton.icon(
            onPressed: _downloadTemplate,
            icon: const Icon(Icons.download_outlined, size: 17),
            label: const Text('下载模板'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 32),
          child: PageContainer(
            maxWidth: 820,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InfoBanner(
                  message:
                      '支持 .xlsx、.csv 和 .json。CSV 请使用 UTF-8 编码。'
                      '题干、选项和答案是必填项；解析可以留空，导入后用 AI 补全。'
                      '重复题会按“模块 + 题干 + 选项”自动识别并跳过。',
                  icon: Icons.upload_file_rounded,
                  color: scheme.primary,
                ),
                const SizedBox(height: 18),
                SurfaceCard(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SoftIcon(
                        icon: Icons.cloud_upload_outlined,
                        size: 52,
                        radius: 16,
                        color: scheme.primary,
                      ),
                      const SizedBox(height: 14),
                      Text(
                        '把你的真题题库带进来',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '首版以文字与材料题为主。图片题可在 JSON 或表格中填写“图片URL”。'
                        'Excel 中可以设置“试卷名称”和“试卷时长”，自动生成套卷。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurface.withValues(alpha: 0.52),
                          height: 1.7,
                        ),
                      ),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        onPressed: _parsing ? null : _pickFile,
                        icon: _parsing
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.folder_open_outlined),
                        label: Text(_parsing ? '正在解析…' : '选择文件'),
                      ),
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: _downloadTemplate,
                        icon: const Icon(Icons.file_download_outlined),
                        label: const Text('先下载 Excel 模板'),
                      ),
                    ],
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 16),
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
                ],
                if (preview != null) ...[
                  const SizedBox(height: 18),
                  _PreviewCard(
                    preview: preview,
                    importing: _importing,
                    onImport: _import,
                    onPickAgain: _parsing ? null : _pickFile,
                  ),
                ],
                const SizedBox(height: 18),
                const _FormatHelp(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({
    required this.preview,
    required this.importing,
    required this.onImport,
    required this.onPickAgain,
  });

  final ImportPreview preview;
  final bool importing;
  final VoidCallback onImport;
  final VoidCallback? onPickAgain;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final errors = preview.issues;
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      preview.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '共读取 ${preview.sourceRows} 行',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.42),
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(onPressed: onPickAgain, child: const Text('重新选择')),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              AppPill(
                label: '可导入 ${preview.validCount} 题',
                color: AppColors.success,
              ),
              if (preview.papers.isNotEmpty)
                AppPill(
                  label: '${preview.papers.length} 套试卷',
                  color: scheme.primary,
                ),
              if (preview.newKnowledgePoints.isNotEmpty)
                AppPill(
                  label: '新建 ${preview.newKnowledgePoints.length} 个知识点',
                  color: scheme.secondary,
                ),
              if (preview.duplicateCount > 0)
                AppPill(
                  label: '跳过重复 ${preview.duplicateCount}',
                  color: scheme.onSurface.withValues(alpha: 0.5),
                ),
              if (errors.isNotEmpty)
                AppPill(label: '${errors.length} 行有问题', color: scheme.error),
            ],
          ),
          if (errors.isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: scheme.error.withValues(alpha: 0.045),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: scheme.error.withValues(alpha: 0.15)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '未导入的行',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: scheme.error,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  for (final issue in errors.take(12))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '· ${issue.label}',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.onSurface.withValues(alpha: 0.62),
                          height: 1.5,
                        ),
                      ),
                    ),
                  if (errors.length > 12)
                    Text(
                      '……还有 ${errors.length - 12} 条问题',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.45),
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: preview.canImport && !importing ? onImport : null,
            icon: importing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check_rounded),
            label: Text(importing ? '正在写入题库…' : '确认导入 ${preview.validCount} 题'),
          ),
        ],
      ),
    );
  }
}

class _FormatHelp extends StatelessWidget {
  const _FormatHelp();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final headers = [
      '模块',
      '知识点',
      '材料',
      '题干',
      '选项A',
      '选项B',
      '选项C',
      '选项D',
      '答案',
      '解析',
      '来源',
      '年份',
      '地区',
      '难度',
      '题型',
      '标签',
      '图片URL',
      '试卷名称',
      '试卷时长',
    ];
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionTitle(
            title: '字段说明',
            subtitle: '模块支持中文名或 verbal / quantitative 等 id',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final header in headers)
                AppPill(
                  label: header,
                  color: scheme.onSurface.withValues(alpha: 0.55),
                  dense: true,
                  outlined: true,
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '· 答案填 A、B、C、D；多选填 AB、ACD。\n'
            '· 难度为 1–5；题型可填 single / multiple。\n'
            '· 标签可用中文逗号、顿号或分号分隔。\n'
            '· 同一“试卷名称”的题目会按行顺序组成一套卷。\n'
            '· JSON 可参考 README 中的 questions / papers 结构。',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.55),
              height: 1.8,
            ),
          ),
        ],
      ),
    );
  }
}
