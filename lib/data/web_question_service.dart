import 'dart:convert';
import 'dart:typed_data';

import 'ai_service.dart';
import 'import_service.dart';
import 'models.dart';
import 'web_content_service.dart';

class WebQuestionException implements Exception {
  WebQuestionException(this.message);
  final String message;

  @override
  String toString() => message;
}

class WebQuestionResult {
  const WebQuestionResult({
    required this.preview,
    required this.usedCharacters,
    required this.truncated,
  });

  final ImportPreview preview;
  final int usedCharacters;
  final bool truncated;
}

class WebQuestionImportService {
  WebQuestionImportService({
    required this.aiService,
    required this.importService,
  });

  final AiService aiService;
  final ImportService importService;

  static const int maxAiCharacters = 12000;
  static const Set<String> allowedKnowledgePoints = {
    '政治常识',
    '法律常识',
    '经济常识',
    '人文历史',
    '科技生活',
  };

  Future<WebQuestionResult> generate({
    required WebArticle article,
    required AiConfig config,
    required String apiKey,
    required int count,
  }) async {
    var input = article.text.trim();
    var truncated = article.truncated;
    if (input.length > maxAiCharacters) {
      var cut = maxAiCharacters;
      final boundary = input.lastIndexOf(RegExp(r'[。！？\n]'), cut);
      if (boundary > maxAiCharacters * 0.7) cut = boundary;
      input = input.substring(0, cut);
      truncated = true;
    }
    if (input.length < 120) {
      throw WebQuestionException('文章正文过短，无法生成有效题目。');
    }
    final questions = await aiService.generateQuestionsFromArticle(
      config: config,
      apiKey: apiKey,
      title: article.title,
      url: article.url,
      text: input,
      count: count,
    );
    final normalized = <Map<String, dynamic>>[];
    for (final raw in questions) {
      final question = _normalize(raw, article);
      if (question != null) normalized.add(question);
    }
    if (normalized.isEmpty) {
      throw WebQuestionException('AI 没有返回可用题目，请换一篇材料更完整的文章，或换用能力更强的模型后重试。');
    }
    final payload = jsonEncode({'questions': normalized});
    final safeTitle = article.title
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .trim();
    final fileName = safeTitle.isEmpty
        ? '网页出题.json'
        : '网页出题-${safeTitle.length > 50 ? safeTitle.substring(0, 50) : safeTitle}.json';
    final preview = await importService.parseFile(
      fileName: fileName,
      bytes: Uint8List.fromList(utf8.encode(payload)),
    );
    return WebQuestionResult(
      preview: preview,
      usedCharacters: input.length,
      truncated: truncated,
    );
  }

  Map<String, dynamic>? _normalize(
    Map<String, dynamic> raw,
    WebArticle article,
  ) {
    final stem = (raw['stem'] ?? raw['question'] ?? '').toString().trim();
    if (stem.isEmpty) return null;
    final options = <Map<String, String>>[];
    final rawOptions = raw['options'];
    if (rawOptions is List) {
      for (var i = 0; i < rawOptions.length; i++) {
        final item = rawOptions[i];
        if (item is Map) {
          final key = (item['key'] ?? '').toString().trim().toUpperCase();
          final text = (item['text'] ?? item['value'] ?? '').toString().trim();
          if (text.isNotEmpty) {
            options.add({
              'key': key.isEmpty ? String.fromCharCode(65 + i) : key,
              'text': text,
            });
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
    final keys = options.map((option) => option['key']).toSet();
    if (answer.split('').any((letter) => !keys.contains(letter))) {
      return null;
    }
    final kpRaw =
        (raw['knowledgePointName'] ?? raw['knowledgePoint'] ?? raw['知识点'] ?? '')
            .toString()
            .trim();
    final knowledgePoint = allowedKnowledgePoints.contains(kpRaw)
        ? kpRaw
        : '科技生活';
    final tags = <String>{'网页出题', 'AI原创题'};
    if (raw['tags'] is List) {
      for (final tag in raw['tags'] as List) {
        final clean = tag.toString().trim();
        if (clean.isNotEmpty) tags.add(clean);
      }
    }
    final rawExplanation = (raw['explanation'] ?? raw['解析'] ?? '')
        .toString()
        .trim();
    final difficulty =
        (raw['difficulty'] is num
                ? (raw['difficulty'] as num).toInt()
                : int.tryParse('${raw['difficulty']}') ?? 3)
            .clamp(1, 5);
    final explanation = [
      if (rawExplanation.isNotEmpty) rawExplanation,
      '资料来源：${article.title}\n${article.url}',
      '（本题由 AI 基于上述网页内容生成，仅用于个人学习，请核对事实。）',
    ].join('\n\n');
    return {
      'moduleId': 'general',
      'knowledgePointName': knowledgePoint,
      'stem': stem,
      'options': options,
      'answer': answer,
      'explanation': explanation,
      'explanationSource': 'ai',
      'source': '网页出题 · ${article.site}',
      'difficulty': difficulty,
      'type': 'single',
      'tags': tags.toList(),
    };
  }
}
