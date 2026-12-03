import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liti/data/ai_service.dart';
import 'package:liti/data/app_database.dart';
import 'package:liti/data/document_ai_import_service.dart';
import 'package:liti/data/document_text_extractor.dart';
import 'package:liti/data/import_service.dart';
import 'package:liti/data/models.dart';
import 'package:liti/data/repositories.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AI material parsing produces a validated import preview', () async {
    late Map<String, dynamic> requestBody;
    final client = MockClient((request) async {
      requestBody = jsonDecode(request.body) as Map<String, dynamic>;
      final content = jsonEncode({
        'questions': [
          {
            'moduleId': 'verbal',
            'knowledgePointName': '逻辑填空',
            'material': '共享材料',
            'stem': '资料中明确给出的一道题，横线处应填入？',
            'options': [
              {'key': 'A', 'text': '甲'},
              {'key': 'B', 'text': '乙'},
              {'key': 'C', 'text': '丙'},
              {'key': 'D', 'text': '丁'},
            ],
            'answer': 'C',
            'explanation': '原文解析。',
            'source': '用户资料',
            'difficulty': 2,
            'type': 'single',
            'tags': ['资料导入'],
          },
        ],
      });
      return http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {'content': content},
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final database = await AppDatabase.inMemory();
    final importService = ImportService(QuestionRepository(database));
    final service = DocumentAiImportService(
      aiService: AiService(client: client),
      importService: importService,
    );
    final catalog = const ContentCatalog(
      phases: [],
      modules: [
        ContentModule(
          id: 'verbal',
          name: '言语理解与表达',
          shortName: '言语',
          description: '',
          color: '#356859',
          icon: 'forum',
          knowledgePoints: [
            KnowledgePoint(
              id: 'verbal-logic',
              moduleId: 'verbal',
              name: '逻辑填空',
              summary: '',
            ),
          ],
        ),
      ],
    );
    final result = await service.parseDocument(
      document: const ExtractedDocument(
        fileName: '资料.docx',
        kind: 'DOCX',
        text: '第一题：资料中明确给出的一道题，横线处应填入？A 甲 B 乙 C 丙 D 丁 答案：C',
      ),
      config: const AiConfig(
        baseUrl: 'https://example.com/v1',
        model: 'test-model',
        enabled: true,
      ),
      apiKey: 'test-key',
      catalog: catalog,
      onProgress: (_, _) {},
    );
    expect(result.preview.validCount, 1);
    expect(result.preview.questions.single.answer, 'C');
    expect(result.preview.questions.single.material, '共享材料');
    expect(result.failedChunks, 0);
    expect(requestBody['response_format'], isNotNull);
    expect(
      (requestBody['messages'] as List).last['content'],
      contains('资料.docx'),
    );
    await database.close();
  });

  test('chunk splitter stays within size limit', () {
    final text = List.filled(
      400,
      '第一段材料，用于测试文本分段。\n\n第二段材料，继续测试。',
    ).join('\n\n');
    final chunks = DocumentAiImportService.splitIntoChunks(text);
    expect(chunks.length, greaterThan(1));
    expect(
      chunks.every(
        (chunk) => chunk.length <= DocumentAiImportService.chunkSize,
      ),
      isTrue,
    );
  });
}
