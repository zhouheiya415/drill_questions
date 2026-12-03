import 'dart:convert';
import 'dart:typed_data';

import 'ai_service.dart';
import 'document_text_extractor.dart';
import 'import_service.dart';
import 'models.dart';

class DocumentAiImportResult {
  const DocumentAiImportResult({
    required this.preview,
    required this.chunkCount,
    required this.failedChunks,
    required this.chunkErrors,
  });

  final ImportPreview preview;
  final int chunkCount;
  final int failedChunks;
  final List<String> chunkErrors;
}

class DocumentAiImportException implements Exception {
  DocumentAiImportException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Uses the configured agent/LLM only to turn already-extracted user material
/// into the same JSON shape as a normal import. Every result still goes through
/// ImportService validation and the normal import preview before it is stored.
class DocumentAiImportService {
  DocumentAiImportService({
    required this.aiService,
    required this.importService,
  });

  final AiService aiService;
  final ImportService importService;

  static const int chunkSize = 6500;
  static const int maxChunks = 30;

  static List<String> splitIntoChunks(String rawText) {
    final text = rawText.trim();
    if (text.isEmpty) return const [];
    if (text.length <= chunkSize) return [text];
    final chunks = <String>[];
    var start = 0;
    while (start < text.length) {
      var end = start + chunkSize;
      if (end >= text.length) {
        end = text.length;
      } else {
        final window = text.substring(start, end);
        var cut = window.lastIndexOf('\n\n');
        if (cut < chunkSize * 0.55) {
          cut = window.lastIndexOf('\n');
        }
        if (cut >= chunkSize * 0.55) {
          end = start + cut;
        }
      }
      final chunk = text.substring(start, end).trim();
      if (chunk.isNotEmpty) chunks.add(chunk);
      start = end;
      while (start < text.length &&
          (text[start] == '\n' || text[start] == '\r')) {
        start++;
      }
    }
    return chunks;
  }

  Future<DocumentAiImportResult> parseDocument({
    required ExtractedDocument document,
    required AiConfig config,
    required String apiKey,
    required ContentCatalog catalog,
    required void Function(int done, int total) onProgress,
  }) async {
    final chunks = splitIntoChunks(document.text);
    if (chunks.isEmpty) {
      throw DocumentAiImportException('文档中没有可解析的文字。');
    }
    if (chunks.length > maxChunks) {
      throw DocumentAiImportException(
        '文档约 ${document.characterCount} 字，会拆成 ${chunks.length} 段，'
        '超过单次上限 $maxChunks 段。请先把资料拆成较小的文件，或删减无关内容。',
      );
    }
    final kpNames = catalog.allKnowledgePoints
        .map((point) => point.name)
        .toSet()
        .toList();
    final collected = <Map<String, dynamic>>[];
    final chunkErrors = <String>[];
    for (var i = 0; i < chunks.length; i++) {
      try {
        final questions = await aiService.extractQuestionsFromMaterial(
          config: config,
          apiKey: apiKey,
          text: chunks[i],
          fileName: document.fileName,
          chunkIndex: i,
          chunkCount: chunks.length,
          modules: catalog.modules,
          knowledgePointNames: kpNames,
        );
        for (final raw in questions) {
          final normalized = _normalizeQuestion(raw, document.fileName);
          if (normalized != null) collected.add(normalized);
        }
      } on AiServiceException catch (error) {
        chunkErrors.add('第 ${i + 1} 段：${error.message}');
      } catch (error) {
        chunkErrors.add('第 ${i + 1} 段：$error');
      }
      onProgress(i + 1, chunks.length);
    }

    if (collected.isEmpty) {
      final detail = chunkErrors.isEmpty
          ? 'AI 没有从资料中提取到带答案的完整题目。'
          : 'AI 解析失败或没有提取到题目：${chunkErrors.first}';
      throw DocumentAiImportException(detail);
    }

    final payload = jsonEncode({'questions': collected});
    final preview = await importService.parseFile(
      fileName: '${_baseName(document.fileName)}-AI题目.json',
      bytes: Uint8List.fromList(utf8.encode(payload)),
    );
    return DocumentAiImportResult(
      preview: preview,
      chunkCount: chunks.length,
      failedChunks: chunkErrors.length,
      chunkErrors: chunkErrors,
    );
  }

