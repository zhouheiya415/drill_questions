import 'package:flutter_test/flutter_test.dart';
import 'package:liti/data/app_database.dart';
import 'package:liti/data/import_service.dart';
import 'package:liti/data/models.dart';
import 'package:liti/data/repositories.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'backup round-trip restores questions, attempts and review items',
    () async {
      final source = await AppDatabase.inMemory();
      final sourceStudy = StudyRepository(source);
      final sourceQuestions = QuestionRepository(source);
      final question = Question(
        id: 'q1',
        moduleId: 'verbal',
        knowledgePointId: 'verbal-logic',
        stem: '备份测试题',
        options: const [
          QuestionOption(key: 'A', text: '甲'),
          QuestionOption(key: 'B', text: '乙'),
        ],
        answer: 'A',
        explanation: '甲正确。',
        difficulty: 1,
      );
      await sourceQuestions.insertQuestions([question]);
      await sourceStudy.recordAnswer(
        questionId: 'q1',
        sessionId: 'session-1',
        selectedAnswer: 'B',
        isCorrect: false,
        elapsedMs: 3000,
        mode: PracticeMode.fragment,
      );
      await SettingsRepository(source)
          .save(AppSettings.defaults().copyWith(onboarded: true));

      final backup = BackupService(sourceStudy);
      final raw = await backup.exportJson();
      final summary = await backup.inspectBackup(raw);
      expect(summary.questions, 1);
      expect(summary.attempts, 1);
      expect(summary.reviewItems, 1);
      expect(raw.contains('liti_ai_api_key'), isFalse);

      final target = await AppDatabase.inMemory();
      final targetStudy = StudyRepository(target);
      final targetQuestions = QuestionRepository(target);
      await BackupService(targetStudy).restore(raw);
      expect(await targetQuestions.countQuestions(), 1);
      expect((await targetStudy.getAllAttempts()).length, 1);
      expect((await targetStudy.getReviewItems()).length, 1);
      expect((await SettingsRepository(target).load()).onboarded, isTrue);

      await source.close();
      await target.close();
    },
  );

  test('invalid backup is rejected', () async {
    final database = await AppDatabase.inMemory();
    final service = BackupService(StudyRepository(database));
    await expectLater(
      service.inspectBackup('{"format":"not-liti"}'),
      throwsFormatException,
    );
    await database.close();
  });
}
