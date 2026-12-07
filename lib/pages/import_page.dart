import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/utils.dart';
import '../core/widgets.dart';
import '../data/ai_service.dart';
import '../data/document_ai_import_service.dart';
import '../data/document_text_extractor.dart';
import '../data/import_service.dart';
import '../data/models.dart';
import '../data/online_source_service.dart';
import '../providers.dart';
import 'ai_settings_page.dart';
import 'import_preview_card.dart';
import 'knowledge_list_page.dart';
import 'web_question_page.dart';

class ImportPage extends ConsumerStatefulWidget {
  const ImportPage({super.key});

  @override
  ConsumerState<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends ConsumerState<ImportPage> {
  final _customUrlController = TextEditingController();
  int _tab = 0;
  ImportPreview? _preview;
  ExtractedDocument? _document;
  bool _parsing = false;
  bool _importing = false;
  bool _extracting = false;
  bool _aiParsing = false;
  int _aiDone = 0;
  int _aiTotal = 0;
  bool _onlineFetching = false;
  String? _error;
  String? _previewOrigin = '';
  String? _aiNotice;
  String? _onlineStatus;

  bool get _busy =>
      _parsing || _importing || _extracting || _aiParsing || _onlineFetching;

  @override
  void dispose() {
    _customUrlController.dispose();
    super.dispose();
  }

  void _clearPreview() {
    _preview = null;
    _previewOrigin = '';
    _aiNotice = null;
  }

  Future<void> _pickFile() async {
    if (_busy) return;
    try {
      final file = await FilePicker.pickFile(
        dialogTitle: '选择题库或资料文件',
        type: FileType.custom,
        allowedExtensions: const [
          'xlsx',
          'csv',
          'json',
          'pdf',
          'docx',
          'doc',
          'txt',
          'md',
          'markdown',
        ],
      );
      if (file == null) return;
      final lower = file.name.toLowerCase();
      final isTable =
          lower.endsWith('.xlsx') ||
          lower.endsWith('.csv') ||
          lower.endsWith('.json');
      setState(() {
        _error = null;
        _clearPreview();
        _document = null;
        _onlineStatus = null;
        _parsing = isTable;
        _extracting = !isTable;
      });
      final bytes = await file.readAsBytes();
      if (isTable) {
        final preview = await ref
            .read(importServiceProvider)
            .parseFile(fileName: file.name, bytes: bytes);
        if (!mounted) return;
        setState(() {
          _preview = preview;
          _previewOrigin = '本地文件 · ${file.name}';
        });
      } else {
        final extracted = await ref
            .read(documentTextExtractorProvider)
            .extract(fileName: file.name, bytes: bytes);
        if (!mounted) return;
        setState(() => _document = extracted);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) {
        setState(() {
          _parsing = false;
          _extracting = false;
        });
      }
    }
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
        title: const Text('需要先配置 AI 解析'),
        content: const Text(
          'PDF、Word、TXT、Markdown 是自由文本，需要调用你配置的 OpenAI 兼容模型，'
          '把它们整理成带选项和答案的题目。解析前会展示预览，确认后才会写进题库。',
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

  Future<void> _parseDocumentWithAi() async {
    final document = _document;
    if (document == null || _busy) return;
    final service = ref.read(documentAiImportServiceProvider);
    final chunks = DocumentAiImportService.splitIntoChunks(document.text);
    if (chunks.length > DocumentAiImportService.maxChunks) {
      showAppSnack(
        context,
        '资料约 ${document.characterCount} 字，需要拆成 ${chunks.length} 段，'
        '超过单次上限 ${DocumentAiImportService.maxChunks} 段。请先拆分文件。',
        error: true,
      );
      return;
    }
    final ready = await _ensureAiReady();
    if (ready == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('开始解析资料？'),
        content: Text(
          '文件：${document.fileName}\n'
          '文字：约 ${document.characterCount} 字'
          '${document.pageCount != null ? ' · ${document.pageCount} 页' : ''}\n'
          '预计调用 AI：${chunks.length} 次\n\n'
          '资料内容会发送到你配置的 AI 接口，可能产生相应模型费用。'
          'AI 解析后仍需你预览确认，不会直接写入题库。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('开始解析'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _aiParsing = true;
      _aiDone = 0;
      _aiTotal = chunks.length;
      _error = null;
    });
    try {
      final result = await service.parseDocument(
        document: document,
        config: ready.config,
        apiKey: ready.apiKey,
        catalog: ref.read(contentCatalogProvider),
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _aiDone = done;
            _aiTotal = total;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _preview = result.preview;
        _previewOrigin = 'AI 解析 · ${document.fileName}';
        _document = null;
        _aiNotice = result.failedChunks == 0
            ? 'AI 已完成 ${result.chunkCount} 段文本解析，请仔细核对题干、选项和答案。'
            : '解析完成 ${result.chunkCount - result.failedChunks}/${result.chunkCount} 段，'
                  '失败段落：${result.chunkErrors.take(2).join('；')}';
      });
      if (result.preview.validCount == 0) {
        showAppSnack(
          context,
          'AI 没有提取出可导入的完整题目，请检查资料是否包含答案，或换用更强的模型。',
          error: true,
        );
      }
    } on DocumentAiImportException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    } on AiServiceException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (error) {
      if (mounted) setState(() => _error = '资料解析失败：$error');
    } finally {
      if (mounted) setState(() => _aiParsing = false);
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

  Future<bool> _confirmOnlineSource(OnlineSourceDefinition source) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('获取「${source.title}」？'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(source.description),
              const SizedBox(height: 12),
              Text('题量：${source.expectedQuestions}'),
              Text('覆盖：${source.coverage}'),
              Text('许可：${source.license}'),
              if (source.warning != null) ...[
                const SizedBox(height: 10),
                Text(
                  source.warning!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 10),
              const Text(
                '该操作会从公开源下载题目到本机。请仅用于个人学习，'
                '不要再次分发题包；导入前会显示预览。',
              ),
              const SizedBox(height: 10),
              SelectableText(
                source.sourcePage,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('同意并获取'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _fetchBuiltin(OnlineSourceDefinition source) async {
    if (_busy) return;
    if (!await _confirmOnlineSource(source)) return;
    setState(() {
      _onlineFetching = true;
      _onlineStatus = '准备获取 ${source.title}…';
      _error = null;
      _clearPreview();
    });
    try {
      final preview = await ref
          .read(onlineSourceServiceProvider)
          .fetchBuiltin(
            source,
            onProgress: (message) {
              if (mounted) setState(() => _onlineStatus = message);
            },
          );
      if (!mounted) return;
      setState(() {
        _preview = preview;
        _previewOrigin = '在线题库 · ${source.title}';
        _onlineStatus =
            '已读取 ${preview.sourceRows} 行，可导入 ${preview.validCount} 题。';
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) setState(() => _onlineFetching = false);
    }
  }

  Future<void> _fetchCustomUrl() async {
    if (_busy) return;
    final url = _customUrlController.text.trim();
    if (url.isEmpty) {
      showAppSnack(context, '请先填写自定义题库 URL。', error: true);
      return;
    }
    setState(() {
      _onlineFetching = true;
      _onlineStatus = '正在获取自定义题库…';
      _error = null;
      _clearPreview();
    });
    try {
      final preview = await ref
          .read(onlineSourceServiceProvider)
          .fetchCustomUrl(
            url,
            onProgress: (message) {
              if (mounted) setState(() => _onlineStatus = message);
            },
          );
      if (!mounted) return;
      setState(() {
        _preview = preview;
        _previewOrigin = '自定义在线源';
        _onlineStatus =
            '已读取 ${preview.sourceRows} 行，可导入 ${preview.validCount} 题。';
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted) setState(() => _onlineFetching = false);
    }
  }

  void _changeTab(int value) {
    if (_busy || value == _tab) return;
    setState(() {
      _tab = value;
      _document = null;
      _clearPreview();
      _error = null;
      _onlineStatus = null;
    });
  }

  void _openFileShortcut() {
    if (_busy) return;
    if (_tab != 0) _changeTab(0);
    _pickFile();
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
        title: const Text('补充题库'),
        actions: [
          if (_tab == 0)
            TextButton.icon(
              onPressed: _busy ? null : _downloadTemplate,
              icon: const Icon(Icons.download_outlined, size: 17),
              label: const Text('下载模板'),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.digit1, control: true): () =>
              _changeTab(0),
          const SingleActivator(LogicalKeyboardKey.digit2, control: true): () =>
              _changeTab(1),
          const SingleActivator(LogicalKeyboardKey.keyO, control: true):
              _openFileShortcut,
        },
        child: Focus(
          autofocus: true,
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 32),
              child: PageContainer(
                maxWidth: 880,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(
                          value: 0,
                          icon: Icon(Icons.folder_open_outlined, size: 18),
                          label: Text('本地文件'),
                        ),
                        ButtonSegment(
                          value: 1,
                          icon: Icon(Icons.cloud_download_outlined, size: 18),
                          label: Text('在线题库'),
                        ),
                      ],
                      selected: {_tab},
                      showSelectedIcon: false,
                      onSelectionChanged: _busy
                          ? null
                          : (values) => _changeTab(values.first),
                    ),
                    if (Theme.of(context).platform ==
                        TargetPlatform.windows) ...[
                      const SizedBox(height: 8),
                      Text(
                        '快捷键：Ctrl+1 本地文件 · Ctrl+2 在线题库 · Ctrl+O 选择文件',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurface.withValues(alpha: 0.38),
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    if (_tab == 0)
                      _buildLocalTab(context)
                    else
                      _buildOnlineTab(context),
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
                      if (_aiNotice != null) ...[
                        InfoBanner(
                          message: _aiNotice!,
                          icon: Icons.auto_awesome_rounded,
                          color: scheme.secondary,
                        ),
                        const SizedBox(height: 12),
                      ],
                      ImportPreviewCard(
                        preview: preview,
                        importing: _importing,
                        onImport: _import,
                        onPickAgain: _tab == 0 && !_aiParsing
                            ? _pickFile
                            : null,
                        origin: _previewOrigin,
                      ),
                    ],
                    if (_tab == 0) ...[
                      const SizedBox(height: 18),
                      const _FormatHelp(),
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

  Widget _buildLocalTab(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final document = _document;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InfoBanner(
          message:
              '表格/JSON 可直接导入。PDF、DOCX、TXT、Markdown 会先在本机提取文字，'
              '再调用你配置的 AI 整理成题目，导入前必须预览。扫描版 PDF 需要先做 OCR。',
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
                icon: Icons.drive_folder_upload_outlined,
                size: 52,
                radius: 16,
                color: scheme.primary,
              ),
              const SizedBox(height: 14),
              Text(
                '上传真题或学习资料',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '表格和 JSON 会直接校验并去重；PDF/Word/文本会经过 AI 结构化。'
                '题目答案必须来自原文，AI 不会猜答案；没有解析的题导入后仍可用 AI 补全。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurface.withValues(alpha: 0.52),
                  height: 1.7,
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _busy ? null : _pickFile,
                icon: _parsing || _extracting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.folder_open_outlined),
                label: Text(
                  _extracting ? '正在提取文档文字…' : (_parsing ? '正在解析表格…' : '选择文件'),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _busy ? null : _downloadTemplate,
                icon: const Icon(Icons.file_download_outlined),
                label: const Text('下载 Excel 模板'),
              ),
            ],
          ),
        ),
        if (document != null) ...[
          const SizedBox(height: 16),
          _DocumentCard(
            document: document,
            aiParsing: _aiParsing,
            aiDone: _aiDone,
            aiTotal: _aiTotal,
            enabled: !_busy,
            onPickAgain: _pickFile,
            onParse: _parseDocumentWithAi,
          ),
        ],
        const SizedBox(height: 18),
        SurfaceCard(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const SoftIcon(
                    icon: Icons.checklist_rtl_rounded,
                    size: 44,
                    radius: 13,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '知识清单补题',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '上传知识清单，只给没有题的知识点生成练习题',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurface.withValues(alpha: 0.45),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Excel/CSV 可直接解析模块和知识点；Word、PDF、TXT、Markdown '
                '会先由 AI 整理成清单。已有题的知识点自动跳过，生成内容先预览再导入。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurface.withValues(alpha: 0.58),
                  height: 1.7,
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        final navigator = Navigator.of(context);
                        final imported = await navigator.push<bool>(
                          MaterialPageRoute(
                            builder: (_) => const KnowledgeListPage(),
                          ),
                        );
                        if (imported == true && mounted) {
                          navigator.pop(true);
                        }
                      },
                icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
                label: const Text('打开知识清单补题'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildOnlineTab(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InfoBanner(
          message:
              '在线题库来自公开许可数据集，仅用于个人非商业学习。'
              '每次获取都会重新联网下载并去重，不会后台自动更新；导入前请核对答案。'
              '你也可以添加自己的 JSON/CSV/XLSX 题库包 URL。',
          icon: Icons.public_rounded,
          color: scheme.tertiary,
        ),
        const SizedBox(height: 18),
        SurfaceCard(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const SoftIcon(
                    icon: Icons.travel_explore_rounded,
                    size: 44,
                    radius: 13,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '网页 / 百科出题',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '搜索科普、百科，或粘贴公开网页，由 AI 生成常识题',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurface.withValues(alpha: 0.45),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '不是从题库抄题，而是根据文章内容生成 AI 原创模拟题。'
                '适合补充常识判断素材；生成后仍需核对事实。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurface.withValues(alpha: 0.58),
                  height: 1.7,
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _busy
                    ? null
                    : () async {
                        final navigator = Navigator.of(context);
                        final imported = await navigator.push<bool>(
                          MaterialPageRoute(
                            builder: (_) => const WebQuestionPage(),
                          ),
                        );
                        if (imported == true && mounted) {
                          navigator.pop(true);
                        }
                      },
                icon: const Icon(Icons.search_rounded, size: 18),
                label: const Text('打开网页出题'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const SectionTitle(title: '公开许可题库', subtitle: '下载后进入预览，不会直接改动题库'),
        const SizedBox(height: 12),
        for (final source in OnlineSourceService.builtinSources) ...[
          _OnlineSourceCard(
            source: source,
            busy: _onlineFetching || _importing || _aiParsing,
            onFetch: () => _fetchBuiltin(source),
          ),
          const SizedBox(height: 12),
        ],
        const SizedBox(height: 4),
        SurfaceCard(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle(
                title: '自定义在线源',
                subtitle: '支持 JSON / CSV / XLSX，字段需符合导入模板或 README 格式',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _customUrlController,
                enabled: !_busy,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '题库包 URL',
                  hintText: 'https://example.com/question-pack.json',
                  prefixIcon: Icon(Icons.link_rounded),
                  helperText: '请自行确认来源合法、允许个人学习使用',
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _busy ? null : _fetchCustomUrl,
                icon: const Icon(Icons.download_rounded),
                label: const Text('获取并预览'),
              ),
            ],
          ),
        ),
        if (_onlineFetching) ...[
          const SizedBox(height: 16),
          SurfaceCard(
            padding: const EdgeInsets.all(18),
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
                        _onlineStatus ?? '正在下载…',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const LinearProgressIndicator(minHeight: 4),
              ],
            ),
          ),
        ] else if (_onlineStatus != null) ...[
          const SizedBox(height: 12),
          Text(
            _onlineStatus!,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.45),
            ),
          ),
        ],
      ],
    );
  }
}

class _DocumentCard extends StatelessWidget {
  const _DocumentCard({
    required this.document,
    required this.aiParsing,
    required this.aiDone,
    required this.aiTotal,
    required this.enabled,
    required this.onPickAgain,
    required this.onParse,
  });

  final ExtractedDocument document;
  final bool aiParsing;
  final int aiDone;
  final int aiTotal;
  final bool enabled;
  final VoidCallback onPickAgain;
  final VoidCallback onParse;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SoftIcon(
                icon: document.kind == 'PDF'
                    ? Icons.picture_as_pdf_outlined
                    : Icons.description_outlined,
                color: scheme.secondary,
                size: 42,
                radius: 12,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      document.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${document.kind} · ${document.characterCount} 字'
                      '${document.pageCount != null ? ' · ${document.pageCount} 页' : ''}'
                      '${document.truncated ? ' · 已截断' : ''}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.45),
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: enabled ? onPickAgain : null,
                child: const Text('重新选择'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            constraints: const BoxConstraints(maxHeight: 170),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.32),
              borderRadius: BorderRadius.circular(12),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                document.text.length > 1600
                    ? '${document.text.substring(0, 1600)}\n…'
                    : document.text,
                style: theme.textTheme.bodySmall?.copyWith(height: 1.65),
              ),
            ),
          ),
          if (document.truncated) ...[
            const SizedBox(height: 10),
            Text(
              '文档较长，只保留了前 ${DocumentTextExtractor.maxCharacters} 个字符。',
              style: theme.textTheme.labelSmall?.copyWith(color: scheme.error),
            ),
          ],
          const SizedBox(height: 14),
          const InfoBanner(
            message:
                '下一步会按段落调用 AI 提取题干、选项和原文答案。'
                '建议把答案与题目放在同一段附近；AI 不会补猜跨段缺失的答案。',
            icon: Icons.auto_awesome_rounded,
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: enabled ? onParse : null,
            icon: aiParsing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.auto_awesome_rounded),
            label: Text(
              aiParsing ? 'AI 正在解析 $aiDone/$aiTotal…' : '用 AI 结构化并预览',
            ),
          ),
        ],
      ),
    );
  }
}

