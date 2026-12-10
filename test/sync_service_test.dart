import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:liti/data/app_database.dart';
import 'package:liti/data/models.dart';
import 'package:liti/data/repositories.dart';
import 'package:liti/data/sync_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<({AppDatabase db, SyncService service, QuestionRepository questions})>
  setup({bool first = true}) async {
    final db = await AppDatabase.inMemory();
    final questions = QuestionRepository(db);
    final study = StudyRepository(db);
    if (first) {
      await questions.insertBuiltInKnowledgePoints([
        const KnowledgePoint(
          id: 'general-common',
          moduleId: 'general',
          name: '常识判断',
          summary: '',
        ),
      ]);
      await questions.insertQuestions([
        const Question(
          id: 'q-local',
          moduleId: 'general',
          knowledgePointId: 'general-common',
          stem: '本机已有的题目',
          options: [
            QuestionOption(key: 'A', text: '甲'),
            QuestionOption(key: 'B', text: '乙'),
          ],
          answer: 'A',
          difficulty: 2,
        ),
      ]);
      await study.recordAnswer(
        questionId: 'q-local',
        sessionId: 'session-local',
        selectedAnswer: 'B',
        isCorrect: false,
        elapsedMs: 900,
        mode: PracticeMode.fragment,
      );
    }
    return (
      db: db,
      service: SyncService(
        appDatabase: db,
        questionRepository: questions,
        studyRepository: study,
      ),
      questions: questions,
    );
  }

  test('sync merges remote questions and keeps local data', () async {
    final a = await setup();
    final snapshot = jsonEncode({
      'format': 'liti-sync',
      'version': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'knowledge_points': [
        {
          'id': 'remote-point',
          'module_id': 'verbal',
          'name': '逻辑填空',
          'summary': '远程知识点',
          'tips_json': '[]',
          'estimated_minutes': 30,
          'sort_order': 950,
          'is_builtin': 0,
        },
      ],
      'questions': [
        {
          'id': 'q-remote',
          'module_id': 'verbal',
          'knowledge_point_id': 'remote-point',
          'stem': '远程带来的题目',
          'options_json': jsonEncode([
            {'key': 'A', 'text': '甲'},
            {'key': 'B', 'text': '乙'},
          ]),
          'answer': 'B',
          'explanation': '',
          'difficulty': 2,
          'type': 'single',
          'tags_json': '[]',
          'content_hash': 'remote-hash-1',
          'created_at': 1,
          'updated_at': 1,
        },
      ],
      'attempts': [
        {
          'question_id': 'q-remote',
          'session_id': 'session-remote',
          'selected_answer': 'B',
          'is_correct': 1,
          'elapsed_ms': 1200,
          'mode': 'fragment',
          'created_at': 1000,
        },
      ],
      'review_items': [
        {
          'question_id': 'q-remote',
          'stage': 2,
          'next_review_at': 5000,
          'last_reviewed_at': 4000,
          'correct_streak': 2,
          'wrong_count': 1,
          'status': 'learning',
        },
      ],
    });

    final summary = await a.service.mergeSnapshotJson(snapshot);
    expect(summary.questions, 1);
    expect(summary.knowledgePoints, 1);
    expect(summary.attempts, 1);
    expect(summary.reviewItems, 1);

    final all = await a.questions.getQuestions();
    expect(all.length, 2);
    expect(await a.questions.countQuestions(), 2);
    expect(all.any((q) => q.id == 'q-local'), isTrue);
    expect(all.any((q) => q.id == 'q-remote'), isTrue);

    final remote = await a.questions.getQuestion('q-remote');
    expect(remote?.knowledgePointId, 'remote-point');
    expect(remote?.stem, '远程带来的题目');
    await a.db.close();
  });

  test('syncing the same snapshot twice does not duplicate data', () async {
    final a = await setup();
    final snapshot = jsonEncode({
      'questions': [
        {
          'id': 'q-remote',
          'module_id': 'general',
          'knowledge_point_id': 'general-common',
          'stem': '重复同步的题目',
          'options_json': jsonEncode([
            {'key': 'A', 'text': '甲'},
            {'key': 'B', 'text': '乙'},
          ]),
          'answer': 'A',
          'explanation': '',
          'difficulty': 2,
          'type': 'single',
          'tags_json': '[]',
          'content_hash': 'remote-hash-2',
          'created_at': 1,
          'updated_at': 1,
        },
      ],
      'attempts': [
        {
          'question_id': 'q-local',
          'session_id': 'session-local',
          'selected_answer': 'B',
          'is_correct': 0,
          'elapsed_ms': 900,
          'mode': 'fragment',
          'created_at': 1234,
        },
      ],
    });

    await a.service.mergeSnapshotJson(snapshot);
    final firstCount = await a.questions.countQuestions();
    await a.service.mergeSnapshotJson(snapshot);
    final secondCount = await a.questions.countQuestions();
    expect(secondCount, firstCount);
    expect(await StudyRepository(a.db).countAnswers(), greaterThan(0));
    await a.db.close();
  });

  test(
    'sync keeps the earlier review due date when progress is equal',
    () async {
      final a = await setup();
      final localItems = await StudyRepository(a.db).getReviewItems();
      final local = localItems.single;
      final localDue = local.nextReviewAt.millisecondsSinceEpoch;
      final snapshot = jsonEncode({
        'review_items': [
          {
            'question_id': 'q-local',
            'stage': local.stage,
            'next_review_at': localDue + 86400000,
            'last_reviewed_at': localDue,
            'correct_streak': local.correctStreak,
            'wrong_count': local.wrongCount,
            'status': local.status,
          },
        ],
      });
      final summary = await a.service.mergeSnapshotJson(snapshot);
      expect(summary.reviewItems, 0);
      final after = await StudyRepository(a.db).getReviewItems();
      expect(
        after.single.nextReviewAt.millisecondsSinceEpoch,
        lessThan(localDue + 86400000),
      );
      await a.db.close();
    },
  );
}
