import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:liti/data/app_database.dart';
import 'package:liti/data/import_service.dart';
import 'package:liti/data/repositories.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('JSON import creates questions, knowledge points and papers', () async {
    final database = await AppDatabase.inMemory();
    final repository = QuestionRepository(database);
    final service = ImportService(repository);
    const payload = {
      'questions': [
        {
          'id': 'src-1',
          'moduleId': 'verbal',
          'knowledgePointId': 'custom-logic',
          'knowledgePointName': '逻辑填空',
          'stem': '这是一道用于测试的题目，横线处应填入？',
          'options': [
            {'key': 'A', 'text': '甲'},
            {'key': 'B', 'text': '乙'},
            {'key': 'C', 'text': '丙'},
            {'key': 'D', 'text': '丁'},
          ],
          'answer': 'B',
          'explanation': '乙最符合语境。',
          'difficulty': 2,
        },
        {
          'id': 'src-2',
          'moduleId': '数量关系',
          'knowledgePointId': 'quant-test',
          'stem': '1+1 等于多少？',
          'options': [
            {'key': 'A', 'text': '1'},
            {'key': 'B', 'text': '2'},
          ],
          'answer': 'B',
        },
      ],
      'papers': [
        {
          'id': 'paper-src',
          'title': '测试套卷',
          'durationMinutes': 15,
          'questionIds': ['src-1', 'src-2'],
        },
      ],
    };
    final preview = await service.parseFile(
      fileName: 'questions.json',
      bytes: Uint8List.fromList(utf8.encode(jsonEncode(payload))),
    );
    expect(preview.validCount, 2);
    expect(preview.papers.length, 1);
    expect(preview.newKnowledgePoints.length, 2);
    expect(preview.issues, isEmpty);

    final result = await service.commit(preview);
    expect(result.importedQuestions, 2);
    expect(result.importedPapers, 1);
    expect(await repository.countQuestions(), 2);
    final questions = await repository.getQuestions();
    expect(questions.any((q) => q.answer == 'B'), isTrue);
    final papers = await repository.getPapers();
    expect(papers.single.questionIds.length, 2);

    final duplicatePreview = await service.parseFile(
      fileName: 'questions.json',
      bytes: Uint8List.fromList(utf8.encode(jsonEncode(payload))),
    );
    expect(duplicatePreview.validCount, 0);
    expect(duplicatePreview.duplicateCount, 2);
    await database.close();
  });

  test('CSV import validates missing answers and skips bad rows', () async {
    final database = await AppDatabase.inMemory();
    final repository = QuestionRepository(database);
    final service = ImportService(repository);
    const csv = '''模块,知识点,题干,选项A,选项B,答案,解析
言语,逻辑填空,"题干，包含逗号",甲,乙,B,解析内容
数量关系,工程问题,缺少答案的题,3,4,,无
''';
    final preview = await service.parseFile(
      fileName: 'questions.csv',
      bytes: Uint8List.fromList(utf8.encode(csv)),
    );
    expect(preview.validCount, 1);
    expect(preview.issues.length, 1);
    expect(preview.issues.first.label, contains('答案'));
    await database.close();
  });

  test('generated Excel template can be parsed by the importer', () async {
    final database = await AppDatabase.inMemory();
    final repository = QuestionRepository(database);
    final service = ImportService(repository);
    final bytes = service.buildTemplateBytes();
    expect(bytes.length, greaterThan(1000));
    final preview = await service.parseFile(
      fileName: 'template.xlsx',
      bytes: bytes,
    );
    expect(preview.validCount, 1);
    expect(preview.papers.length, 1);
    expect(preview.issues, isEmpty);
    await database.close();
  });
}
