import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:csv/csv.dart';
import 'package:excel/excel.dart';

import '../domain/review_scheduler.dart';
import 'models.dart';
import 'repositories.dart';

class ImportIssue {
  const ImportIssue({this.row, required this.message});

  final int? row;
  final String message;

  String get label => row == null ? message : '第 $row 行：$message';
}

class ImportPreview {
  ImportPreview({
    required this.fileName,
    required this.sourceRows,
    required this.questions,
    required this.papers,
    required this.newKnowledgePoints,
    required this.issues,
    required this.duplicateCount,
  });

  final String fileName;
  final int sourceRows;
  final List<Question> questions;
  final List<Paper> papers;
  final List<KnowledgePoint> newKnowledgePoints;
  final List<ImportIssue> issues;
  final int duplicateCount;

  int get validCount => questions.length;
  bool get canImport => questions.isNotEmpty;
  int get errorCount => issues.where((issue) => issue.row != null).length;
}

class ImportResult {
  const ImportResult({
    required this.importedQuestions,
    required this.importedPapers,
    required this.createdKnowledgePoints,
    required this.duplicateCount,
  });

  final int importedQuestions;
  final int importedPapers;
  final int createdKnowledgePoints;
  final int duplicateCount;
}

class ImportService {
  ImportService(this.questionRepository);

  final QuestionRepository questionRepository;

  static const _moduleAliases = <String, String>{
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

  Future<ImportPreview> parseFile({
    required String fileName,
    required Uint8List bytes,
  }) async {
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.json')) {
      return _parseJson(fileName, bytes);
    }
    if (lower.endsWith('.csv')) {
      return _parseCsv(fileName, bytes);
    }
    if (lower.endsWith('.xlsx')) {
      return _parseExcel(fileName, bytes);
    }
    throw const FormatException('仅支持 .xlsx、.csv 和 .json 文件。');
  }

  Future<ImportResult> commit(ImportPreview preview) async {
    if (preview.questions.isEmpty) {
      return const ImportResult(
        importedQuestions: 0,
        importedPapers: 0,
        createdKnowledgePoints: 0,
        duplicateCount: 0,
      );
    }
    final ensured = await questionRepository.ensureKnowledgePoints(
      preview.newKnowledgePoints,
    );
    await questionRepository.insertQuestions(preview.questions);
    await questionRepository.upsertPapers(preview.papers);
    return ImportResult(
      importedQuestions: preview.questions.length,
      importedPapers: preview.papers.length,
      createdKnowledgePoints: ensured.length,
      duplicateCount: preview.duplicateCount,
    );
  }

  Future<ImportPreview> _parseJson(String fileName, Uint8List bytes) async {
    late dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } catch (_) {
      throw const FormatException('JSON 文件编码或格式不正确，请使用 UTF-8 编码。');
    }
    List<dynamic> rawQuestions;
    List<dynamic> rawPapers = const [];
    if (decoded is List) {
      rawQuestions = decoded;
    } else if (decoded is Map) {
      rawQuestions = decoded['questions'] is List
          ? decoded['questions'] as List
          : const [];
      rawPapers = decoded['papers'] is List
          ? decoded['papers'] as List
          : const [];
    } else {
      throw const FormatException('JSON 顶层应为题目数组或包含 questions 的对象。');
    }
    if (rawQuestions.isEmpty) {
      throw const FormatException('JSON 中没有找到题目。');
    }

    final existingKps = await questionRepository.getKnowledgePoints();
    final kpById = {for (final kp in existingKps) kp.id: kp};
    final kpByName = {
      for (final kp in existingKps) '${kp.moduleId}|${kp.name}': kp,
    };
    final existingHashes = await questionRepository.existingHashes();
    final seenHashes = <String>{...existingHashes};
    final questions = <Question>[];
    final newKps = <KnowledgePoint>[];
    final newKpIds = <String>{};
    final issues = <ImportIssue>[];
    final jsonToGenerated = <String, String>{};
    var duplicateCount = 0;