  Map<String, dynamic>? _normalizeQuestion(
    Map<String, dynamic> raw,
    String fileName,
  ) {
    final stem = (raw['stem'] ?? raw['question'] ?? '').toString().trim();
    if (stem.isEmpty) return null;

    String moduleId = _normalizeModuleId(
      raw['moduleId'] ?? raw['module'] ?? raw['模块'],
    );
    if (moduleId.isEmpty) moduleId = 'general';

    final options = <Map<String, String>>[];
    final rawOptions = raw['options'];
    if (rawOptions is List) {
      for (var i = 0; i < rawOptions.length; i++) {
        final item = rawOptions[i];
        if (item is Map) {
          final key = (item['key'] ?? item['选项'] ?? '')
              .toString()
              .trim()
              .toUpperCase();
          final text = (item['text'] ?? item['value'] ?? item['内容'] ?? '')
              .toString()
              .trim();
          if (text.isNotEmpty) {
            options.add({
              'key': key.isEmpty ? String.fromCharCode(65 + i) : key,
              'text': text,
            });
          }
        } else {
          final text = item.toString().trim();
          if (text.isNotEmpty) {
            options.add({'key': String.fromCharCode(65 + i), 'text': text});
          }
        }
      }
    } else if (rawOptions is Map) {
      final keys = rawOptions.keys.map((key) => key.toString()).toList()
        ..sort();
      for (final key in keys) {
        final text = rawOptions[key]?.toString().trim() ?? '';
        if (text.isNotEmpty) {
          options.add({'key': key.toUpperCase(), 'text': text});
        }
      }
    }
    if (options.length < 2) return null;

    final answer = normalizeAnswer(
      (raw['answer'] ?? raw['正确答案'] ?? '').toString(),
    );
    if (answer.isEmpty) return null;
    final optionKeys = options.map((option) => option['key']).toSet();
    if (answer.split('').any((letter) => !optionKeys.contains(letter))) {
      return null;
    }

    final explanation = (raw['explanation'] ?? raw['解析'] ?? '')
        .toString()
        .trim();
    final sourceText = (raw['source'] ?? raw['来源'] ?? '').toString().trim();
    final tags = <String>{'资料导入', 'AI提取'};
    if (raw['tags'] is List) {
      for (final tag in raw['tags'] as List) {
        final text = tag.toString().trim();
        if (text.isNotEmpty) tags.add(text);
      }
    }
    final difficulty =
        (raw['difficulty'] is num
                ? (raw['difficulty'] as num).toInt()
                : int.tryParse('${raw['difficulty']}') ?? 2)
            .clamp(1, 5);
    final type = answer.length > 1 ? 'multiple' : 'single';
    final kpName =
        (raw['knowledgePointName'] ??
                raw['knowledgePoint'] ??
                raw['知识点'] ??
                '资料导入')
            .toString()
            .trim();
    return {
      'moduleId': moduleId,
      'knowledgePointName': kpName.isEmpty ? '资料导入' : kpName,
      'material': (raw['material'] ?? raw['材料'] ?? '').toString().trim(),
      'stem': stem,
      'options': options,
      'answer': answer,
      'explanation': explanation,
      'source': sourceText.isEmpty ? '用户资料 · $fileName' : sourceText,
      'year': raw['year'],
      'region': raw['region'],
      'difficulty': difficulty,
      'type': type,
      'tags': tags.toList(),
    };
  }

  String _normalizeModuleId(Object? value) {
    final text = value?.toString().trim().toLowerCase() ?? '';
    const aliases = {
      'verbal': 'verbal',
      '言语': 'verbal',
      '言语理解': 'verbal',
      '言语理解与表达': 'verbal',
      'quantitative': 'quantitative',
      '数量': 'quantitative',
      '数量关系': 'quantitative',
      'judgment': 'judgment',
      '判断': 'judgment',
      '判断推理': 'judgment',
      'data': 'data',
      '资料': 'data',
      '资料分析': 'data',
      'general': 'general',
      '常识': 'general',
      '常识判断': 'general',
    };
    return aliases[text] ?? '';
  }

  String _baseName(String fileName) {
    final name = fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    if (name.length <= 80) return name;
    return name.substring(0, 80);
  }
}
