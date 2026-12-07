import 'dart:convert';
import 'dart:typed_data';

import 'package:csv/csv.dart';

import 'ai_service.dart';
import 'document_ai_import_service.dart';
import 'import_service.dart';
import 'models.dart';
import 'repositories.dart';
import 'xlsx_codec.dart';

class KnowledgeListException implements Exception {
  KnowledgeListException(this.message);

  final String message;

  @override
  String toString() => message;
}

class KnowledgeListPoint {
  const KnowledgeListPoint({
    required this.moduleId,
    required this.name,
    this.summary = '',
    this.tips = const [],
    this.sourceLine,
  });

  final String moduleId;
  final String name;
  final String summary;
  final List<String> tips;
  final int? sourceLine;

  String get key => '$moduleId|${normalizeKnowledgeKey(name)}';
}

class KnowledgePointCoverage {
  const KnowledgePointCoverage({
    required this.point,
    required this.availableQuestions,
    this.existing,
  });

  final KnowledgeListPoint point;
  final KnowledgePoint? existing;
  final int availableQuestions;

  bool get missing => availableQuestions == 0;

  String get key => point.key;

  String get moduleId => existing?.moduleId ?? point.moduleId;

  String get name => existing?.name ?? point.name;
}

class KnowledgeListParseResult {
  const KnowledgeListParseResult({
    required this.sourceLabel,
    required this.points,
    this.structureAiCalls = 0,
    this.warnings = const [],
  });

  final String sourceLabel;
  final List<KnowledgeListPoint> points;
  final int structureAiCalls;
  final List<String> warnings;
}

class KnowledgeListGenerationResult {
  const KnowledgeListGenerationResult({
    required this.preview,
    required this.aiCalls,
    required this.failedPoints,
    required this.pointErrors,
    required this.skippedPoints,
  });

  final ImportPreview preview;
  final int aiCalls;
  final int failedPoints;
  final List<String> pointErrors;
  final int skippedPoints;
}

abstract class KnowledgeListServiceApi {
  Future<KnowledgeListParseResult> parseTable({
    required String fileName,
    required Uint8List bytes,
  });

  Future<KnowledgeListParseResult> parseFreeText({
    required String fileName,
    required String text,
    required AiConfig config,
    required String apiKey,
    required void Function(int done, int total) onProgress,
  });

  Future<List<KnowledgePointCoverage>> cover(List<KnowledgeListPoint> points);

  Future<List<KnowledgePoint>> saveChecklist(
    List<KnowledgePointCoverage> coverage,
  );

  Future<KnowledgeListGenerationResult> generateMissing({
    required List<KnowledgePointCoverage> selected,
    required int countPerPoint,
    required AiConfig config,
    required String apiKey,
    required void Function(int done, int total) onProgress,
  });
}

/// Parses and expands a knowledge checklist.
///
/// Tables are parsed locally. Free-form documents are split into a small
/// number of chunks and structured by the configured AI. Generated questions
/// always pass through [ImportService.parseFile] before previewing.
class KnowledgeListService implements KnowledgeListServiceApi {
  KnowledgeListService({
    required this.aiService,
    required this.importService,
    required this.questionRepository,
    required this.catalog,
  });

  final AiService aiService;
  final ImportService importService;
  final QuestionRepository questionRepository;
  final ContentCatalog catalog;

  static const int maxTablePoints = 500;
  static const int maxFreeTextPoints = 120;
  static const int maxFreeTextChunks = 4;
  static const int maxPointsPerRun = 10;
  static const int maxQuestionsPerPoint = 5;
  static const int maxQuestionsPerRun = 50;
  static const int minQuestionsPerPoint = 1;