    for (var index = 0; index < rawQuestions.length; index++) {
      final raw = rawQuestions[index];
      if (raw is! Map) {
        issues.add(ImportIssue(row: index + 1, message: '题目不是对象格式'));
        continue;
      }
      final json = Map<String, dynamic>.from(raw);
      final originalId = (json['id'] ?? '').toString();
      try {
        final parsed = Question.fromJson(json);
        final selectedModule = _parseModuleId(
          json['moduleId'] ?? json['模块'] ?? '',
        );
        var moduleId = selectedModule ?? '';
        if (moduleId.isEmpty && kpById[parsed.knowledgePointId] != null) {
          moduleId = kpById[parsed.knowledgePointId]!.moduleId;
        }
        if (!_moduleAliases.containsValue(moduleId)) {
          throw const FormatException('模块无法识别，请填写 id 或中文模块名');
        }

        var kp = kpById[parsed.knowledgePointId];
        var knowledgePointId = parsed.knowledgePointId;
        final kpName = (json['knowledgePointName'] ?? json['知识点'] ?? '')
            .toString()
            .trim();
        if (kp == null && knowledgePointId.isEmpty && kpName.isNotEmpty) {
          kp = kpByName['$moduleId|$kpName'];
          knowledgePointId = kp?.id ?? '';
        }
        if (kp == null) {
          final name = kpName.isNotEmpty ? kpName : '未分类';
          final customId = knowledgePointId.isNotEmpty
              ? knowledgePointId
              : _customKnowledgePointId(moduleId, name);
          final custom = KnowledgePoint(
            id: customId,
            moduleId: moduleId,
            name: name,
            summary: '由导入题库自动创建',
            sortOrder: 900,
          );
          kp = custom;
          if (!newKpIds.contains(custom.id)) {
            newKps.add(custom);
            newKpIds.add(custom.id);
          }
          knowledgePointId = custom.id;
        }

        final options = parsed.options
            .where((option) => option.key.isNotEmpty && option.text.isNotEmpty)
            .toList();
        if (options.isEmpty) {
          throw const FormatException('缺少选项');
        }
        final answer = normalizeAnswer(parsed.answer);
        if (answer.isEmpty) throw const FormatException('缺少答案');
        final keys = options.map((option) => option.key).toSet();
        if (answer.split('').any((letter) => !keys.contains(letter))) {
          throw const FormatException('答案不在选项范围内');
        }
        if (parsed.stem.trim().isEmpty) {
          throw const FormatException('题干为空');
        }
        final hash = stableQuestionHash(
          moduleId: moduleId,
          stem: parsed.stem,
          options: options,
        );
        if (seenHashes.contains(hash)) {
          duplicateCount++;
          if (originalId.isNotEmpty) {
            final old = await questionRepository.getQuestion(originalId);
            if (old != null) jsonToGenerated[originalId] = old.id;
          }
          continue;
        }
        seenHashes.add(hash);
        final id = 'q-${hash.substring(0, 20)}';
        jsonToGenerated[originalId] = id;
        questions.add(
          Question(
            id: id,
            moduleId: moduleId,
            knowledgePointId: knowledgePointId.isEmpty
                ? kp.id
                : knowledgePointId,
            material: parsed.material,
            stem: parsed.stem.trim(),
            options: options,
            answer: answer,
            explanation: parsed.explanation,
            explanationSource: parsed.explanationSource,
            source: parsed.source,
            year: parsed.year,
            region: parsed.region,
            difficulty: parsed.difficulty.clamp(1, 5),
            type: answer.length > 1 ? 'multiple' : parsed.type,
            tags: parsed.tags,
            imageUrl: parsed.imageUrl,
            contentHash: hash,
            createdAt: DateTime.now(),
          ),
        );
      } catch (error) {
        issues.add(
          ImportIssue(
            row: index + 1,
            message: error is FormatException
                ? error.message
                : '题目格式不正确（$error）',
          ),
        );
      }
    }

    final papers = <Paper>[];
    for (var index = 0; index < rawPapers.length; index++) {
      final raw = rawPapers[index];
      if (raw is! Map) continue;
      final json = Map<String, dynamic>.from(raw);
      final title = (json['title'] ?? '未命名试卷').toString().trim();
      final rawIds = json['questionIds'] is List
          ? (json['questionIds'] as List).map((e) => e.toString()).toList()
          : <String>[];
      final ids = rawIds
          .map((id) => jsonToGenerated[id] ?? id)
          .where((id) => id.isNotEmpty)
          .toList();
      if (ids.isEmpty) continue;
      papers.add(
        Paper(
          id: (json['id'] ?? _paperId(title, ids)).toString(),
          title: title,
          description: (json['description'] ?? '').toString(),
          durationMinutes: _intValue(json['durationMinutes']) ?? 30,
          year: _intValue(json['year']),
          region: json['region']?.toString(),
          examType: (json['examType'] ?? '行测').toString(),
          questionIds: ids,
        ),
      );
    }

