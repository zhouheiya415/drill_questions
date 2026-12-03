import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/utils.dart';
import '../core/widgets.dart';
import '../data/ai_service.dart';
import '../data/models.dart';
import '../providers.dart';
import 'ai_settings_page.dart';

class AiExplanationButton extends ConsumerStatefulWidget {
  const AiExplanationButton({
    super.key,
    required this.question,
    this.onUpdated,
    this.compact = false,
  });

  final Question question;
  final ValueChanged<Question>? onUpdated;
  final bool compact;

  @override
  ConsumerState<AiExplanationButton> createState() =>
      _AiExplanationButtonState();
}

class _AiExplanationButtonState extends ConsumerState<AiExplanationButton> {
  bool _busy = false;

  Future<void> _generate() async {
    if (_busy) return;
    final configRepo = ref.read(aiConfigRepositoryProvider);
    final config = await configRepo.loadConfig();
    final key = await configRepo.loadApiKey();
    if (!config.isConfigured || key == null || key.trim().isEmpty) {
      if (!mounted) return;
      final goConfigure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('还没有可用的 AI 配置'),
          content: const Text(
            '先配置一个 OpenAI 兼容接口，才能为缺少解析的题目调用 AI 补全。'
            'API Key 只保存在系统安全存储中。',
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
      if (goConfigure == true && mounted) {
        await Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const AiSettingsPage()));
      }
      return;
    }
    setState(() => _busy = true);
    try {
      final catalog = ref.read(contentCatalogProvider);
      final kp = catalog.knowledgePointById(widget.question.knowledgePointId);
      final module = catalog.moduleById(widget.question.moduleId);
      final explanation = await ref
          .read(aiServiceProvider)
          .generateExplanation(
            config: config,
            apiKey: key,
            question: widget.question,
            moduleName: module?.name,
            knowledgePointName: kp?.name,
          );
      await ref
          .read(questionRepositoryProvider)
          .updateExplanation(
            widget.question.id,
            explanation.formattedText,
            source: 'ai',
          );
      final updated = widget.question.copyWith(
        explanation: explanation.formattedText,
        explanationSource: 'ai',
        updatedAt: DateTime.now(),
      );
      refreshStudyData(ref);
      widget.onUpdated?.call(updated);
      if (mounted) showAppSnack(context, 'AI 解析已补全，请核对后使用。');
    } on AiServiceException catch (error) {
      if (mounted) showAppSnack(context, error.message, error: true);
    } catch (error) {
      if (mounted) showAppSnack(context, 'AI 解析失败：$error', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (widget.compact) {
      return IconButton(
        tooltip: 'AI 补全解析',
        onPressed: _busy ? null : _generate,
        icon: _busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.auto_awesome_rounded, size: 19),
        color: scheme.secondary,
      );
    }
    return OutlinedButton.icon(
      onPressed: _busy ? null : _generate,
      icon: _busy
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.auto_awesome_rounded, size: 18),
      label: Text(_busy ? 'AI 解析中…' : 'AI 补全解析'),
    );
  }
}

enum OptionVisualState { normal, selected, correct, wrong, muted }

class AnswerOptionTile extends StatelessWidget {
  const AnswerOptionTile({
    super.key,
    required this.label,
    required this.text,
    this.state = OptionVisualState.normal,
    this.onTap,
    this.trailing,
  });

  final String label;
  final String text;
  final OptionVisualState state;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (border, fill, textColor) = switch (state) {
      OptionVisualState.selected => (
        scheme.primary,
        scheme.primary.withValues(alpha: 0.08),
        scheme.onSurface,
      ),
      OptionVisualState.correct => (
        AppColors.success,
        AppColors.success.withValues(alpha: 0.09),
        scheme.onSurface,
      ),
      OptionVisualState.wrong => (
        scheme.error,
        scheme.error.withValues(alpha: 0.08),
        scheme.onSurface,
      ),
      OptionVisualState.muted => (
        scheme.outlineVariant.withValues(alpha: 0.6),
        Colors.transparent,
        scheme.onSurface.withValues(alpha: 0.45),
      ),
      _ => (scheme.outlineVariant, scheme.surface, scheme.onSurface),
    };
    final badgeColor = switch (state) {
      OptionVisualState.correct => AppColors.success,
      OptionVisualState.wrong => scheme.error,
      OptionVisualState.selected => scheme.primary,
      _ => Colors.transparent,
    };
    final badgeTextColor = switch (state) {
      OptionVisualState.correct ||
      OptionVisualState.wrong ||
      OptionVisualState.selected => Colors.white,
      _ => scheme.onSurface.withValues(alpha: 0.6),
    };
    final enabled = onTap != null && state != OptionVisualState.muted;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 170),
      curve: Curves.easeOut,
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: badgeColor,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: badgeColor == Colors.transparent
                          ? border
                          : badgeColor,
                    ),
                  ),
                  child: Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: badgeTextColor,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      text,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: textColor,
                        height: 1.6,
                      ),
                    ),
                  ),
                ),
                if (trailing != null) ...[const SizedBox(width: 8), trailing!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class QuestionImage extends StatelessWidget {
  const QuestionImage({super.key, required this.url});
  final String url;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.network(
        url,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest
                .withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.broken_image_outlined, size: 18),
              SizedBox(width: 8),
              Flexible(child: Text('题目图片加载失败，请检查网络或图片地址')),
            ],
          ),
        ),
      ),
    );
  }
}

