import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liti/data/ai_service.dart';
import 'package:liti/data/app_database.dart';
import 'package:liti/data/import_service.dart';
import 'package:liti/data/knowledge_list_service.dart';
import 'package:liti/data/models.dart';
import 'package:liti/data/repositories.dart';
import 'package:liti/data/xlsx_codec.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const catalog = ContentCatalog(
    phases: [],
    modules: [
      ContentModule(
        id: 'general',
        name: '常识判断',
        shortName: '常识',
        description: '',
        color: '#356859',
        icon: 'public',
        knowledgePoints: [
          KnowledgePoint(
            id: 'general-politics',
            moduleId: 'general',
            name: '政治常识',
            summary: '国家制度与公民权利',
            tips: ['先判断制度层级', '注意题干限定词'],
          ),
        ],
      ),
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
            summary: '语境与词语搭配',
          ),
        ],
      ),
    ],
  );

  AiConfig config() => const AiConfig(
    baseUrl: 'https://example.com/v1',
    model: 'test-model',
    enabled: true,
  );

  KnowledgeListService serviceFor(AppDatabase database, {http.Client? client}) {
    final repository = QuestionRepository(database);
    return KnowledgeListService(
      aiService: AiService(client: client),
      importService: ImportService(repository),
      questionRepository: repository,
      catalog: catalog,
    );
  }

  Future<void> seedCatalog(QuestionRepository repository) async {
    await repository.insertBuiltInKnowledgePoints(catalog.allKnowledgePoints);
  }

  test(
    'CSV knowledge list carries merged modules and strips numbering',
    () async {
      final database = await AppDatabase.inMemory();
      final service = serviceFor(database);
      const csv = '''知识清单
模块,知识点,说明
常识判断,1. 政治常识,国家制度
,法律常识,法律基础
言语理解与表达,逻辑填空,语境
,逻辑填空,重复项
''';
      final result = await service.parseTable(
        fileName: 'knowledge.csv',
        bytes: Uint8List.fromList(utf8.encode(csv)),
      );
      expect(result.points.length, 3);
      expect(result.points[0].name, '政治常识');
      expect(result.points[0].moduleId, 'general');
      expect(result.points[1].name, '法律常识');
      expect(result.points[1].moduleId, 'general');
      expect(result.points[2].moduleId, 'verbal');
      await database.close();
    },
  );

  test('XLSX knowledge list parses and rejects missing name column', () async {
    final database = await AppDatabase.inMemory();
    final service = serviceFor(database);
    final bytes = XlsxCodec.build(
      sheetName: '知识清单',
      rows: const [
        ['模块', '知识点', '说明'],
        ['常识判断', '科技生活', '生活中的科学'],
      ],
    );
    final result = await service.parseTable(
      fileName: 'knowledge.xlsx',
      bytes: bytes,
    );
    expect(result.points.single.name, '科技生活');
    expect(result.points.single.moduleId, 'general');

    expect(
      () => service.parseTable(
        fileName: 'bad.csv',
        bytes: Uint8List.fromList(utf8.encode('模块,说明\n常识,不是知识点\n')),
      ),
      throwsA(isA<FormatException>()),
    );
    await database.close();
  });

  test(
    'AI structures free text, normalizes modules and deduplicates',
    () async {
      late String prompt;
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        prompt = (body['messages'] as List).last['content'] as String;
        final content = jsonEncode({
          'knowledgePoints': [
            {
              'moduleId': '常识判断',
              'name': '1. 政治常识',
              'summary': '国家制度',
              'tips': ['记宪法'],
            },
            {'moduleId': 'general', 'name': '政治常识', 'summary': '重复项'},
            {'moduleId': 'unknown', 'name': '法律常识', 'summary': '法律基础'},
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
      final service = serviceFor(database, client: client);
      final result = await service.parseFreeText(
        fileName: '知识清单.txt',
        text: '第一章 政治常识与法律常识',
        config: config(),
        apiKey: 'test-key',
        onProgress: (_, _) {},
      );
      expect(result.structureAiCalls, 1);
      expect(result.points.length, 2);
      expect(result.points[0].name, '政治常识');
      expect(result.points[0].moduleId, 'general');
      expect(result.points[0].tips, contains('记宪法'));
      expect(result.points[1].name, '法律常识');
      expect(result.points[1].moduleId, 'general');
      expect(prompt, contains('第一章 政治常识与法律常识'));
      await database.close();
    },
  );

  test('coverage only marks zero-question points as missing', () async {
    final database = await AppDatabase.inMemory();
    final repository = QuestionRepository(database);
    final service = serviceFor(database);
    await seedCatalog(repository);
    await repository.insertQuestions([
      const Question(
        id: 'existing-politics',
        moduleId: 'general',
        knowledgePointId: 'general-politics',
        stem: '已有题目',
        options: [
          QuestionOption(key: 'A', text: '甲'),
          QuestionOption(key: 'B', text: '乙'),
        ],
        answer: 'A',
        difficulty: 2,
      ),
    ]);

    final points = const [
      KnowledgeListPoint(moduleId: 'general', name: '政治常识'),
      KnowledgeListPoint(moduleId: 'general', name: '法律常识', summary: '法律基础'),
      KnowledgeListPoint(moduleId: 'verbal', name: '逻辑填空'),
    ];
    final coverage = await service.cover(points);
    expect(coverage[0].existing?.id, 'general-politics');
    expect(coverage[0].availableQuestions, 1);
    expect(coverage[0].missing, isFalse);
    expect(coverage[1].existing, isNull);
    expect(coverage[1].missing, isTrue);
    expect(coverage[2].existing?.id, 'verbal-logic');
    expect(coverage[2].missing, isTrue);

    await service.saveChecklist(coverage);
    final saved = await repository.getKnowledgePoints();
    expect(saved.where((point) => point.name == '政治常识').length, 1);
    expect(saved.where((point) => point.name == '法律常识').length, 1);
    expect(saved.where((point) => point.name == '逻辑填空').length, 1);
    await database.close();
  });

  test(
    'generation attaches questions to the selected knowledge point',
    () async {
      late String prompt;
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        prompt = (body['messages'] as List).last['content'] as String;
        final content = jsonEncode({
          'questions': [
            {
              'moduleId': 'wrong-module',
              'knowledgePointId': 'wrong-id',
              'knowledgePointName': '模型乱写的名称',
              'stem': '根据法律常识，下列哪项属于公民基本权利？',
              'options': [
                {'key': 'A', 'text': '受教育权'},
                {'key': 'B', 'text': '行政处罚权'},
                {'key': 'C', 'text': '立法权'},
                {'key': 'D', 'text': '经营权'},
              ],
              'answer': 'A',
              'explanation': '受教育权属于公民基本权利。',
              'difficulty': 3,
              'tags': ['法律'],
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
      final repository = QuestionRepository(database);
      final service = serviceFor(database, client: client);
      await seedCatalog(repository);

      final point = const KnowledgeListPoint(
        moduleId: 'general',
        name: '法律常识',
        summary: '公民权利与义务',
        tips: ['区分权利与权力'],
      );
      final coverage = await service.saveChecklist(
        await service.cover([point]),
      );
      final savedCoverage = await service.cover([point]);
      expect(coverage.length, 1);
      expect(savedCoverage.single.existing, isNotNull);

      final result = await service.generateMissing(
        selected: savedCoverage,
        countPerPoint: 3,
        config: config(),
        apiKey: 'test-key',
        onProgress: (_, _) {},
      );
      expect(result.preview.validCount, 1);
      final question = result.preview.questions.single;
      expect(question.moduleId, 'general');
      expect(question.knowledgePointId, savedCoverage.single.existing!.id);
      expect(question.knowledgePointId, isNot('wrong-id'));
      expect(question.isAiExplanation, isTrue);
      expect(question.tags, contains('知识清单出题'));
      expect(question.source, contains('知识清单出题'));
      expect(question.explanation, contains('不是历年真题'));
      expect(prompt, contains('公民权利与义务'));
      expect(prompt, contains('区分权利与权力'));
      expect(prompt, contains('最多 3 道'));

      final importResult = await repository.countQuestions();
      expect(importResult, 0);
      await ImportService(repository).commit(result.preview);
      expect(await repository.countQuestions(), 1);
      await database.close();
    },
  );

  test(
    'generation rejects more than the per-run knowledge point limit',
    () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response('{}', 200);
      });
      final database = await AppDatabase.inMemory();
      final repository = QuestionRepository(database);
      final service = serviceFor(database, client: client);
      await seedCatalog(repository);
      final selected = [
        for (var i = 0; i < KnowledgeListService.maxPointsPerRun + 1; i++)
          KnowledgePointCoverage(
            point: KnowledgeListPoint(moduleId: 'general', name: '测试知识点 $i'),
            availableQuestions: 0,
          ),
      ];
      expect(
        () => service.generateMissing(
          selected: selected,
          countPerPoint: 1,
          config: config(),
          apiKey: 'test-key',
          onProgress: (_, _) {},
        ),
        throwsA(isA<KnowledgeListException>()),
      );
      expect(calls, 0);
      await database.close();
    },
  );

  test('one failed knowledge point does not discard successful ones', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      if (calls == 1) {
        return http.Response('temporary failure', 500);
      }
      final content = jsonEncode({
        'questions': [
          {
            'stem': '第二道题？',
            'options': [
              {'key': 'A', 'text': '甲'},
              {'key': 'B', 'text': '乙'},
              {'key': 'C', 'text': '丙'},
              {'key': 'D', 'text': '丁'},
            ],
            'answer': 'B',
            'explanation': '解析。',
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
    final repository = QuestionRepository(database);
    final service = serviceFor(database, client: client);
    await seedCatalog(repository);
    final points = const [
      KnowledgeListPoint(moduleId: 'general', name: '政治常识'),
      KnowledgeListPoint(moduleId: 'verbal', name: '逻辑填空'),
    ];
    await service.saveChecklist(await service.cover(points));
    final coverage = await service.cover(points);
    final result = await service.generateMissing(
      selected: coverage,
      countPerPoint: 1,
      config: config(),
      apiKey: 'test-key',
      onProgress: (_, _) {},
    );
    expect(result.failedPoints, 1);
    expect(result.preview.validCount, 1);
    expect(calls, 2);
    await database.close();
  });

  test('generateMissing refuses points that already have questions', () async {
    final database = await AppDatabase.inMemory();
    final repository = QuestionRepository(database);
    final service = serviceFor(database);
    await seedCatalog(repository);
    await repository.insertQuestions([
      const Question(
        id: 'covered',
        moduleId: 'general',
        knowledgePointId: 'general-politics',
        stem: '已有题目',
        options: [
          QuestionOption(key: 'A', text: '甲'),
          QuestionOption(key: 'B', text: '乙'),
        ],
        answer: 'A',
        difficulty: 2,
      ),
    ]);
    final coverage = await service.cover(const [
      KnowledgeListPoint(moduleId: 'general', name: '政治常识'),
    ]);
    await expectLater(
      service.generateMissing(
        selected: coverage,
        countPerPoint: 1,
        config: config(),
        apiKey: 'test-key',
        onProgress: (_, _) {},
      ),
      throwsA(isA<KnowledgeListException>()),
    );
    await database.close();
  });
}
