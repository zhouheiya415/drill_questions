import 'package:flutter_test/flutter_test.dart';
import 'package:liti/data/models.dart';

void main() {
  const options = [
    QuestionOption(key: 'A', text: '选项一'),
    QuestionOption(key: 'B', text: '选项二'),
    QuestionOption(key: 'C', text: '选项三'),
  ];

  test('answer normalization is order-independent for multi-select', () {
    expect(normalizeAnswer('b,a'), 'AB');
    expect(normalizeAnswer('答案：C'), 'C');
    expect(normalizeAnswer(''), '');
  });

  test('question grading handles single and multiple answers', () {
    final single = Question(
      id: 'q1',
      moduleId: 'verbal',
      knowledgePointId: 'kp1',
      stem: '测试题干',
      options: options,
      answer: 'B',
      difficulty: 2,
    );
    expect(single.checkAnswer('b'), isTrue);
    expect(single.checkAnswer('A'), isFalse);
    expect(single.checkAnswer(null), isFalse);

    final multiple = Question(
      id: 'q2',
      moduleId: 'verbal',
      knowledgePointId: 'kp1',
      stem: '测试多选',
      options: options,
      answer: 'AC',
      difficulty: 3,
      type: 'multiple',
    );
    expect(multiple.checkAnswer('CA'), isTrue);
    expect(multiple.checkAnswer('A'), isFalse);
  });

  test('content hash is stable and reflects content changes', () {
    const otherOptions = [
      QuestionOption(key: 'A', text: '不同选项'),
      QuestionOption(key: 'B', text: '选项二'),
    ];
    final h1 = stableQuestionHash(
      moduleId: 'verbal',
      stem: '同一道题',
      options: options,
    );
    final h2 = stableQuestionHash(
      moduleId: 'verbal',
      stem: '同一道题',
      options: options,
    );
    final h3 = stableQuestionHash(
      moduleId: 'verbal',
      stem: '同一道题',
      options: otherOptions,
    );
    expect(h1, h2);
    expect(h1, isNot(h3));
  });

  test('practice session serializes and restores state', () {
    final config = PracticeConfig(
      title: '测试',
      mode: PracticeMode.fragment,
      questionIds: const ['q1', 'q2'],
    );
    final state = PracticeState.fresh(
      id: 'session-1',
      config: config,
      startedAt: DateTime(2026, 1, 1),
    );
    state.selections['q1'] = 'A';
    state.firstAnswers['q1'] = const AnswerState(
      selected: 'A',
      isCorrect: true,
      elapsedMs: 1200,
    );
    state.currentIndex = 1;
    final restored = PracticeState.fromJson(state.toJson());
    expect(restored.id, 'session-1');
    expect(restored.currentIndex, 1);
    expect(restored.firstAnswers['q1']?.isCorrect, isTrue);
    expect(restored.config.questionIds, ['q1', 'q2']);
  });
}