    return ImportPreview(
      fileName: fileName,
      sourceRows: rawQuestions.length,
      questions: questions,
      papers: papers,
      newKnowledgePoints: newKps,
      issues: issues,
      duplicateCount: duplicateCount,
    );
  }

  Future<ImportPreview> _parseCsv(String fileName, Uint8List bytes) async {
    var text = utf8.decode(bytes, allowMalformed: false);
    if (text.startsWith('﻿')) text = text.substring(1);
    final rows = Csv().decode(text);
    if (rows.isEmpty) throw const FormatException('CSV 没有内容。');
    final strings = rows
        .map((row) => row.map((cell) => cell?.toString() ?? '').toList())
        .toList();
    return _parseTable(fileName, strings, firstRowNumber: 1);
  }

  Future<ImportPreview> _parseExcel(String fileName, Uint8List bytes) async {
    final workbook = Excel.decodeBytes(bytes);
    if (workbook.tables.isEmpty) {
      throw const FormatException('Excel 中没有工作表。');
    }
    List<List<String>>? bestRows;
    for (final name in workbook.tables.keys) {
      final sheet = workbook.tables[name];
      if (sheet == null || sheet.rows.isEmpty) continue;
      final rows = sheet.rows
          .map((row) => row.map((cell) => _cellText(cell?.value)).toList())
          .toList();
      if (rows.any((row) => row.any((cell) => cell.trim().isNotEmpty))) {
        bestRows = rows;
        break;
      }
    }
    if (bestRows == null) throw const FormatException('Excel 中没有可用数据。');
    return _parseTable(fileName, bestRows, firstRowNumber: 1);
  }

  Future<ImportPreview> _parseTable(
    String fileName,
    List<List<String>> rows, {
    required int firstRowNumber,
  }) async {
    var headerIndex = -1;
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].any((cell) => cell.trim().isNotEmpty)) {
        headerIndex = i;
        break;
      }
    }
    if (headerIndex == -1) throw const FormatException('文件中没有表头。');
    final headers = rows[headerIndex].map((cell) => cell.trim()).toList();
    final headerMap = <String, int>{};
    for (var i = 0; i < headers.length; i++) {
      final canonical = _canonicalHeader(headers[i]);
      if (canonical != null) headerMap[canonical] = i;
    }
    final optionColumns = <String, int>{};
    for (var i = 0; i < headers.length; i++) {
      final header = headers[i].replaceAll(' ', '');
      final match = RegExp(r'^(?:选项)?([A-Ha-h])$').firstMatch(header);
      if (match != null) {
        optionColumns[match.group(1)!.toUpperCase()] = i;
      }
    }
    if (!headerMap.containsKey('stem') || optionColumns.isEmpty) {
      throw const FormatException('表头必须包含“题干”和至少一个“选项A-H”列。');
    }

    final existingKps = await questionRepository.getKnowledgePoints();
    final kpByName = {
      for (final kp in existingKps) '${kp.moduleId}|${kp.name}': kp,
    };
    final existingHashes = await questionRepository.existingHashes();
    final seenHashes = <String>{...existingHashes};
    final questions = <Question>[];
    final newKps = <KnowledgePoint>[];
    final newKpIds = <String>{};
    final issues = <ImportIssue>[];
    final paperGroups = <String, List<String>>{};
    final paperOrder = <String>[];
    final paperDurations = <String, int>{};
    var duplicateCount = 0;
    var sourceRows = 0;

    for (var r = headerIndex + 1; r < rows.length; r++) {
      final row = rows[r];
      if (row.every((cell) => cell.trim().isEmpty)) continue;
      sourceRows++;
      final excelRowNumber = firstRowNumber + r;
      String value(String key) {
        final index = headerMap[key];
        if (index == null || index >= row.length) return '';
        return row[index].trim();
      }

      try {
        final moduleText = value('module');
        final moduleId = _parseModuleId(moduleText);
        if (moduleId == null) {
          throw FormatException('模块“$moduleText”无法识别');
        }
        final stem = value('stem');
        if (stem.isEmpty) throw const FormatException('题干为空');
        final options = <QuestionOption>[];
        for (final entry in optionColumns.entries) {
          final index = entry.value;
          if (index < row.length && row[index].trim().isNotEmpty) {
            options.add(
              QuestionOption(key: entry.key, text: row[index].trim()),
            );
          }
        }
        if (options.length < 2) {
          throw const FormatException('至少需要两个非空选项');
        }
        final answer = _extractAnswer(value('answer'));
        if (answer.isEmpty) throw const FormatException('答案为空');
        final keys = options.map((option) => option.key).toSet();
        if (answer.split('').any((letter) => !keys.contains(letter))) {
          throw const FormatException('答案不在已有选项范围内');
        }
        final kpNameRaw = value('knowledgePoint');
        final kpName = kpNameRaw.isEmpty ? '未分类' : kpNameRaw;
        var kp = kpByName['$moduleId|$kpName'];
        if (kp == null) {
          final custom = KnowledgePoint(
            id: _customKnowledgePointId(moduleId, kpName),
            moduleId: moduleId,
            name: kpName,
            summary: '由导入题库自动创建',
            sortOrder: 900,
          );
          kp = custom;
          if (!newKpIds.contains(custom.id)) {
            newKps.add(custom);
            newKpIds.add(custom.id);
          }
          kpByName['$moduleId|$kpName'] = custom;
        }
        final material = value('material');
        final hash = stableQuestionHash(
          moduleId: moduleId,
          stem: stem,
          options: options,
        );
        if (seenHashes.contains(hash)) {
          duplicateCount++;
          continue;
        }
        seenHashes.add(hash);
        final tags = value('tags')
            .split(RegExp(r'[,，;；、]'))
            .map((tag) => tag.trim())
            .where((tag) => tag.isNotEmpty)
            .toList();
        final typeRaw = value('type');
        final type =
            answer.length > 1 ||
                typeRaw.contains('多选') ||
                typeRaw.toLowerCase() == 'multiple'
            ? 'multiple'
            : 'single';
        final question = Question(
          id: 'q-${hash.substring(0, 20)}',
          moduleId: moduleId,
          knowledgePointId: kp.id,
          material: material.isEmpty ? null : material,
          stem: stem,
          options: options,
          answer: answer,
          explanation: value('explanation'),
          explanationSource: 'original',
          source: value('source').isEmpty ? null : value('source'),
          year: _intValue(value('year')),
          region: value('region').isEmpty ? null : value('region'),
          difficulty: (_intValue(value('difficulty')) ?? 2).clamp(1, 5),
          type: type,
          tags: tags,
          imageUrl: value('imageUrl').isEmpty ? null : value('imageUrl'),
          contentHash: hash,
          createdAt: DateTime.now(),
        );
        questions.add(question);
        final paperTitle = value('paperTitle');
        if (paperTitle.isNotEmpty) {
          if (!paperOrder.contains(paperTitle)) paperOrder.add(paperTitle);
          paperGroups.putIfAbsent(paperTitle, () => []).add(question.id);
          final duration = _intValue(value('paperDuration'));
          if (duration != null && duration > 0) {
            paperDurations[paperTitle] = duration;
          }
        }
      } catch (error) {
        issues.add(
          ImportIssue(
            row: excelRowNumber,
            message: error is FormatException
                ? error.message
                : '题目格式不正确（$error）',
          ),
        );
      }
    }

    final papers = <Paper>[
      for (final title in paperOrder)
        if ((paperGroups[title] ?? const []).isNotEmpty)
          Paper(
            id: _paperId(title, paperGroups[title]!),
            title: title,
            description: '由题库文件导入',
            durationMinutes: paperDurations[title] ?? 30,
            examType: '行测',
            questionIds: paperGroups[title]!,
          ),
    ];

    return ImportPreview(
      fileName: fileName,
      sourceRows: sourceRows,
      questions: questions,
      papers: papers,
      newKnowledgePoints: newKps,
      issues: issues,
      duplicateCount: duplicateCount,
    );
  }

  Uint8List buildTemplateBytes() {
    final excel = Excel.createExcel();
    final sheet = excel[excel.getDefaultSheet() ?? 'Sheet1'];
    const headers = [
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
    sheet.appendRow(headers.map<CellValue?>((h) => TextCellValue(h)).toList());
    sheet.appendRow([
      TextCellValue('言语理解与表达'),
      TextCellValue('逻辑填空'),
      TextCellValue(''),
      TextCellValue('把下面的成语填入横线，最恰当的是……'),
      TextCellValue('选项文本一'),
      TextCellValue('选项文本二'),
      TextCellValue('选项文本三'),
      TextCellValue('选项文本四'),
      TextCellValue('A'),
      TextCellValue('解析内容；没有解析可留空，导入后在题库中调用 AI 补全。'),
      TextCellValue('2025 某省公务员考试（示例）'),
      TextCellValue('2025'),
      TextCellValue('某省'),
      TextCellValue('2'),
      TextCellValue('single'),
      TextCellValue('成语辨析、语境'),
      TextCellValue(''),
      TextCellValue('行测示例卷'),
      TextCellValue('30'),
    ]);
    return Uint8List.fromList(excel.encode() ?? []);
  }

  String? _parseModuleId(Object? value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return null;
    return _moduleAliases[text.toLowerCase()] ?? _moduleAliases[text];
  }

  String? _canonicalHeader(String header) {
    final normalized = header.trim().toLowerCase().replaceAll(' ', '');
    if (normalized.isEmpty) return null;
    const aliases = <String, String>{
      '模块': 'module',
      '科目': 'module',
      'module': 'module',
      'moduleid': 'module',
      '知识点': 'knowledgePoint',
      '考点': 'knowledgePoint',
      'knowledgepoint': 'knowledgePoint',
      '材料': 'material',
      '背景材料': 'material',
      'material': 'material',
      '题干': 'stem',
      '题目': 'stem',
      'stem': 'stem',
      '答案': 'answer',
      '正确答案': 'answer',
      'answer': 'answer',
      '解析': 'explanation',
      '答案解析': 'explanation',
      'explanation': 'explanation',
      '来源': 'source',
      '出处': 'source',
      'source': 'source',
      '年份': 'year',
      'year': 'year',
      '地区': 'region',
      'region': 'region',
      '难度': 'difficulty',
      'difficulty': 'difficulty',
      '题型': 'type',
      'type': 'type',
      '标签': 'tags',
      'tags': 'tags',
      '图片url': 'imageUrl',
      '图片': 'imageUrl',
      'imageurl': 'imageUrl',
      '试卷名称': 'paperTitle',
      '试卷': 'paperTitle',
      'papertitle': 'paperTitle',
      '试卷时长': 'paperDuration',
      '试卷时长（分钟）': 'paperDuration',
      'durationminutes': 'paperDuration',
    };
    return aliases[normalized];
  }

  String _extractAnswer(String raw) {
    final matches = RegExp(r'[A-Ha-h]').allMatches(raw);
    final letters = matches
        .map((match) => match.group(0)!.toUpperCase())
        .toSet();
    final sorted = letters.toList()..sort();
    return sorted.join();
  }

  int? _intValue(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString().trim());
  }

  String _cellText(CellValue? value) {
    if (value == null) return '';
    if (value is TextCellValue) return value.value.text ?? '';
    return value.toString();
  }

  String _customKnowledgePointId(String moduleId, String name) {
    final digest = sha1.convert(utf8.encode('$moduleId|$name')).toString();
    return 'kp-${digest.substring(0, 16)}';
  }

  String _paperId(String title, List<String> ids) {
    final digest = sha1
        .convert(utf8.encode('$title|${ids.join(',')}'))
        .toString();
    return 'paper-${digest.substring(0, 16)}';
  }
}

