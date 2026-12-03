import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:parquet/parquet.dart';

import 'import_service.dart';
import 'models.dart';

class OnlineSourceException implements Exception {
  OnlineSourceException(this.message);
  final String message;

  @override
  String toString() => message;
}

class OnlineSourceDefinition {
  const OnlineSourceDefinition({
    required this.id,
    required this.title,
    required this.description,
    required this.license,
    required this.sourcePage,
    required this.expectedQuestions,
    required this.coverage,
    this.warning,
  });

  final String id;
  final String title;
  final String description;
  final String license;
  final String sourcePage;
  final String expectedQuestions;
  final String coverage;
  final String? warning;
}

class OnlineSourceService {
  OnlineSourceService({required this.importService, http.Client? client})
    : _client = client ?? http.Client();

  final ImportService importService;
  final http.Client _client;

  static const int maxDownloadBytes = 50 * 1024 * 1024;
  static const Duration timeout = Duration(seconds: 180);

  static const logiqa = OnlineSourceDefinition(
    id: 'logiqa_zh',
    title: 'LogiQA 2.0 中文逻辑题',
    description:
        '来自公务员考试的逻辑推理题，含中文材料、问题与四个选项。'
        '导入后为“判断推理 · 逻辑判断”，没有解析的题可再用 AI 补全。',
    license: 'CC BY-NC-SA 4.0 · 仅限个人非商业使用',
    sourcePage: 'https://github.com/csitfun/LogiQA2.0',
    expectedQuestions: '约 1.59 万题',
    coverage: '判断推理',
    warning: '训练集包含练习题，不全是历年真题；原题无解析。',
  );

  static const ceval = OnlineSourceDefinition(
    id: 'ceval_civil_servant',
    title: 'C-Eval 公务员基础题',
    description:
        'C-Eval 的 civil_servant 子集，覆盖公务员应知应会的综合基础，'
        '全部为四选一题，适合作为常识与背景知识补充。',
    license: 'CC BY-NC-SA 4.0 · 仅限个人非商业使用',
    sourcePage: 'https://huggingface.co/datasets/ceval/ceval-exam',
    expectedQuestions: '481 题',
    coverage: '常识判断 / 综合基础',
  );

  static const List<OnlineSourceDefinition> builtinSources = [logiqa, ceval];

  Future<ImportPreview> fetchBuiltin(
    OnlineSourceDefinition source, {
    void Function(String message)? onProgress,
  }) async {
    switch (source.id) {
      case 'logiqa_zh':
        return fetchLogiQA(onProgress: onProgress);
      case 'ceval_civil_servant':
        return fetchCeval(onProgress: onProgress);
      default:
        throw OnlineSourceException('未知的内置在线题库源。');
    }
  }

  Future<ImportPreview> fetchLogiQA({
    void Function(String message)? onProgress,
  }) async {
    const splits = ['train_zh.txt', 'dev_zh.txt', 'test_zh.txt'];
    final questions = <Map<String, dynamic>>[];
    var malformed = 0;
    for (var i = 0; i < splits.length; i++) {
      final split = splits[i];
      onProgress?.call('正在下载 LogiQA 数据 ${i + 1}/${splits.length}…');
      final bytes = await _downloadFirst([
        'https://cdn.jsdelivr.net/gh/csitfun/LogiQA2.0@main/logiqa/DATA/LOGIQA/$split',
        'https://raw.githubusercontent.com/csitfun/LogiQA2.0/main/logiqa/DATA/LOGIQA/$split',
      ], label: 'LogiQA $split');
      final text = utf8.decode(bytes, allowMalformed: true);
      onProgress?.call('正在整理 ${split.replaceAll('_zh.txt', '')} 数据…');
      final parsed = parseLogiQaJsonl(text);
      questions.addAll(parsed.questions);
      malformed += parsed.malformed;
    }
    if (questions.isEmpty) {
      throw OnlineSourceException('LogiQA 数据解析后没有可用题目。');
    }
    onProgress?.call('校验 ${questions.length} 道题并检测重复…');
    final preview = await _previewFromQuestions(
      questions,
      fileName: 'LogiQA-中文逻辑题.json',
    );
    if (preview.validCount == 0) {
      throw OnlineSourceException(
        '没有可新增的 LogiQA 题目，可能已经导入过该题库。'
        '${malformed > 0 ? '（另有 $malformed 条源数据格式异常）' : ''}',
      );
    }
    return preview;
  }

