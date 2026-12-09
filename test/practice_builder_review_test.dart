import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:liti/data/app_database.dart';
import 'package:liti/data/models.dart';
import 'package:liti/data/repositories.dart';
import 'package:liti/domain/practice_builder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('same-day wrong questions are excluded from smart practice', () async {
    final database = await AppDatabase.inMemory();
    final questions = QuestionRepository(database);
    final study = StudyRepository(database);
    await questions.insertQuestions([
      const Question(
        id: 'wrong-today',
        moduleId: 'general',
        knowledgePointId: 'test-point',
        stem: '今天刚答错的题目',
        options: [
          QuestionOption(key: 'A', text: '甲'),
          QuestionOption(key: 'B', text: '乙'),
        ],
        answer: 'A',
        difficulty: 2,
      ),
      const Question(
        id: 'fresh-today',
        moduleId: 'general',
        knowledgePointId: 'test-point',
        stem: '今天还没做过的新题',
        options: [
          QuestionOption(key: 'A', text: '甲'),
          QuestionOption(key: 'B', text: '乙'),
        ],
        answer: 'B',
        difficulty: 2,
      ),
    ]);
    await study.recordAnswer(
      questionId: 'wrong-today',
      sessionId: 'session-today',
      selectedAnswer: 'B',
      isCorrect: false,
      elapsedMs: 1000,
      mode: PracticeMode.fragment,
    );

    final builder = PracticeBuilder(
      questionRepository: questions,
      studyRepository: study,
      random: Random(1),
    );
    final config = await builder.smart(
      mode: PracticeMode.fragment,
      questionCount: 1,
    );
    expect(config.questionIds, ['fresh-today']);
    await database.close();
  });

  test(
    'smart practice still works if all questions are same-day wrong',
    () async {
      final database = await AppDatabase.inMemory();
      final questions = QuestionRepository(database);
      final study = StudyRepository(database);
      await questions.insertQuestions([
        const Question(
          id: 'only-wrong',
          moduleId: 'general',
          knowledgePointId: 'test-point',
          stem: '唯一一道今天答错的题',
          options: [
            QuestionOption(key: 'A', text: '甲'),
            QuestionOption(key: 'B', text: '乙'),
          ],
          answer: 'A',
          difficulty: 2,
        ),
      ]);
      await study.recordAnswer(
        questionId: 'only-wrong',
        sessionId: 'session-today',
        selectedAnswer: 'B',
        isCorrect: false,
        elapsedMs: 1000,
        mode: PracticeMode.fragment,
      );

      final builder = PracticeBuilder(
        questionRepository: questions,
        studyRepository: study,
        random: Random(1),
      );
      final config = await builder.smart(
        mode: PracticeMode.fragment,
        questionCount: 1,
      );
      expect(config.questionIds, ['only-wrong']);
      await database.close();
    },
  );
}
