import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/utils.dart';
import '../core/widgets.dart';
import '../data/ai_service.dart';
import '../data/models.dart';
import '../providers.dart';

class AiSettingsPage extends ConsumerStatefulWidget {
  const AiSettingsPage({super.key});

  @override
  ConsumerState<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends ConsumerState<AiSettingsPage> {
  final _baseUrlController = TextEditingController();
  final _modelController = TextEditingController();
  final _keyController = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  bool _hasStoredKey = false;
  bool _enabled = false;
  String _preset = 'DeepSeek';

  static const _presets = <String, (String, String)>{
    'DeepSeek': ('https://api.deepseek.com/v1', 'deepseek-chat'),
    '通义千问': ('https://dashscope.aliyuncs.com/compatible-mode/v1', 'qwen-plus'),
    'Kimi': ('https://api.moonshot.cn/v1', 'moonshot-v1-8k'),
    'OpenAI': ('https://api.openai.com/v1', 'gpt-4o-mini'),
    '自定义': ('', ''),
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = ref.read(aiConfigRepositoryProvider);
    final config = await repo.loadConfig();
    final hasKey = await repo.hasApiKey();
    if (!mounted) return;
    _baseUrlController.text = config.baseUrl;
    _modelController.text = config.model;
    _enabled = config.enabled;
    _hasStoredKey = hasKey;
    var matchedPreset = '自定义';
    for (final entry in _presets.entries) {
      if (entry.value.$1 == config.baseUrl && entry.value.$2 == config.model) {
        matchedPreset = entry.key;
        break;
      }
    }
    _preset = matchedPreset;
    setState(() => _loading = false);
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _modelController.dispose();
    _keyController.dispose();
    super.dispose();
  }

  void _applyPreset(String? value) {
    if (value == null) return;
    setState(() {
      _preset = value;
      final preset = _presets[value];
      if (preset != null && value != '自定义') {
        _baseUrlController.text = preset.$1;
        _modelController.text = preset.$2;
      }
    });
  }

  Future<String?> _resolvedKey() async {
    if (_keyController.text.trim().isNotEmpty) {
      return _keyController.text.trim();
    }
    return ref.read(aiConfigRepositoryProvider).loadApiKey();
  }

  Future<void> _save({bool showMessage = true}) async {
    if (_busy) return;
    final baseUrl = _baseUrlController.text.trim();
    final model = _modelController.text.trim();
    if (baseUrl.isEmpty || model.isEmpty) {
      showAppSnack(context, '请填写接口地址和模型名。', error: true);
      return;
    }
    final uri = Uri.tryParse(baseUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      showAppSnack(context, '接口地址格式不正确。', error: true);
      return;
    }
    final key = await _resolvedKey();
    if (!mounted) return;
    if (_enabled && (key == null || key.trim().isEmpty)) {
      showAppSnack(context, '启用 AI 前请先填写 API Key。', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final config = AiConfig(
        baseUrl: baseUrl,
        model: model,
        enabled: _enabled,
      );
      await ref
          .read(aiConfigRepositoryProvider)
          .saveConfig(
            config,
            apiKey: _keyController.text.trim().isEmpty
                ? null
                : _keyController.text.trim(),
          );
      if (_keyController.text.trim().isNotEmpty) {
        _hasStoredKey = true;
        _keyController.clear();
      }
      ref.invalidate(aiConfigProvider);
      if (!mounted) return;
      if (showMessage) showAppSnack(context, 'AI 配置已保存。');
      setState(() {});
    } catch (error) {
      if (mounted) {
        showAppSnack(context, '保存失败：$error', error: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _test() async {
    if (_busy) return;
    final baseUrl = _baseUrlController.text.trim();
    final model = _modelController.text.trim();
    final key = await _resolvedKey();
    if (!mounted) return;
    if (baseUrl.isEmpty || model.isEmpty || key == null || key.isEmpty) {
      showAppSnack(context, '请先填写接口地址、模型和 API Key。', error: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(aiServiceProvider)
          .testConnection(
            config: AiConfig(baseUrl: baseUrl, model: model, enabled: true),
            apiKey: key,
          );
      if (mounted) {
        showAppSnack(context, '连接成功，模型已可调用。');
      }
    } on AiServiceException catch (error) {
      if (mounted) showAppSnack(context, error.message, error: true);
    } catch (error) {
      if (mounted) showAppSnack(context, '连接失败：$error', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearKey() async {
    await ref.read(aiConfigRepositoryProvider).clearApiKey();
    _hasStoredKey = false;
    if (mounted) {
      setState(() {});
      showAppSnack(context, '已清除本机保存的 API Key。');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 解析设置'),
        leading: IconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
      ),
      body: _loading
          ? const LoadingBlock(label: '正在读取 AI 配置…')
          : SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 32),
                child: PageContainer(
                  maxWidth: 780,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const InfoBanner(
                        message:
                            '题目自带解析时优先使用原有解析。只有缺失解析时才需要调用 AI。'
                            'API Key 保存在系统安全存储中，不写入题库数据库，也不会随备份导出。',
                        icon: Icons.shield_outlined,
                      ),
                      const SizedBox(height: 18),
                      SurfaceCard(
                        padding: const EdgeInsets.all(22),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const SectionTitle(
                              title: '接口配置',
                              subtitle: '支持 OpenAI 兼容的 /chat/completions 接口',
                            ),
                            const SizedBox(height: 20),
                            DropdownButtonFormField<String>(
                              initialValue: _preset,
                              decoration: const InputDecoration(
                                labelText: '服务商预设',
                              ),
                              items: _presets.keys
                                  .map(
                                    (key) => DropdownMenuItem(
                                      value: key,
                                      child: Text(key),
                                    ),
                                  )
                                  .toList(),
                              onChanged: _busy ? null : _applyPreset,
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              controller: _baseUrlController,
                              enabled: !_busy,
                              autocorrect: false,
                              keyboardType: TextInputType.url,
                              decoration: const InputDecoration(
                                labelText: '接口地址 Base URL',
                                hintText: 'https://api.example.com/v1',
                                helperText: '应用会自动追加 /chat/completions',
                              ),
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              controller: _modelController,
                              enabled: !_busy,
                              autocorrect: false,
                              decoration: const InputDecoration(
                                labelText: '模型名称',
                                hintText: 'model-name',
                              ),
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              controller: _keyController,
                              enabled: !_busy,
                              obscureText: true,
                              autocorrect: false,
                              enableSuggestions: false,
                              decoration: InputDecoration(
                                labelText: 'API Key',
                                hintText: _hasStoredKey
                                    ? '已在系统安全存储中，留空则不修改'
                                    : 'sk-…',
                                helperText:
                                    '本机保存的密钥状态：${_hasStoredKey ? '已保存' : '未保存'}',
                              ),
                            ),
                            if (_hasStoredKey)
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  onPressed: _busy ? null : _clearKey,
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    size: 17,
                                  ),
                                  label: const Text('清除已保存的 Key'),
                                ),
                              ),
                            const SizedBox(height: 8),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('允许调用 AI 补全解析'),
                              subtitle: const Text('关闭后仍保留配置，但不会自动或手动发起请求。'),
                              value: _enabled,
                              onChanged: _busy
                                  ? null
                                  : (value) => setState(() => _enabled = value),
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
                            const SectionTitle(title: '推荐设置'),
                            const SizedBox(height: 12),
                            Text(
                              '解析质量依赖模型能力。建议使用支持长上下文的通用模型；'
                              '批量补解析前先抽查几道题。题目答案会被固定传给模型，'
                              '模型不会被要求改答案。',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: scheme.onSurface.withValues(
                                      alpha: 0.62,
                                    ),
                                    height: 1.7,
                                  ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _busy ? null : _test,
                              icon: _busy
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.wifi_tethering_rounded),
                              label: const Text('测试连接'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _busy ? null : () => _save(),
                              icon: const Icon(Icons.save_outlined),
                              label: const Text('保存配置'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}