class ExplanationPanel extends StatelessWidget {
  const ExplanationPanel({
    super.key,
    required this.question,
    required this.selectedAnswer,
    required this.isCorrect,
    this.onUpdated,
    this.showResult = true,
  });

  final Question question;
  final String selectedAnswer;
  final bool isCorrect;
  final ValueChanged<Question>? onUpdated;
  final bool showResult;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final correctColor = isCorrect ? AppColors.success : scheme.error;
    final correctAnswer = normalizeAnswer(question.answer);
    return SurfaceCard(
      color: scheme.surface,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showResult)
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: correctColor.withValues(alpha: 0.11),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    isCorrect ? Icons.check_rounded : Icons.close_rounded,
                    color: correctColor,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    isCorrect ? '回答正确' : '这次没答对',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: correctColor,
                    ),
                  ),
                ),
                AppPill(label: '答案 $correctAnswer', color: correctColor),
              ],
            ),
          if (showResult) const SizedBox(height: 12),
          Row(
            children: [
              Text(
                '解析',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 8),
              if (question.isAiExplanation)
                const AppPill(
                  label: 'AI 生成 · 请核对',
                  icon: Icons.auto_awesome_rounded,
                  dense: true,
                  outlined: true,
                )
              else if (question.isManualExplanation)
                const AppPill(label: '手工补充', dense: true, outlined: true),
            ],
          ),
          const SizedBox(height: 10),
          if (question.hasExplanation)
            SelectableText(
              question.explanation,
              style: theme.textTheme.bodyMedium?.copyWith(
                height: 1.75,
                color: scheme.onSurface.withValues(alpha: 0.82),
              ),
            )
          else ...[
            Text(
              '这道题暂时没有解析。可以让 AI 结合题干和已给出的答案生成一份解析，生成后仍建议你核对。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurface.withValues(alpha: 0.56),
                height: 1.7,
              ),
            ),
            const SizedBox(height: 14),
            AiExplanationButton(question: question, onUpdated: onUpdated),
          ],
          if (question.tags.isNotEmpty) ...[
            const SizedBox(height: 16),
            TagWrap(tags: question.tags, color: scheme.secondary),
          ],
        ],
      ),
    );
  }
}

class QuestionMeta extends StatelessWidget {
  const QuestionMeta({
    super.key,
    required this.question,
    required this.moduleLabel,
    required this.pointLabel,
    this.color,
  });

  final Question question;
  final String moduleLabel;
  final String pointLabel;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final accent = color ?? Theme.of(context).colorScheme.primary;
    final theme = Theme.of(context);
    return Wrap(
      spacing: 8,
      runSpacing: 7,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ModuleBadge(label: moduleLabel, color: accent),
        AppPill(
          label: pointLabel,
          color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
          dense: true,
          outlined: true,
        ),
        if (question.source != null)
          AppPill(
            label: question.year == null
                ? question.source!
                : '${question.source} · ${question.year}',
            color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
            dense: true,
            outlined: true,
          ),
      ],
    );
  }
}

class QuestionDetailSheet extends ConsumerStatefulWidget {
  const QuestionDetailSheet({super.key, required this.question});

  final Question question;

  @override
  ConsumerState<QuestionDetailSheet> createState() =>
      _QuestionDetailSheetState();
}

class _QuestionDetailSheetState extends ConsumerState<QuestionDetailSheet> {
  late Question _question;

  @override
  void initState() {
    super.initState();
    _question = widget.question;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final catalog = ref.watch(contentCatalogProvider);
    final module = catalog.moduleById(_question.moduleId);
    final point = catalog.knowledgePointById(_question.knowledgePointId);
    final accent = AppColors.moduleColor(_question.moduleId);
    return FractionallySizedBox(
      heightFactor: 0.92,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 30),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '题目详情',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 6),
            QuestionMeta(
              question: _question,
              moduleLabel: module?.name ?? _question.moduleId,
              pointLabel: point?.name ?? _question.knowledgePointId,
              color: accent,
            ),
            if (_question.material != null &&
                _question.material!.trim().isNotEmpty) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  _question.material!,
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.75),
                ),
              ),
            ],
            const SizedBox(height: 18),
            Text(
              _question.stem,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 17,
                height: 1.8,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (_question.imageUrl != null &&
                _question.imageUrl!.trim().isNotEmpty) ...[
              const SizedBox(height: 14),
              QuestionImage(url: _question.imageUrl!),
            ],
            const SizedBox(height: 16),
            for (final option in _question.options)
              AnswerOptionTile(
                label: option.key,
                text: option.text,
                state: normalizeAnswer(_question.answer).contains(option.key)
                    ? OptionVisualState.correct
                    : OptionVisualState.normal,
                trailing: normalizeAnswer(_question.answer).contains(option.key)
                    ? const Icon(
                        Icons.check_circle_rounded,
                        color: AppColors.success,
                        size: 19,
                      )
                    : null,
              ),
            const SizedBox(height: 8),
            ExplanationPanel(
              question: _question,
              selectedAnswer: '',
              isCorrect: true,
              showResult: false,
              onUpdated: (updated) {
                setState(() => _question = updated);
                refreshStudyData(ref);
              },
            ),
          ],
        ),
      ),
    );
  }
}