  Future<ImportPreview> fetchCeval({
    void Function(String message)? onProgress,
  }) async {
    const splits = ['test', 'val', 'dev'];
    final questions = <Map<String, dynamic>>[];
    for (var i = 0; i < splits.length; i++) {
      final split = splits[i];
      onProgress?.call('正在下载 C-Eval 公务员题 ${i + 1}/${splits.length}…');
      final path = '$split-00000-of-00001.parquet';
      final bytes = await _downloadFirst([
        'https://hf-mirror.com/datasets/ceval/ceval-exam/resolve/main/civil_servant/$path',
        'https://huggingface.co/datasets/ceval/ceval-exam/resolve/main/civil_servant/$path',
      ], label: 'C-Eval $split');
      onProgress?.call('正在整理 C-Eval $split 数据…');
      try {
        questions.addAll(parseCevalParquet(bytes));
      } catch (error) {
        throw OnlineSourceException('C-Eval $split 数据解析失败：$error');
      }
    }
    if (questions.isEmpty) {
      throw OnlineSourceException('C-Eval 数据解析后没有可用题目。');
    }
    onProgress?.call('校验 ${questions.length} 道题并检测重复…');
    final preview = await _previewFromQuestions(
      questions,
      fileName: 'C-Eval-公务员基础.json',
    );
    if (preview.validCount == 0) {
      throw OnlineSourceException('没有可新增的 C-Eval 题目，可能已经导入过。');
    }
    return preview;
  }

  Future<ImportPreview> fetchCustomUrl(
    String rawUrl, {
    void Function(String message)? onProgress,
  }) async {
    final url = _validatedUri(rawUrl);
    onProgress?.call('正在下载自定义题库…');
    final bytes = await _download(url.toString(), label: '自定义题库');
    final path = url.path.toLowerCase();
    final mime = _lastMimeType ?? '';
    String fileName;
    if (path.endsWith('.json') || mime.contains('json')) {
      fileName = _fileNameFromUrl(url, 'custom-source.json');
    } else if (path.endsWith('.csv') || mime.contains('csv')) {
      fileName = _fileNameFromUrl(url, 'custom-source.csv');
    } else if (path.endsWith('.xlsx') || mime.contains('spreadsheetml')) {
      fileName = _fileNameFromUrl(url, 'custom-source.xlsx');
    } else {
      throw OnlineSourceException(
        '自定义源 URL 需指向 .json、.csv 或 .xlsx 文件，'
        '且文件格式需与应用程序导入模板一致。',
      );
    }
    onProgress?.call('正在校验并去重…');
    final preview = await importService.parseFile(
      fileName: fileName,
      bytes: bytes,
    );
    if (preview.validCount == 0) {
      throw OnlineSourceException('该在线文件中没有可新增的题目。');
    }
    return preview;
  }

