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
