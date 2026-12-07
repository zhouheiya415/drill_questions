import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/utils.dart';
import '../core/widgets.dart';
import '../data/ai_service.dart';
import '../data/document_ai_import_service.dart';
import '../data/import_service.dart';
import '../data/knowledge_list_service.dart';
import '../data/models.dart';
import '../providers.dart';
import 'ai_settings_page.dart';
import 'import_preview_card.dart';

class KnowledgeListPage extends ConsumerStatefulWidget {
  const KnowledgeListPage({super.key});

  @override
  ConsumerState<KnowledgeListPage> createState() => _KnowledgeListPageState();
}

class _KnowledgeListPageState extends ConsumerState<KnowledgeListPage> {
  KnowledgeListParseResult? _parsed;
  List<KnowledgePointCoverage> _coverage = const [];
  final _selectedKeys = <String>{};
  ImportPreview? _preview;
  bool _parsing = false;
  bool _saving = false;
  bool _generating = false;
  bool _importing = false;
  int _done = 0;
  int _total = 0;
  int _countPerPoint = 3;
  String? _error;
  String? _status;
  String? _notice;

  bool get _busy => _parsing || _saving || _generating || _importing;

  List<KnowledgePointCoverage> get _selectedCoverage => [
    for (final item in _coverage)
      if (item.missing && _selectedKeys.contains(item.key)) item,
  ];

  int get _missingCount => _coverage.where((item) => item.missing).length;

  int get _coveredCount => _coverage.where((item) => !item.missing).length;

  int get _newCount => _coverage.where((item) => item.existing == null).length;

  int get _totalQuestions => _selectedCoverage.length * _countPerPoint;

  void _resetAll() {
    if (_busy) return;
    setState(() {
      _parsed = null;
      _coverage = const [];
      _selectedKeys.clear();
      _preview = null;
      _error = null;
      _status = null;
      _notice = null;
      _done = 0;
      _total = 0;
    });
  }