  static const Map<String, String> _moduleAliases = {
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

  @override
  Future<KnowledgeListParseResult> parseTable({
    required String fileName,
    required Uint8List bytes,
  }) async {
    final lower = fileName.toLowerCase();
    List<List<String>> rows;
    if (lower.endsWith('.csv')) {
      var text = utf8.decode(bytes, allowMalformed: false);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      final decoded = Csv().decode(text);
      rows = decoded
          .map((row) => row.map((cell) => cell?.toString() ?? '').toList())
          .toList();
    } else if (lower.endsWith('.xlsx')) {
      final sheets = XlsxCodec.decode(bytes);
      if (sheets.isEmpty) {
        throw const FormatException('Excel 中没有可用数据。');
      }
      rows = sheets.first.rows;
    } else {
      throw const FormatException('知识清单仅支持 .xlsx、.csv 文件。');
    }

    final headerIndex = _findKnowledgeHeader(rows);
    if (headerIndex < 0) {
      throw const FormatException('知识清单表头至少需要“知识点”列；例如：模块、知识点、说明。');
    }
    final headers = rows[headerIndex];
    final indexes = <String, int>{};
    for (var i = 0; i < headers.length; i++) {
      final canonical = _canonicalHeader(headers[i]);
      if (canonical != null && !indexes.containsKey(canonical)) {
        indexes[canonical] = i;
      }
    }
    final nameIndex = indexes['name'];
    if (nameIndex == null) {
      throw const FormatException('没有找到“知识点”列。');
    }

    final points = <KnowledgeListPoint>[];
    final seen = <String>{};
    final warnings = <String>[];
    var lastModule = 'general';
    for (var rowIndex = headerIndex + 1; rowIndex < rows.length; rowIndex++) {
      final row = rows[rowIndex];
      String cell(String? key) {
        final index = key == null ? null : indexes[key];
        if (index == null || index >= row.length) return '';
        return row[index].trim();
      }

      final moduleRaw = cell('module');
      if (moduleRaw.isNotEmpty) {
        lastModule = _moduleIdFor(moduleRaw);
      }
      final name = _cleanName(cell('name'));
      if (name.isEmpty) continue;

      final point = KnowledgeListPoint(
        moduleId: lastModule,
        name: name,
        summary: cell('summary'),
        tips: _splitTips(cell('tips')),
        sourceLine: rowIndex + 1,
      );
      _addPoint(points, seen, point, warnings);
      if (points.length > maxTablePoints) {
        throw FormatException('知识清单超过 $maxTablePoints 个知识点，请拆分后再导入。');
      }
    }
    if (points.isEmpty) {
      throw const FormatException('知识清单中没有读到有效知识点。');
    }
    return KnowledgeListParseResult(
      sourceLabel: fileName,
      points: points,
      warnings: warnings,
    );
  }

  @override
  Future<KnowledgeListParseResult> parseFreeText({
    required String fileName,
    required String text,
    required AiConfig config,
    required String apiKey,
    required void Function(int done, int total) onProgress,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw KnowledgeListException('文档中没有可整理的文字。');
    }
    final chunks = DocumentAiImportService.splitIntoChunks(trimmed);
    if (chunks.isEmpty) {
      throw KnowledgeListException('文档中没有可整理的文字。');
    }
    if (chunks.length > maxFreeTextChunks) {
      throw KnowledgeListException(
        '文档约 ${trimmed.length} 字，会拆成 ${chunks.length} 段，'
        '超过知识清单整理上限 $maxFreeTextChunks 段。请先拆分文件。',
      );
    }

    final points = <KnowledgeListPoint>[];
    final seen = <String>{};
    final warnings = <String>[];
    for (var i = 0; i < chunks.length; i++) {
      try {
        final rawPoints = await aiService.extractKnowledgePointsFromMaterial(
          config: config,
          apiKey: apiKey,
          text: chunks[i],
          fileName: fileName,
          chunkIndex: i,
          chunkCount: chunks.length,
          modules: catalog.modules,
        );
        for (final raw in rawPoints) {
          final point = _pointFromAi(raw);
          if (point == null) continue;
          _addPoint(points, seen, point, warnings);
          if (points.length > maxFreeTextPoints) {
            throw KnowledgeListException(
              '知识清单超过 $maxFreeTextPoints 个知识点，请拆分后再整理。',
            );
          }
        }
      } on KnowledgeListException {
        rethrow;
      } on AiServiceException catch (error) {
        warnings.add('第 ${i + 1} 段：${error.message}');
      } catch (error) {
        warnings.add('第 ${i + 1} 段：$error');
      }
      onProgress(i + 1, chunks.length);
    }

    if (points.isEmpty) {
      final detail = warnings.isEmpty ? 'AI 没有整理出明确的知识点。' : warnings.first;
      throw KnowledgeListException(detail);
    }
    return KnowledgeListParseResult(
      sourceLabel: fileName,
      points: points,
      structureAiCalls: chunks.length,
      warnings: warnings,
    );
  }

  @override
  Future<List<KnowledgePointCoverage>> cover(
    List<KnowledgeListPoint> points,
  ) async {
    final existingPoints = await questionRepository.getKnowledgePoints();
    final counts = await questionRepository.countByKnowledgePoint();
    final exact = <String, KnowledgePoint>{
      for (final point in existingPoints)
        '${point.moduleId}|${normalizeKnowledgeKey(point.name)}': point,
    };
    final byName = <String, List<KnowledgePoint>>{};
    for (final point in existingPoints) {
      byName
          .putIfAbsent(normalizeKnowledgeKey(point.name), () => [])
          .add(point);
    }

    return [
      for (final point in points) _coverageFor(point, exact, byName, counts),
    ];
  }

  KnowledgePointCoverage _coverageFor(
    KnowledgeListPoint point,
    Map<String, KnowledgePoint> exact,
    Map<String, List<KnowledgePoint>> byName,
    Map<String, int> counts,
  ) {
    final normalized = normalizeKnowledgeKey(point.name);
    var existing = exact['${point.moduleId}|$normalized'];
    if (existing == null) {
      final candidates = byName[normalized];
      if (candidates != null && candidates.length == 1) {
        existing = candidates.first;
      }
    }
    return KnowledgePointCoverage(
      point: point,
      existing: existing,
      availableQuestions: existing == null ? 0 : (counts[existing.id] ?? 0),
    );
  }

  @override
  Future<List<KnowledgePoint>> saveChecklist(
    List<KnowledgePointCoverage> coverage,
  ) {
    final points = <KnowledgePoint>[
      for (final item in coverage)
        KnowledgePoint(
          id: item.existing?.id ?? '',
          moduleId: item.existing?.moduleId ?? item.point.moduleId,
          name: item.existing?.name ?? item.point.name,
          summary: item.point.summary,
          tips: item.point.tips,
          estimatedMinutes: 30,
          sortOrder: 950,
        ),
    ];
    return questionRepository.ensureKnowledgePoints(points);
  }

  @override
  Future<KnowledgeListGenerationResult> generateMissing({
    required List<KnowledgePointCoverage> selected,
    required int countPerPoint,
    required AiConfig config,
    required String apiKey,
    required void Function(int done, int total) onProgress,
  }) async {
    if (!config.isConfigured || apiKey.trim().isEmpty) {
      throw KnowledgeListException('请先配置可用的 AI 接口和 API Key。');
    }
    if (selected.isEmpty) {
      throw KnowledgeListException('请先选择要补题的知识点。');
    }
    if (selected.length > maxPointsPerRun) {
      throw KnowledgeListException('每次最多为 $maxPointsPerRun 个知识点补题，请分批操作。');
    }
    final count = countPerPoint.clamp(
      minQuestionsPerPoint,
      maxQuestionsPerPoint,
    );
    if (selected.length * count > maxQuestionsPerRun) {
      throw KnowledgeListException(
        '本次预计生成 ${selected.length * count} 道题，超过单次上限 $maxQuestionsPerRun 题，请减少知识点或题量。',
      );
    }

    final currentPoints = await questionRepository.getKnowledgePoints();
    final currentById = {for (final point in currentPoints) point.id: point};
    final counts = await questionRepository.countByKnowledgePoint();
    final pending = <({KnowledgePointCoverage item, KnowledgePoint point})>[];
    var skipped = 0;
    for (final item in selected) {
      final point = item.existing ?? currentById[item.existing?.id ?? ''];
      if (point == null) continue;
      if ((counts[point.id] ?? 0) > 0) {
        skipped++;
        continue;
      }
      pending.add((item: item, point: point));
    }
    if (pending.isEmpty) {
      throw KnowledgeListException('选中的知识点现在都已有题，无需再生成。');
    }

    final generated = <Map<String, dynamic>>[];
    final errors = <String>[];
    var failedPoints = 0;
    var aiCalls = 0;
    onProgress(0, pending.length);
    for (var i = 0; i < pending.length; i++) {
      final entry = pending[i];
      final point = entry.point;
      final module = catalog.moduleById(point.moduleId);
      final builtIn = catalog.knowledgePointById(point.id);
      final summary = (builtIn?.summary.trim().isNotEmpty ?? false)
          ? builtIn!.summary
          : point.summary;
      final tips = (builtIn?.tips.isNotEmpty ?? false)
          ? builtIn!.tips
          : point.tips;
      try {
        aiCalls++;
        final rawQuestions = await aiService.generateQuestionsForKnowledgePoint(
          config: config,
          apiKey: apiKey,
          moduleId: point.moduleId,
          moduleName: module?.name ?? point.moduleId,
          knowledgePointId: point.id,
          knowledgePointName: point.name,
          summary: summary,
          tips: tips,
          count: count,
          difficulty: 3,
        );
        var usable = 0;
        for (final raw in rawQuestions) {
          final normalized = _normalizeGeneratedQuestion(
            raw,
            point: point,
            moduleName: module?.name ?? point.moduleId,
          );
          if (normalized != null) {
            generated.add(normalized);
            usable++;
          }
        }
        if (usable == 0) {
          failedPoints++;
          errors.add('${point.name}：AI 没有返回可用题目。');
        }
      } on AiServiceException catch (error) {
        failedPoints++;
        errors.add('${point.name}：${error.message}');
        if (error.message.contains('密钥') ||
            error.message.contains('频率') ||
            error.message.contains('额度')) {
          onProgress(i + 1, pending.length);
          break;
        }
      } catch (error) {
        failedPoints++;
        errors.add('${point.name}：$error');
      }
      onProgress(i + 1, pending.length);
    }

    if (generated.isEmpty) {
      final detail = errors.isEmpty ? 'AI 没有生成可用题目。' : errors.first;
      throw KnowledgeListException(detail);
    }

    final payload = jsonEncode({'questions': generated});
    final preview = await importService.parseFile(
      fileName: '知识清单补题-${DateTime.now().millisecondsSinceEpoch}.json',
      bytes: Uint8List.fromList(utf8.encode(payload)),
    );
    return KnowledgeListGenerationResult(
      preview: preview,
      aiCalls: aiCalls,
      failedPoints: failedPoints,
      pointErrors: errors,
      skippedPoints: skipped,
    );
  }

  Map<String, dynamic>? _normalizeGeneratedQuestion(
    Map<String, dynamic> raw, {
    required KnowledgePoint point,
    required String moduleName,
  }) {
    final stem = (raw['stem'] ?? raw['question'] ?? raw['题干'] ?? '')
        .toString()
        .trim();
    if (stem.isEmpty) return null;

    final options = <Map<String, String>>[];
    final rawOptions = raw['options'] ?? raw['选项'];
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
    final optionKeys = options.map((option) => option['key']).toSet();
    final answer = normalizeAnswer(
      (raw['answer'] ?? raw['正确答案'] ?? '').toString(),
    );
    if (answer.isEmpty ||
        answer.split('').any((key) => !optionKeys.contains(key))) {
      return null;
    }

    final rawExplanation = (raw['explanation'] ?? raw['解析'] ?? '')
        .toString()
        .trim();
    final explanation = [
      if (rawExplanation.isNotEmpty) rawExplanation,
      '本题由 AI 根据知识点“${point.name}”原创生成，不是历年真题。',
    ].join('\n\n');
    final difficulty =
        (raw['difficulty'] is num
                ? (raw['difficulty'] as num).toInt()
                : int.tryParse('${raw['difficulty']}') ?? 3)
            .clamp(1, 5);
    final tags = <String>{'知识清单出题', 'AI原创题', '补缺'};
    if (raw['tags'] is List) {
      for (final tag in raw['tags'] as List) {
        final text = tag.toString().trim();
        if (text.isNotEmpty) tags.add(text);
      }
    }
    return {
      'moduleId': point.moduleId,
      'knowledgePointId': point.id,
      'knowledgePointName': point.name,
      'material': (raw['material'] ?? raw['材料'] ?? '').toString().trim(),
      'stem': stem,
      'options': options,
      'answer': answer,
      'explanation': explanation,
      'explanationSource': 'ai',
      'source': '知识清单出题 · $moduleName/${point.name}',
      'difficulty': difficulty,
      'type': answer.length > 1 ? 'multiple' : 'single',
      'tags': tags.toList(),
    };
  }

  KnowledgeListPoint? _pointFromAi(Map<String, dynamic> raw) {
    final name = _cleanName(
      (raw['name'] ?? raw['knowledgePointName'] ?? raw['知识点'] ?? '').toString(),
    );
    if (name.isEmpty) return null;
    final moduleId = _moduleIdFor(
      (raw['moduleId'] ?? raw['module'] ?? raw['模块'] ?? '').toString(),
    );
    final summary = (raw['summary'] ?? raw['说明'] ?? raw['description'] ?? '')
        .toString()
        .trim();
    final tips = <String>[];
    final rawTips = raw['tips'] ?? raw['提示'];
    if (rawTips is List) {
      tips.addAll(
        rawTips
            .map((tip) => tip.toString().trim())
            .where((tip) => tip.isNotEmpty),
      );
    } else if (rawTips != null) {
      tips.addAll(_splitTips(rawTips.toString()));
    }
    return KnowledgeListPoint(
      moduleId: moduleId,
      name: name,
      summary: summary,
      tips: tips,
    );
  }

  void _addPoint(
    List<KnowledgeListPoint> points,
    Set<String> seen,
    KnowledgeListPoint point,
    List<String> warnings,
  ) {
    if (point.name.trim().isEmpty) return;
    final key = point.key;
    if (!seen.add(key)) {
      final index = points.indexWhere((item) => item.key == key);
      if (index >= 0 &&
          points[index].summary.trim().isEmpty &&
          point.summary.trim().isNotEmpty) {
        final existing = points[index];
        points[index] = KnowledgeListPoint(
          moduleId: existing.moduleId,
          name: existing.name,
          summary: point.summary,
          tips: point.tips.isEmpty ? existing.tips : point.tips,
          sourceLine: existing.sourceLine,
        );
      }
      return;
    }
    points.add(point);
  }

  int _findKnowledgeHeader(List<List<String>> rows) {
    final limit = rows.length < 20 ? rows.length : 20;
    for (var i = 0; i < limit; i++) {
      if (rows[i].any((cell) => _canonicalHeader(cell) == 'name')) {
        return i;
      }
    }
    return -1;
  }

  String? _canonicalHeader(String header) {
    final normalized = header
        .trim()
        .toLowerCase()
        .replaceAll(' ', '')
        .replaceAll('_', '');
    if (normalized.isEmpty) return null;
    const aliases = <String, String>{
      '模块': 'module',
      '科目': 'module',
      '分类': 'module',
      '一级分类': 'module',
      'module': 'module',
      'moduleid': 'module',
      '知识点': 'name',
      '考点': 'name',
      '知识点名称': 'name',
      '二级知识点': 'name',
      'knowledgepoint': 'name',
      'knowledgepointname': 'name',
      'name': 'name',
      'topic': 'name',
      '说明': 'summary',
      '范围': 'summary',
      '描述': 'summary',
      '内容': 'summary',
      'summary': 'summary',
      'description': 'summary',
      '提示': 'tips',
      '方法': 'tips',
      '记忆点': 'tips',
      'tips': 'tips',
    };
    return aliases[normalized];
  }

  String _moduleIdFor(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return 'general';
    final lower = text.toLowerCase();
    final alias = _moduleAliases[lower] ?? _moduleAliases[text];
    if (alias != null) return alias;
    for (final module in catalog.modules) {
      if (lower == module.id.toLowerCase() ||
          text == module.name ||
          text == module.shortName) {
        return module.id;
      }
    }
    return 'general';
  }

  List<String> _splitTips(String raw) {
    return raw
        .split(RegExp(r'[\n；;]+'))
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
  }
}

String normalizeKnowledgeKey(String value) {
  var text = value.replaceAll('\u00A0', ' ').trim();
  text = text.replaceFirst(
    RegExp(r'^\s*(?:\d+[.、)）]|[-*•·]|[一二三四五六七八九十]+[、.．])\s*'),
    '',
  );
  text = text.replaceAll(RegExp(r'\s+'), '');
  return text.toLowerCase();
}

String _cleanName(String value) {
  var text = value.replaceAll('\u00A0', ' ').trim();
  text = text.replaceFirst(
    RegExp(r'^\s*(?:\d+[.、)）]|[-*•·]|[一二三四五六七八九十]+[、.．])\s*'),
    '',
  );
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}
