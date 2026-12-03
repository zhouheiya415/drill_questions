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