  Future<({AiConfig config, String apiKey})?> _ensureAiReady() async {
    final repository = ref.read(aiConfigRepositoryProvider);
    var config = await repository.loadConfig();
    var key = await repository.loadApiKey();
    if (config.isConfigured && key != null && key.trim().isNotEmpty) {
      return (config: config, apiKey: key.trim());
    }
    if (!mounted) return null;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('需要先配置 AI'),
        content: const Text(
          '知识清单整理和按知识点出题都需要调用你配置的 OpenAI 兼容接口。'
          'API Key 保存在系统安全存储中，不会写入备份。',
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
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const AiSettingsPage()));
      if (!mounted) return null;
      config = await repository.loadConfig();
      key = await repository.loadApiKey();
      if (config.isConfigured && key != null && key.trim().isNotEmpty) {
        return (config: config, apiKey: key.trim());
      }
    }
    return null;
  }

  Future<void> _pickFile() async {
    if (_busy) return;
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: '选择知识清单文件',
        type: FileType.custom,
        allowedExtensions: const [
          'xlsx',
          'csv',
          'pdf',
          'docx',
          'txt',
          'md',
          'markdown',
        ],
      );
      if (file == null) return;
      final lower = file.name.toLowerCase();
      final isTable = lower.endsWith('.xlsx') || lower.endsWith('.csv');
      setState(() {
        _parsed = null;
        _coverage = const [];
        _selectedKeys.clear();
        _preview = null;
        _error = null;
        _status = isTable ? '正在解析知识清单表格…' : '正在提取文档文字…';
        _notice = null;
        _done = 0;
        _total = 0;
        _parsing = true;
      });
      final bytes = await file.readAsBytes();
      final service = ref.read(knowledgeListServiceProvider);

      if (isTable) {
        final parsed = await service.parseTable(
          fileName: file.name,
          bytes: bytes,
        );
        await _applyParsed(parsed);
        return;
      }

      final ready = await _ensureAiReady();
      if (ready == null || !mounted) return;
      final document = await ref
          .read(documentTextExtractorProvider)
          .extract(fileName: file.name, bytes: bytes);
      if (!mounted) return;
      final chunks = DocumentAiImportService.splitIntoChunks(document.text);
      if (chunks.length > KnowledgeListService.maxFreeTextChunks) {
        throw KnowledgeListException(
          '文档约 ${document.characterCount} 字，会拆成 ${chunks.length} 段，'
          '超过知识清单整理上限 ${KnowledgeListService.maxFreeTextChunks} 段。'
          '请先拆分文件。',
        );
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('用 AI 整理这份知识清单？'),
          content: SingleChildScrollView(
            child: Text(
              '文件：${document.fileName}\n'
              '文字：约 ${document.characterCount} 字'
              '${document.pageCount != null ? ' · ${document.pageCount} 页' : ''}\n'
              '预计调用 AI：${chunks.length} 次\n\n'
              '文档内容会发送到你配置的 AI 接口，可能产生相应模型费用。'
              'AI 只负责整理知识点，不会直接写题库；整理后你还能核对清单。',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('开始整理'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      setState(() {
        _status = 'AI 正在整理知识清单…';
        _done = 0;
        _total = chunks.length;
      });
      final parsed = await service.parseFreeText(
        fileName: file.name,
        text: document.text,
        config: ready.config,
        apiKey: ready.apiKey,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _done = done;
            _total = total;
            _status = 'AI 正在整理第 $done/$total 段清单…';
          });
        },
      );
      await _applyParsed(parsed);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = _messageOf(error));
    } on KnowledgeListException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on AiServiceException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) setState(() => _error = _messageOf(error));
    } finally {
      if (mounted) {
        setState(() {
          _parsing = false;
          _status = null;
        });
      }
    }
  }

  Future<void> _applyParsed(KnowledgeListParseResult parsed) async {
    final coverage = await ref
        .read(knowledgeListServiceProvider)
        .cover(parsed.points);
    if (!mounted) return;
    final missing = coverage.where((item) => item.missing).toList();
    final selected = missing
        .take(KnowledgeListService.maxPointsPerRun)
        .map((item) => item.key)
        .toSet();
    setState(() {
      _parsed = parsed;
      _coverage = coverage;
      _selectedKeys
        ..clear()
        ..addAll(selected);
      _done = 0;
      _total = 0;
      _notice = parsed.warnings.isEmpty
          ? null
          : 'AI 整理时有 ${parsed.warnings.length} 段未完全成功：'
                '${parsed.warnings.take(2).join('；')}';
      _status = null;
    });
  }

  Future<void> _togglePoint(KnowledgePointCoverage item, bool selected) async {
    if (_busy || !item.missing) return;
    if (selected &&
        _selectedKeys.length >= KnowledgeListService.maxPointsPerRun) {
      showAppSnack(
        context,
        '每次最多选择 ${KnowledgeListService.maxPointsPerRun} 个知识点，请分批补题。',
        error: true,
      );
      return;
    }
    setState(() {
      if (selected) {
        _selectedKeys.add(item.key);
      } else {
        _selectedKeys.remove(item.key);
      }
    });
  }

  void _toggleAllMissing() {
    if (_busy) return;
    final missing = _coverage.where((item) => item.missing).toList();
    final target = missing.take(KnowledgeListService.maxPointsPerRun).toList();
    final allSelected =
        target.isNotEmpty &&
        target.every((item) => _selectedKeys.contains(item.key));
    setState(() {
      _selectedKeys.clear();
      if (!allSelected) {
        _selectedKeys.addAll(target.map((item) => item.key));
        if (missing.length > KnowledgeListService.maxPointsPerRun) {
          _notice =
              '缺题知识点较多，本次已选前 ${KnowledgeListService.maxPointsPerRun} 个；'
              '导入后可再次打开继续补。';
        }
      }
    });
  }

  Future<void> _start({required bool saveOnly}) async {
    if (_busy) return;
    final parsed = _parsed;
    if (parsed == null || _coverage.isEmpty) return;
    final selected = _selectedCoverage;
    if (!saveOnly) {
      if (selected.isEmpty) {
        showAppSnack(context, '请先勾选要补题的知识点。', error: true);
        return;
      }
      if (selected.length > KnowledgeListService.maxPointsPerRun) {
        showAppSnack(context, '每次最多选择 10 个知识点。', error: true);
        return;
      }
      if (_totalQuestions > KnowledgeListService.maxQuestionsPerRun) {
        showAppSnack(
          context,
          '本次将生成 $_totalQuestions 道题，超过单次上限 '
          '${KnowledgeListService.maxQuestionsPerRun} 题，请减少题量或知识点。',
          error: true,
        );
        return;
      }
      final ready = await _ensureAiReady();
      if (ready == null || !mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('保存清单并补题？'),
          content: SingleChildScrollView(
            child: Text(
              '清单：${_coverage.length} 个知识点'
              '${_newCount > 0 ? '，新增 $_newCount 个' : ''}\n'
              '已有题：$_coveredCount 个\n'
              '本次补题：${selected.length} 个知识点 × $_countPerPoint 题'
              ' = $_totalQuestions 题\n'
              '预计调用 AI：${selected.length} 次\n\n'
              '知识点会先保存到本地清单；AI 生成题目后仍会先显示预览，'
              '确认后才写入题库。题目是 AI 原创模拟题，不是历年真题。',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('开始补题'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;

      setState(() {
        _saving = true;
        _error = null;
        _notice = null;
        _preview = null;
        _status = '正在保存知识清单…';
      });
      try {
        await ref.read(knowledgeListServiceProvider).saveChecklist(_coverage);
        refreshStudyData(ref);
        final updated = await ref
            .read(knowledgeListServiceProvider)
            .cover(parsed.points);
        if (!mounted) return;
        final stillSelected = _selectedKeys.toSet();
        setState(() {
          _coverage = updated;
          _selectedKeys
            ..clear()
            ..addAll(
              updated
                  .where(
                    (item) => item.missing && stillSelected.contains(item.key),
                  )
                  .map((item) => item.key),
            );
          _saving = false;
          _generating = true;
          _done = 0;
          _total = _selectedCoverage.length;
          _status = 'AI 正在补题…';
        });
        final result = await ref
            .read(knowledgeListServiceProvider)
            .generateMissing(
              selected: _selectedCoverage,
              countPerPoint: _countPerPoint,
              config: ready.config,
              apiKey: ready.apiKey,
              onProgress: (done, total) {
                if (!mounted) return;
                setState(() {
                  _done = done;
                  _total = total;
                  _status = 'AI 正在补题 $done/$total 个知识点…';
                });
              },
            );
        if (!mounted) return;
        setState(() {
          _preview = result.preview;
          _generating = false;
          _status = null;
          _notice = result.failedPoints == 0
              ? '生成 ${result.preview.validCount} 道可用题，请核对后导入。'
              : '完成 ${result.aiCalls - result.failedPoints}/${result.aiCalls} 个知识点；'
                    '${result.failedPoints} 个失败：${result.pointErrors.take(2).join('；')}';
        });
      } catch (error) {
        if (mounted) {
          setState(() {
            _saving = false;
            _generating = false;
            _status = null;
            _error = _messageOf(error);
          });
        }
      }
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('仅保存知识清单？'),
        content: Text(
          '将把清单中的 ${_coverage.length} 个知识点保存到本地'
          '${_newCount > 0 ? '，其中新增 $_newCount 个' : ''}。'
          '不会调用 AI，也不会生成题目。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('保存清单'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
      _status = '正在保存知识清单…';
    });
    try {
      await ref.read(knowledgeListServiceProvider).saveChecklist(_coverage);
      refreshStudyData(ref);
      final updated = await ref
          .read(knowledgeListServiceProvider)
          .cover(parsed.points);
      if (!mounted) return;
      setState(() {
        _coverage = updated;
        _saving = false;
        _status = null;
        _notice = '知识清单已保存，共 ${updated.length} 个知识点。';
      });
      showAppSnack(context, '知识清单已保存。');
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _status = null;
          _error = _messageOf(error);
        });
      }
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
          title: const Text('知识清单补题导入完成'),
          content: Text(
            '成功导入 ${result.importedQuestions} 道题。'
            '${result.duplicateCount > 0 ? '\n已跳过 ${result.duplicateCount} 道重复题。' : ''}'
            '\n\n清单中的知识点已经保存在本地。'
            '这些题是 AI 根据知识点原创的模拟题，不是真题，请核对后再使用。',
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
      if (mounted) showAppSnack(context, '导入失败：$error', error: true);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('知识清单补题')),
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyO, control: true): () {
            _pickFile();
          },
        },
        child: Focus(
          autofocus: true,
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: PageContainer(
                maxWidth: 880,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    InfoBanner(
                      message:
                          '上传 Excel/CSV 知识清单可直接解析；Word/PDF/TXT/Markdown 会先由 AI 整理成知识点。'
                          '只给没有题的知识点补 AI 原创题，导入前仍会预览。',
                      icon: Icons.checklist_rtl_rounded,
                      color: scheme.primary,
                    ),
                    if (Theme.of(context).platform ==
                        TargetPlatform.windows) ...[
                      const SizedBox(height: 8),
                      Text(
                        '快捷键：Ctrl+O 选择知识清单文件',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurface.withValues(alpha: 0.38),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    _SourceCard(
                      parsed: _parsed,
                      busy: _busy,
                      onPick: _pickFile,
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      SurfaceCard(
                        child: Text(
                          _error!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.error,
                            height: 1.6,
                          ),
                        ),
                      ),
                    ],
                    if (_notice != null) ...[
                      const SizedBox(height: 14),
                      InfoBanner(
                        message: _notice!,
                        icon: Icons.info_outline_rounded,
                        color: scheme.secondary,
                      ),
                    ],
                    if (_busy && _status != null) ...[
                      const SizedBox(height: 14),
                      _ProgressCard(
                        status: _status!,
                        done: _done,
                        total: _total,
                      ),
                    ],
                    if (_parsed != null) ...[
                      const SizedBox(height: 18),
                      _buildCoverage(context),
                      const SizedBox(height: 14),
                      _buildSettings(context),
                      if (_preview != null) ...[
                        const SizedBox(height: 18),
                        ImportPreviewCard(
                          preview: _preview!,
                          importing: _importing,
                          origin: '知识清单 · ${_parsed!.sourceLabel}',
                          onPickAgain: _resetAll,
                          onImport: _import,
                        ),
                        const SizedBox(height: 14),
                        _GeneratedQuestionPreview(
                          questions: _preview!.questions,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCoverage(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final catalog = ref.watch(contentCatalogProvider);
    final selected = _selectedCoverage.length;
    final height = (_coverage.length * 66.0).clamp(120.0, 360.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          title: '知识点覆盖',
          subtitle: '只有显示“缺题”的知识点才能补题；已有题的会自动跳过',
          trailing: TextButton(
            onPressed: _busy ? null : _toggleAllMissing,
            child: const Text('全选缺题'),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            AppPill(label: '清单 ${_coverage.length} 个', color: scheme.primary),
            AppPill(label: '缺题 $_missingCount 个', color: scheme.secondary),
            AppPill(
              label: '已有题 $_coveredCount 个',
              color: scheme.primary.withValues(alpha: 0.65),
            ),
            if (_newCount > 0)
              AppPill(label: '新增知识点 $_newCount 个', color: scheme.tertiary),
            if (selected > 0)
              AppPill(label: '本次选中 $selected 个', color: scheme.secondary),
          ],
        ),
        const SizedBox(height: 10),
        SurfaceCard(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
          child: SizedBox(
            height: height,
            child: ListView.separated(
              itemCount: _coverage.length,
              separatorBuilder: (_, _) => Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.55),
              ),
              itemBuilder: (context, index) {
                final item = _coverage[index];
                final module = catalog.moduleById(item.moduleId);
                final subtitle = [
                  module?.name ?? item.moduleId,
                  if (item.point.summary.trim().isNotEmpty) item.point.summary,
                ].join(' · ');
                return CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: item.missing && _selectedKeys.contains(item.key),
                  onChanged: _busy
                      ? null
                      : item.missing
                      ? (value) => _togglePoint(item, value == true)
                      : null,
                  title: Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurface.withValues(alpha: 0.45),
                    ),
                  ),
                  secondary: AppPill(
                    label: item.missing
                        ? (item.existing == null ? '新增 · 缺题' : '缺题')
                        : '已有 ${item.availableQuestions} 题',
                    dense: true,
                    color: item.missing ? scheme.secondary : scheme.primary,
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSettings(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selected = _selectedCoverage.length;
    final overLimit = _totalQuestions > KnowledgeListService.maxQuestionsPerRun;
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionTitle(
            title: '补题设置',
            subtitle: '只补当前没有题的知识点；已有题的知识点不会重复生成',
          ),
          const SizedBox(height: 12),
          Text(
            '每个知识点生成题数',
            style: theme.textTheme.labelMedium?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.62),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final count in const [1, 3, 5])
                ChoiceChip(
                  label: Text('$count 题'),
                  selected: _countPerPoint == count,
                  onSelected: _busy
                      ? null
                      : (_) => setState(() => _countPerPoint = count),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            selected == 0
                ? '尚未选择缺题知识点。'
                : '本次：$selected 个知识点 × $_countPerPoint 题 = $_totalQuestions 题；'
                      '预计 AI 调用 $selected 次。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: overLimit
                  ? scheme.error
                  : scheme.onSurface.withValues(alpha: 0.58),
              height: 1.6,
            ),
          ),
          if (overLimit) ...[
            const SizedBox(height: 6),
            Text(
              '单次最多 ${KnowledgeListService.maxQuestionsPerRun} 题，请减少知识点或题量。',
              style: theme.textTheme.labelSmall?.copyWith(color: scheme.error),
            ),
          ],
          if (_preview != null) ...[
            const SizedBox(height: 8),
            Text(
              '请先在下方预览中确认导入，或点击“重新选择”换一份清单。',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurface.withValues(alpha: 0.48),
              ),
            ),
          ],
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: _busy || selected == 0 || overLimit || _preview != null
                ? null
                : () => _start(saveOnly: false),
            icon: _saving || _generating
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.auto_awesome_rounded),
            label: Text(_generating ? 'AI 正在补题…' : '保存清单并补题'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy || _preview != null
                ? null
                : () => _start(saveOnly: true),
            icon: const Icon(Icons.playlist_add_check_rounded),
            label: const Text('仅保存清单'),
          ),
        ],
      ),
    );
  }

  String _messageOf(Object error) {
    final text = error.toString();
    if (text.startsWith('FormatException: ')) {
      return text.substring('FormatException: '.length);
    }
    return text;
  }
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({
    required this.parsed,
    required this.busy,
    required this.onPick,
  });

  final KnowledgeListParseResult? parsed;
  final bool busy;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SoftIcon(
            icon: Icons.checklist_rtl_rounded,
            size: 46,
            radius: 14,
          ),
          const SizedBox(height: 12),
          Text(
            parsed == null ? '上传知识清单' : '已读取 ${parsed!.sourceLabel}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            parsed == null
                ? '支持 Excel/CSV 表格，或 Word、PDF、TXT、Markdown 文档。'
                : '共 ${parsed!.points.length} 个知识点，可重新选择文件替换当前清单。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.55),
              height: 1.7,
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: busy ? null : onPick,
            icon: const Icon(Icons.folder_open_outlined),
            label: Text(parsed == null ? '选择知识清单文件' : '重新选择清单'),
          ),
        ],
      ),
    );
  }
}

