import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liti/data/ai_service.dart';
import 'package:liti/data/models.dart';

void main() {
  const config = AiConfig(
    baseUrl: 'https://example.com/v1',
    model: 'test-model',
    enabled: true,
  );
  const question = Question(
    id: 'q1',
    moduleId: 'verbal',
    knowledgePointId: 'verbal-logic',
    stem: '测试题干，横线处应填入？',
    options: [
      QuestionOption(key: 'A', text: '甲'),
      QuestionOption(key: 'B', text: '乙'),
      QuestionOption(key: 'C', text: '丙'),
      QuestionOption(key: 'D', text: '丁'),
    ],
    answer: 'B',
    difficulty: 2,
  );

  test(
    'AI service sends a compatible request and parses JSON output',
    () async {
      late Map<String, dynamic> body;
      final client = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://example.com/v1/chat/completions',
        );
        expect(request.headers['Authorization'], 'Bearer secret-key');
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {
                  'content': jsonEncode({
                    'explanation': '乙项与题目语境最匹配。',
                    'optionAnalysis': {'A': '不符合语境。', 'B': '正确。'},
                    'method': '先找语境提示，再排除。',
                  }),
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final service = AiService(client: client);
      final result = await service.generateExplanation(
        config: config,
        apiKey: 'secret-key',
        question: question,
        moduleName: '言语理解与表达',
        knowledgePointName: '逻辑填空',
      );
      expect(result.explanation, contains('语境'));
      expect(result.optionAnalysis['B'], '正确。');
      expect(body['model'], 'test-model');
      expect((body['messages'] as List).last['content'], contains('正确答案：B'));
    },
  );

  test('AI service reports HTTP authentication errors', () async {
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'error': {'message': 'invalid api key'},
        }),
        401,
        headers: {'content-type': 'application/json'},
      );
    });
    final service = AiService(client: client);
    expect(
      () => service.generateExplanation(
        config: config,
        apiKey: 'bad-key',
        question: question,
      ),
      throwsA(isA<AiServiceException>()),
    );
  });
}
