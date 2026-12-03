import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liti/data/ai_service.dart';
import 'package:liti/data/app_database.dart';
import 'package:liti/data/import_service.dart';
import 'package:liti/data/models.dart';
import 'package:liti/data/repositories.dart';
import 'package:liti/data/web_content_service.dart';
import 'package:liti/data/web_question_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AI web generation becomes a validated import preview', () async {
    final answerPayload = jsonEncode({
      'questions': [
        {
          'moduleId': 'general',
          'knowledgePointName': '科技生活',
          'stem': '根据文章，太阳系的中心天体是什么？',
          'options': [
            {'key': 'A', 'text': '地球'},
            {'key': 'B', 'text': '太阳'},
            {'key': 'C', 'text': '月球'},
            {'key': 'D', 'text': '木星'},
          ],
          'answer': 'B',
          'explanation': '文章指出太阳是太阳系的中心天体。',
          'difficulty': 1,
          'tags': ['太阳系'],
        },
      ],
    });
    late Map<String, dynamic> requestBody;
    final client = MockClient((request) async {
      requestBody = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {'content': answerPayload},
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final database = await AppDatabase.inMemory();
    final service = WebQuestionImportService(
      aiService: AiService(client: client),
      importService: ImportService(QuestionRepository(database)),
    );
    final result = await service.generate(
      article: const WebArticle(
        title: '太阳系科普',
        url: 'https://example.com/solar',
        site: 'example.com',
        text:
            '太阳系由太阳和围绕太阳运行的天体组成。太阳是太阳系的中心天体，'
            '八大行星都围绕太阳公转。水星是距离太阳最近的行星。'
            '木星是太阳系中体积最大的行星，拥有众多卫星；土星以壮观的行星环闻名。'
            '太阳的质量占太阳系总质量的绝大部分，为地球提供了稳定的光和热。'
            '太阳系还有矮行星、小行星和彗星等天体。',
        truncated: false,
      ),
      config: const AiConfig(
        baseUrl: 'https://example.com/v1',
        model: 'test-model',
        enabled: true,
      ),
      apiKey: 'test-key',
      count: 3,
    );
    expect(result.preview.validCount, 1);
    final question = result.preview.questions.single;
    expect(question.moduleId, 'general');
    expect(question.answer, 'B');
    expect(question.isAiExplanation, isTrue);
    expect(question.explanation, contains('https://example.com/solar'));
    expect(question.tags, contains('网页出题'));
    final prompt = (requestBody['messages'] as List).last['content'] as String;
    expect(prompt, contains('太阳系由太阳'));
    expect(prompt, contains('最多 3 道'));
    await database.close();
  });
}
