import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liti/data/app_database.dart';
import 'package:liti/data/import_service.dart';
import 'package:liti/data/online_source_service.dart';
import 'package:liti/data/repositories.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('LogiQA JSONL conversion maps zero-based answers and options', () async {
    final database = await AppDatabase.inMemory();
    final service = OnlineSourceService(
      importService: ImportService(QuestionRepository(database)),
    );
    final jsonl = [
      jsonEncode({
        'example_id': 1,
        'answer': 1,
        'text': '共享材料',
        'question': '以下哪项正确？',
        'options': ['A. 甲', 'B. 乙', 'C. 丙', 'D. 丁'],
      }),
      jsonEncode({
        'example_id': 2,
        'answer': 9,
        'text': '',
        'question': '坏数据',
        'options': ['甲', '乙'],
      }),
      'not json',
    ].join('\n');
    final parsed = service.parseLogiQaJsonl(jsonl);
    expect(parsed.questions.length, 1);
    expect(parsed.malformed, 2);
    final question = parsed.questions.single;
    expect(question['answer'], 'B');
    expect(question['material'], '共享材料');
    expect((question['options'] as List).first['text'], '甲');
    expect(question['moduleId'], 'judgment');
    await database.close();
  });

  test(
    'custom URL source validates a JSON pack through the normal importer',
    () async {
      final database = await AppDatabase.inMemory();
      final importService = ImportService(QuestionRepository(database));
      final client = MockClient((request) async {
        final payload = {
          'questions': [
            {
              'moduleId': 'verbal',
              'knowledgePointName': '逻辑填空',
              'stem': '在线自定义源题目，横线处应填什么？',
              'options': [
                {'key': 'A', 'text': '甲'},
                {'key': 'B', 'text': '乙'},
              ],
              'answer': 'A',
              'explanation': '甲正确。',
            },
          ],
        };
        return http.Response(
          jsonEncode(payload),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final service = OnlineSourceService(
        importService: importService,
        client: client,
      );
      final preview = await service.fetchCustomUrl(
        'https://example.com/questions.json',
      );
      expect(preview.validCount, 1);
      expect(preview.questions.single.answer, 'A');
      await database.close();
    },
  );
}