class BackupService {
  BackupService(this.studyRepository);

  final StudyRepository studyRepository;

  Future<String> exportJson() async {
    final raw = await studyRepository.exportRawData();
    final payload = {
      'format': 'liti-backup',
      'version': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'data': raw,
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  Future<BackupSummary> inspectBackup(String raw) async {
    final data = _decodeBackup(raw);
    final tables = data['data'];
    if (tables is! Map) throw const FormatException('备份文件缺少 data 节点。');
    int count(String table) {
      final value = tables[table];
      return value is List ? value.length : 0;
    }

    return BackupSummary(
      questions: count('questions'),
      attempts: count('attempts'),
      reviewItems: count('review_items'),
      papers: count('papers'),
      exportedAt: DateTime.tryParse(data['exportedAt']?.toString() ?? ''),
    );
  }

  Future<void> restore(String raw) async {
    final data = _decodeBackup(raw);
    final tables = data['data'];
    if (tables is! Map) throw const FormatException('备份文件缺少 data 节点。');
    await studyRepository.replaceAllData(Map<String, dynamic>.from(tables));
  }

  Map<String, dynamic> _decodeBackup(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['format'] != 'liti-backup') {
      throw const FormatException('这不是有效的砺题备份文件。');
    }
    return Map<String, dynamic>.from(decoded);
  }
}

class BackupSummary {
  const BackupSummary({
    required this.questions,
    required this.attempts,
    required this.reviewItems,
    required this.papers,
    this.exportedAt,
  });

  final int questions;
  final int attempts;
  final int reviewItems;
  final int papers;
  final DateTime? exportedAt;
}

// Both the import parser and the UI use the same review policy constants.
int get reviewIntervalCount => ReviewScheduler.intervalDays.length;