class _OnlineSourceCard extends StatelessWidget {
  const _OnlineSourceCard({
    required this.source,
    required this.busy,
    required this.onFetch,
  });

  final OnlineSourceDefinition source;
  final bool busy;
  final VoidCallback onFetch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isCeval = source.id.startsWith('ceval');
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SoftIcon(
                icon: isCeval
                    ? Icons.account_balance_outlined
                    : Icons.psychology_alt_outlined,
                color: isCeval ? scheme.tertiary : AppColors.ink,
                size: 44,
                radius: 13,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      source.title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${source.expectedQuestions} · ${source.coverage}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.45),
                      ),
                    ),
                  ],
                ),
              ),
              AppPill(label: '公开许可', color: AppColors.success, dense: true),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            source.description,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurface.withValues(alpha: 0.58),
              height: 1.7,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              AppPill(
                label: source.license,
                color: scheme.secondary,
                dense: true,
                outlined: true,
              ),
              AppPill(
                label: '仅个人非商业',
                color: scheme.tertiary,
                dense: true,
                outlined: true,
              ),
            ],
          ),
          if (source.warning != null) ...[
            const SizedBox(height: 10),
            Text(
              source.warning!,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurface.withValues(alpha: 0.48),
                height: 1.6,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  source.sourcePage,
                  maxLines: 1,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.primary.withValues(alpha: 0.65),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: busy ? null : onFetch,
                icon: const Icon(Icons.cloud_download_outlined, size: 18),
                label: const Text('获取并预览'),
              ),
            ],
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
            '· PDF/Word 资料会先提取文字，再由 AI 结构化；建议资料中包含答案。',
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
