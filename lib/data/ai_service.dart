import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

class AiServiceException implements Exception {
  AiServiceException(this.message);
  final String message;

  @override
  String toString() => message;
}

class AiExplanation {
  const AiExplanation({
    required this.explanation,
    this.method,
    this.optionAnalysis = const {},
  });

  final String explanation;
  final String? method;
  final Map<String, String> optionAnalysis;

  String get formattedText {
    final buffer = StringBuffer();
    buffer.writeln('【解析】');
    buffer.writeln(explanation.trim());
    if (optionAnalysis.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('【选项分析】');
      final keys = optionAnalysis.keys.toList()..sort();
      for (final key in keys) {
        final text = optionAnalysis[key]?.trim();
        if (text != null && text.isNotEmpty) {
          buffer.writeln('$key．$text');
        }
      }
    }
    if (method != null && method!.trim().isNotEmpty) {
      buffer.writeln();
      buffer.writeln('【方法提示】');
      buffer.writeln(method!.trim());
    }
    buffer.writeln();
    buffer.writeln('（AI 生成解析，仅供参考，请结合原题核对。）');
    return buffer.toString().trim();
  }
}

class AiService {
  AiService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  String _endpoint(String baseUrl) {
    var url = baseUrl.trim();
    if (url.isEmpty) {
      throw AiServiceException('请先填写 AI 接口地址。');
    }
    url = url.replaceAll(RegExp(r'/+$'), '');
    if (url.endsWith('/chat/completions')) return url;
    return '$url/chat/completions';
  }