class _ProgressCard extends StatelessWidget {
  const _ProgressCard({
    required this.status,
    required this.done,
    required this.total,
  });

  final String status;
  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  status,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.65),
                  ),
                ),
              ),
            ],
          ),
          if (total > 0) ...[
            const SizedBox(height: 10),
            ThinProgressBar(value: done / total),
          ],
        ],
      ),
    );
  }
}

class _GeneratedQuestionPreview extends StatelessWidget {
  const _GeneratedQuestionPreview({required this.questions});

  final List<Question> questions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (questions.isEmpty) return const SizedBox.shrink();
    final shown = questions.take(8).toList();
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionTitle(
            title: '生成题目预览',
            subtitle: '仅显示前 8 题；AI 原创模拟题，导入前请核对题干、答案和解析',
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < shown.length; i++)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 10),
              title: Text(
                '${i + 1}. ${shown[i].stem}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  height: 1.5,
                ),
              ),
              subtitle: Text(
                '答案 ${shown[i].answer} · ${shown[i].tags.join(' / ')}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurface.withValues(alpha: 0.45),
                ),
              ),
              children: [
                for (final option in shown[i].options)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '${option.key}. ${option.text}',
                      style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                    ),
                  ),
                if (shown[i].explanation.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      '解析：${shown[i].explanation}',
                      maxLines: 6,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.62),
                        height: 1.6,
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