  ({List<Map<String, dynamic>> questions, int malformed}) parseLogiQaJsonl(
    String text,
  ) {
    final questions = <Map<String, dynamic>>[];
    var malformed = 0;
    final lines = const LineSplitter().convert(text);
    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      try {
        final raw = jsonDecode(trimmed);
        if (raw is! Map) {
          malformed++;
          continue;
        }
        final map = Map<String, dynamic>.from(raw);
        final stem = (map['question'] ?? '').toString().trim();
        final material = (map['text'] ?? '').toString().trim();
        final rawOptions = map['options'];
        final answerIndex = map['answer'] is num
            ? (map['answer'] as num).toInt()
            : int.tryParse('${map['answer']}');
        if (stem.isEmpty ||
            rawOptions is! List ||
            rawOptions.length < 2 ||
            answerIndex == null ||
            answerIndex < 0 ||
            answerIndex >= rawOptions.length) {
          malformed++;
          continue;
        }
        final options = <Map<String, String>>[];
        for (
          var optionIndex = 0;
          optionIndex < rawOptions.length && optionIndex < 8;
          optionIndex++
        ) {
          final optionText = rawOptions[optionIndex]
              .toString()
              .trim()
              .replaceFirst(RegExp(r'^[A-Ha-h]\s*[.．、:：)）]\s*'), '');
          if (optionText.isEmpty) continue;
          options.add({
            'key': String.fromCharCode(65 + optionIndex),
            'text': optionText,
          });
        }
        if (options.length < 2) {
          malformed++;
          continue;
        }
        questions.add({
          'moduleId': 'judgment',
          'knowledgePointName': '逻辑判断',
          'material': material,
          'stem': stem,
          'options': options,
          'answer': String.fromCharCode(65 + answerIndex),
          'explanation': '',
          'source': 'LogiQA 2.0（CC BY-NC-SA 4.0）',
          'difficulty': 3,
          'type': 'single',
          'tags': ['在线题库', '逻辑推理', 'LogiQA'],
        });
      } catch (_) {
        malformed++;
      }
    }
    return (questions: questions, malformed: malformed);
  }

  List<Map<String, dynamic>> parseCevalParquet(Uint8List bytes) {
    final questions = <Map<String, dynamic>>[];
    final reader = ParquetReader.fromBytes(bytes);
    final table = reader.readTableSync();
    for (var rowIndex = 0; rowIndex < table.numRows; rowIndex++) {
      final row = table.row(rowIndex).toMap();
      final stem = (row['question'] ?? '').toString().trim();
      if (stem.isEmpty) continue;
      final options = <Map<String, String>>[
        for (final key in const ['A', 'B', 'C', 'D'])
          if ((row[key] ?? '').toString().trim().isNotEmpty)
            {'key': key, 'text': row[key].toString().trim()},
      ];
      final answer = normalizeAnswer(row['answer']?.toString() ?? '');
      if (options.length < 2 || answer.isEmpty) continue;
      questions.add({
        'moduleId': 'general',
        'knowledgePointName': '公务员基础综合',
        'stem': stem,
        'options': options,
        'answer': answer,
        'explanation': (row['explanation'] ?? '').toString().trim(),
        'source': 'C-Eval civil_servant（CC BY-NC-SA 4.0）',
        'difficulty': 2,
        'type': answer.length > 1 ? 'multiple' : 'single',
        'tags': ['在线题库', 'C-Eval', '公务员基础'],
      });
    }
    return questions;
  }

  Future<ImportPreview> _previewFromQuestions(
    List<Map<String, dynamic>> questions, {
    required String fileName,
  }) {
    final payload = jsonEncode({'questions': questions});
    return importService.parseFile(
      fileName: fileName,
      bytes: Uint8List.fromList(utf8.encode(payload)),
    );
  }

  Uri _validatedUri(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      throw OnlineSourceException('请输入有效的 http(s) 题库地址。');
    }
    return uri;
  }

  String _fileNameFromUrl(Uri uri, String fallback) {
    final segment = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
    if (segment.isEmpty) return fallback;
    final cleaned = Uri.decodeComponent(segment);
    return cleaned.length > 100 ? cleaned.substring(0, 100) : cleaned;
  }

  String? _lastMimeType;

  Future<Uint8List> _downloadFirst(
    List<String> urls, {
    required String label,
  }) async {
    final errors = <String>[];
    for (final url in urls) {
      try {
        return await _download(url, label: label);
      } catch (error) {
        errors.add(error.toString());
      }
    }
    throw OnlineSourceException('$label 下载失败：${errors.join('；')}');
  }

  Future<Uint8List> _download(String url, {required String label}) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) {
      throw OnlineSourceException('$label 地址无效。');
    }
    final response = await _client
        .get(
          uri,
          headers: const {
            'User-Agent': 'Liti/1.0 (personal study app)',
            'Accept': '*/*',
          },
        )
        .timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw OnlineSourceException('$label 下载失败（HTTP ${response.statusCode}）。');
    }
    if (response.bodyBytes.length > maxDownloadBytes) {
      throw OnlineSourceException('$label 文件超过 50 MB，已中止。');
    }
    _lastMimeType = response.headers['content-type']?.toLowerCase();
    return response.bodyBytes;
  }
}