  Uri _uri(String baseUrl) {
    final endpoint = _endpoint(baseUrl);
    final uri = Uri.tryParse(endpoint);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw AiServiceException('AI 接口地址格式不正确，应以 https:// 开头。');
    }
    return uri;
  }

  Future<void> testConnection({
    required AiConfig config,
    required String apiKey,
  }) async {
    if (apiKey.trim().isEmpty) {
      throw AiServiceException('请先填写 API Key。');
    }
    final response = await _send(
      config: config,
      apiKey: apiKey,
      messages: const [
        {'role': 'system', 'content': '你只需要回复“连接成功”四个字，不要输出其他内容。'},
        {'role': 'user', 'content': '请确认连接。'},
      ],
      maxTokens: 20,
      jsonMode: false,
    );
    final content = _extractContent(response);
    if (content.trim().isEmpty) {
      throw AiServiceException('接口返回内容为空，请检查模型配置。');
    }
  }

  Future<AiExplanation> generateExplanation({
    required AiConfig config,
    required String apiKey,
    required Question question,
    String? moduleName,
    String? knowledgePointName,
  }) async {
    if (apiKey.trim().isEmpty) {
      throw AiServiceException('尚未配置 API Key。');
    }
    final optionsText = question.options
        .map((option) => '${option.key}．${option.text}')
        .join('\n');
    final promptBuffer = StringBuffer()
      ..writeln('请为下面这道行测题编写答案解析。')
      ..writeln('模块：${moduleName ?? question.moduleId}')
      ..writeln('知识点：${knowledgePointName ?? question.knowledgePointId}')
      ..writeln('题型：${question.type == 'multiple' ? '多项选择' : '单项选择'}')
      ..writeln('题目：${question.stem}');
    if (question.material != null && question.material!.trim().isNotEmpty) {
      promptBuffer
        ..writeln('材料：')
        ..writeln(question.material);
    }
    promptBuffer
      ..writeln('选项：')
      ..writeln(optionsText)
      ..writeln('题目已给定的正确答案：${normalizeAnswer(question.answer)}')
      ..writeln('注意：不要改变、质疑或重新选择答案，只解释为什么该答案正确、其他选项为何不适合。');
    if (question.explanation.trim().isNotEmpty) {
      promptBuffer
        ..writeln('现有参考解析（可能不完整）：')
        ..writeln(question.explanation);
    }

    final response = await _send(
      config: config,
      apiKey: apiKey,
      messages: [
        {
          'role': 'system',
          'content':
              '你是一名资深公务员考试行测教研员。你的解析必须准确、克制、面向解题迁移，'
              '不编造题干之外的背景。严格按用户要求只输出 JSON 对象，字段为：'
              'explanation（字符串，解析正文）、optionAnalysis（对象，键为选项字母，值为该选项分析）、'
              'method（字符串，可迁移的方法提示，可为空）。不要使用 Markdown 代码围栏。',
        },
        {'role': 'user', 'content': promptBuffer.toString()},
      ],
      maxTokens: 1600,
      jsonMode: true,
    );
    final content = _extractContent(response);
    return _parseExplanation(content);
  }

  /// Converts one chunk of a user-provided document into question JSON.
  ///
  /// The caller validates and previews the result before it reaches the local
  /// database. The prompt deliberately forbids inventing answers.
  Future<List<Map<String, dynamic>>> extractQuestionsFromMaterial({
    required AiConfig config,
    required String apiKey,
    required String text,
    required String fileName,
    required int chunkIndex,
    required int chunkCount,
    required List<ContentModule> modules,
    required List<String> knowledgePointNames,
  }) async {
    final moduleList = modules
        .map((module) => '${module.id}=${module.name}')
        .join('；');
    final kpList = knowledgePointNames.take(80).join('、');
    final prompt = StringBuffer()
      ..writeln('资料文件名：$fileName')
      ..writeln('当前是第 ${chunkIndex + 1}/$chunkCount 段文本。')
      ..writeln('允许的模块 ID：$moduleList')
      ..writeln('已有知识点（优先选用，没有合适的可以自行命名）：$kpList')
      ..writeln('请从下面文本中提取完整题目：')
      ..writeln('----- 文本开始 -----')
      ..writeln(text)
      ..writeln('----- 文本结束 -----');

    final response = await _send(
      config: config,
      apiKey: apiKey,
      messages: [
        {
          'role': 'system',
          'content':
              '你是公务员考试题库整理员。你的唯一任务是从用户提供的资料中提取真实存在的题目，'
              '不得编造原文没有的题目、选项、答案或解析。只返回一个 JSON 对象，不要输出 Markdown 围栏或解释。'
              '顶层结构必须是 {"questions":[...]}。每道题字段：'
              'moduleId（只能取提供的英文模块 ID 之一）、'
              'knowledgePointName（优先使用提供的知识点名称）、'
              'material（共享材料原文，无则为空字符串）、'
              'stem（不含题号的完整题干）、'
              'options（数组，元素为 {"key":"A","text":"..."}，至少两个选项）、'
              'answer（明确给出的答案字母，如 A 或 AB）、'
              'explanation（原文解析，没有则空字符串）、'
              'source（原文来源，没有则空字符串）、year（整数或 null）、region（字符串或 null）、'
              'difficulty（1-5 的整数，按你的判断）、type（single 或 multiple）、tags（字符串数组）。'
              '规则：原文没有明确答案的题目必须跳过，不能猜答案；'
              '跨多个小题共享的材料要分别写入各小题的 material；'
              '选项原文带 A/B/C/D 前缀时应去掉前缀；'
              '如果这一段没有完整题目，返回 {"questions":[]}。',
        },
        {'role': 'user', 'content': prompt.toString()},
      ],
      maxTokens: 4500,
      jsonMode: true,
    );
    final content = _extractContent(response);
    return _parseQuestionList(content);
  }

  /// Generates original exam-style knowledge questions grounded in a public
  /// article. This is intentionally separate from extracting existing questions
  /// from uploaded material.
  Future<List<Map<String, dynamic>>> generateQuestionsFromArticle({
    required AiConfig config,
    required String apiKey,
    required String title,
    required String url,
    required String text,
    required int count,
  }) async {
    final number = count.clamp(1, 10);
    final prompt = StringBuffer()
      ..writeln('文章标题：$title')
      ..writeln('文章来源：$url')
      ..writeln('需要生成的题目数量：最多 $number 道。')
      ..writeln('知识点只能从以下五个中选择：政治常识、法律常识、经济常识、人文历史、科技生活。')
      ..writeln('文章正文：')
      ..writeln('----- 正文开始 -----')
      ..writeln(text)
      ..writeln('----- 正文结束 -----');
    final response = await _send(
      config: config,
      apiKey: apiKey,
      messages: [
        {
          'role': 'system',
          'content':
              '你是一名公务员考试行测常识判断命题员。请只依据用户提供的文章内容，'
              '原创命制四选一的常识判断题，输出 JSON。'
              '要求：1）答案必须能由文章中的事实直接支持，不得依赖文章以外的知识；'
              '2）题目考察稳定的常识理解，不要围绕文章里的临时新闻细节、数字罗列或作者个人观点命题；'
              '3）每道题只有一个正确选项，干扰项要合理但明确错误；'
              '4）解析要说明正确项依据，并指出文章中的对应事实，但不要大段复制原文；'
              '5）文章材料不足时宁可少出题，不要编造；'
              '6）不要输出 Markdown 围栏。'
              '顶层结构必须是 {"questions":[...]}，题目字段为：'
              'moduleId（固定为 general）、knowledgePointName（从给定五个知识点中选）、'
              'stem、options（[{"key":"A","text":"..."}, ...] 共四个）、answer（A/B/C/D）、'
              'explanation、difficulty（1-5）、tags（字符串数组）。',
        },
        {'role': 'user', 'content': prompt.toString()},
      ],
      maxTokens: 4500,
      jsonMode: true,
    );
    final content = _extractContent(response);
    return _parseQuestionList(content);
  }

  /// Extracts a structured knowledge-point checklist from a user document.
  ///
  /// This only reorganizes points that actually appear in the material. It must
  /// not invent new topics or questions.
  Future<List<Map<String, dynamic>>> extractKnowledgePointsFromMaterial({
    required AiConfig config,
    required String apiKey,
    required String text,
    required String fileName,
    required int chunkIndex,
    required int chunkCount,
    required List<ContentModule> modules,
  }) async {
    final moduleList = modules
        .map((module) => '${module.id}=${module.name}')
        .join('；');
    final prompt = StringBuffer()
      ..writeln('资料文件名：$fileName')
      ..writeln('当前是第 ${chunkIndex + 1}/$chunkCount 段文本。')
      ..writeln('允许的模块 ID：$moduleList')
      ..writeln('请把下面资料中明确出现的知识点整理成清单：')
      ..writeln('----- 资料开始 -----')
      ..writeln(text)
      ..writeln('----- 资料结束 -----');

    final response = await _send(
      config: config,
      apiKey: apiKey,
      messages: [
        {
          'role': 'system',
          'content':
              '你是一名公务员考试行测教研员，负责把用户资料整理成知识点清单。'
              '只提取资料中明确出现的知识点或考点，不得编造、扩展或补充资料中没有的主题。'
              '合并重复项，去掉题号、序号和项目符号；不要把“第一章”“模块标题”这类标题本身当成知识点。'
              '按言语理解、数量关系、判断推理、资料分析、常识判断五个模块归类；无法判断时使用 general。'
              '只返回一个 JSON 对象，不要输出 Markdown 围栏或解释。'
              '顶层结构必须是 {"knowledgePoints":[...]}。每个知识点字段：'
              'moduleId（只能取提供的英文模块 ID 之一）、'
              'name（简短、可独立识别的知识点名称）、'
              'summary（资料中对它的说明，没有则为空字符串）、'
              'tips（字符串数组，资料中的方法或记忆提示，没有则为空数组）。'
              '如果这一段没有明确知识点，返回 {"knowledgePoints":[]}。',
        },
        {'role': 'user', 'content': prompt.toString()},
      ],
      maxTokens: 4500,
      jsonMode: true,
    );
    return _parseKnowledgePointList(_extractContent(response));
  }

  /// Generates original practice questions grounded only in one knowledge point.
  ///
  /// This is deliberately separate from material extraction: the model is
  /// allowed to create questions, but the caller must label them as AI-created
  /// and keep them in preview until the user confirms.
  Future<List<Map<String, dynamic>>> generateQuestionsForKnowledgePoint({
    required AiConfig config,
    required String apiKey,
    required String moduleId,
    required String moduleName,
    required String knowledgePointId,
    required String knowledgePointName,
    required String summary,
    required List<String> tips,
    required int count,
    required int difficulty,
  }) async {
    final number = count.clamp(1, 10);
    final tipText = tips
        .map((tip) => tip.trim())
        .where((tip) => tip.isNotEmpty)
        .map((tip) => '- $tip')
        .join('\n');
    final prompt = StringBuffer()
      ..writeln('模块：$moduleName（$moduleId）')
      ..writeln('知识点：$knowledgePointName（$knowledgePointId）')
      ..writeln('知识点说明：${summary.trim().isEmpty ? '无' : summary.trim()}')
      ..writeln('方法提示：')
      ..writeln(tipText.isEmpty ? '无' : tipText)
      ..writeln('目标题量：最多 $number 道。')
      ..writeln('难度：$difficulty（1-5，5 最难）。')
      ..writeln('请围绕这个知识点原创练习题，不要扩展到其他知识点。');

    final response = await _send(
      config: config,
      apiKey: apiKey,
      messages: [
        {
          'role': 'system',
          'content':
              '你是一名公务员考试行测命题员。请根据用户提供的单个知识点，'
              '原创命制四选一练习题并输出 JSON。'
              '这是 AI 原创模拟题，不是历年真题，不得声称题目来自某年某省考试。'
              '要求：1）每道题只考察给定知识点，不得扩展到其他知识点；'
              '2）四个选项互不相同、互斥，只有一个正确选项；'
              '3）答案必须能由稳定的常识、定义、规则或基本方法支持，'
              '不要考临时新闻、易变统计数字或存在争议的说法；'
              '4）解析说明正确项依据，并简要排除主要干扰项；'
              '5）知识点不足以支撑目标题量时宁可少出，不要编造；'
              '6）不要输出 Markdown 围栏。'
              '顶层结构必须是 {"questions":[...]}。题目字段：'
              'moduleId、knowledgePointName、stem、'
              'options（[{"key":"A","text":"..."}, ...] 共四个）、'
              'answer（A/B/C/D）、explanation、difficulty（1-5）、tags（字符串数组）。',
        },
        {'role': 'user', 'content': prompt.toString()},
      ],
      maxTokens: 4500,
      jsonMode: true,
    );
    return _parseQuestionList(_extractContent(response));
  }

  List<Map<String, dynamic>> _parseKnowledgePointList(String content) {
    var raw = content.trim();
    if (raw.startsWith('```')) {
      raw = raw.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      raw = raw.replaceFirst(RegExp(r'\s*```$'), '');
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      throw AiServiceException('AI 返回的知识清单不是有效 JSON，请重试或换用更稳定的模型。');
    }
    dynamic points;
    if (decoded is Map) {
      points = decoded['knowledgePoints'] ?? decoded['points'];
    } else if (decoded is List) {
      points = decoded;
    }
    if (points is! List) {
      throw AiServiceException('AI 返回的 JSON 中没有 knowledgePoints 数组。');
    }
    return [
      for (final item in points)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  List<Map<String, dynamic>> _parseQuestionList(String content) {
    var raw = content.trim();
    if (raw.startsWith('```')) {
      raw = raw.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      raw = raw.replaceFirst(RegExp(r'\s*```$'), '');
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      throw AiServiceException('AI 返回的题目不是有效 JSON，请重试或换用更稳定的模型。');
    }
    dynamic questions;
    if (decoded is Map) {
      questions = decoded['questions'];
      if (questions == null && decoded['stem'] != null) {
        questions = [decoded];
      }
    } else if (decoded is List) {
      questions = decoded;
    }
    if (questions is! List) {
      throw AiServiceException('AI 返回的 JSON 中没有 questions 数组。');
    }
    return [
      for (final item in questions)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  Future<http.Response> _send({
    required AiConfig config,
    required String apiKey,
    required List<Map<String, String>> messages,
    required int maxTokens,
    required bool jsonMode,
  }) async {
    final uri = _uri(config.baseUrl);
    final payload = <String, dynamic>{
      'model': config.model.trim(),
      'messages': messages,
      'temperature': 0.25,
      'max_tokens': maxTokens,
      if (jsonMode) 'response_format': {'type': 'json_object'},
    };
    http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${apiKey.trim()}',
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 90));
    } on Exception catch (error) {
      throw AiServiceException('网络请求失败：$error');
    }

    if ((response.statusCode == 400 || response.statusCode == 422) &&
        jsonMode) {
      payload.remove('response_format');
      try {
        response = await _client
            .post(
              uri,
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer ${apiKey.trim()}',
              },
              body: jsonEncode(payload),
            )
            .timeout(const Duration(seconds: 90));
      } on Exception catch (error) {
        throw AiServiceException('网络请求失败：$error');
      }
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AiServiceException(_errorMessage(response));
    }
    return response;
  }

  String _errorMessage(http.Response response) {
    String detail = '';
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map) {
        final error = decoded['error'];
        if (error is Map && error['message'] != null) {
          detail = error['message'].toString();
        } else if (decoded['message'] != null) {
          detail = decoded['message'].toString();
        }
      }
    } catch (_) {}
    if (detail.length > 220) detail = '${detail.substring(0, 220)}…';
    final hint = switch (response.statusCode) {
      401 || 403 => '密钥无效或没有权限',
      404 => '接口路径不存在，请检查 Base URL',
      429 => '请求过于频繁或额度不足',
      >= 500 => '服务端暂时不可用',
      _ => '请求失败',
    };
    return detail.isEmpty
        ? '$hint（HTTP ${response.statusCode}）'
        : '$hint（HTTP ${response.statusCode}）：$detail';
  }

  String _extractContent(http.Response response) {
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map) throw const FormatException('not an object');
      final choices = decoded['choices'];
      if (choices is! List || choices.isEmpty) {
        throw const FormatException('no choices');
      }
      final first = choices.first;
      if (first is! Map) throw const FormatException('bad choice');
      final message = first['message'];
      if (message is Map) {
        final content = message['content'];
        if (content is String) return content;
        if (content is List) {
          final buffer = StringBuffer();
          for (final part in content) {
            if (part is Map && part['text'] != null) {
              buffer.write(part['text']);
            }
          }
          return buffer.toString();
        }
      }
      final text = first['text'];
      if (text is String) return text;
      throw const FormatException('no content');
    } on FormatException {
      throw AiServiceException('接口返回格式异常，可能不是 OpenAI 兼容接口。');
    } catch (_) {
      throw AiServiceException('无法解析接口返回内容。');
    }
  }

  AiExplanation _parseExplanation(String content) {
    var raw = content.trim();
    if (raw.startsWith('```')) {
      raw = raw.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      raw = raw.replaceFirst(RegExp(r'\s*```$'), '');
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final explanation = (decoded['explanation'] ?? '').toString().trim();
        final method = (decoded['method'] ?? '').toString().trim();
        final analysisRaw = decoded['optionAnalysis'];
        final analysis = <String, String>{};
        if (analysisRaw is Map) {
          analysisRaw.forEach((key, value) {
            analysis[key.toString().toUpperCase()] = value.toString().trim();
          });
        }
        if (explanation.isNotEmpty) {
          return AiExplanation(
            explanation: explanation,
            method: method.isEmpty ? null : method,
            optionAnalysis: analysis,
          );
        }
      }
    } catch (_) {}
    if (raw.isEmpty) {
      throw AiServiceException('模型没有返回解析内容，请重试。');
    }
    return AiExplanation(explanation: raw);
  }
}
