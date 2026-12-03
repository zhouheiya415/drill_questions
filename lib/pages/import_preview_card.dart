import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/widgets.dart';
import '../data/import_service.dart';

class ImportPreviewCard extends StatelessWidget {
  const ImportPreviewCard({
    super.key,
    required this.preview,
    required this.importing,
    required this.onImport,
    required this.onPickAgain,
    this.origin,
  });

  final ImportPreview preview;
  final bool importing;
  final VoidCallback onImport;
  final VoidCallback? onPickAgain;
  final String? origin;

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
                    if (origin != null && origin!.isNotEmpty) ...[
                      Text(
                        origin!,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.secondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                    ],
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
              if (onPickAgain != null)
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
