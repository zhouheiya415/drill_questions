import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liti/core/theme.dart';
import 'package:liti/data/models.dart';
import 'package:liti/pages/practice_session_page.dart';
import 'package:liti/providers.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const question1 = Question(
    id: 'q1',
    moduleId: 'verbal',
    knowledgePointId: 'verbal-logic',
    stem: '这是第一道测试题干，用于验证页面渲染。',
    options: [
      QuestionOption(key: 'A', text: '选项甲'),
      QuestionOption(key: 'B', text: '选项乙'),
      QuestionOption(key: 'C', text: '选项丙'),
      QuestionOption(key: 'D', text: '选项丁'),
    ],
    answer: 'B',
    explanation: '这是因为选项乙最符合语境。',
    difficulty: 2,
  );
  const question2 = Question(
    id: 'q2',
    moduleId: 'verbal',
    knowledgePointId: 'verbal-logic',
    stem: '这是第二道测试题干。',
    options: [
      QuestionOption(key: 'A', text: '甲'),
      QuestionOption(key: 'B', text: '乙'),
    ],
    answer: 'A',
    explanation: '甲正确。',
    difficulty: 1,
  );
  const catalog = ContentCatalog(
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
            summary: '测试知识点',
          ),
        ],
      ),
    ],
  );

  testWidgets('session footer stays inside viewport after feedback', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1360, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final config = PracticeConfig(
      title: '测试练习',
      mode: PracticeMode.fragment,
      questionIds: const ['q1', 'q2'],
    );
    final state = PracticeState.fresh(
      id: 'test-session',
      config: config,
      startedAt: DateTime.now(),
    );
    state.selections['q1'] = 'B';
    const answer = AnswerState(selected: 'B', isCorrect: true, elapsedMs: 1200);
    state.firstAnswers['q1'] = answer;
    state.latestAnswers['q1'] = answer;
    state.feedbackVisible = true;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [contentCatalogProvider.overrideWithValue(catalog)],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: PracticeSessionPage(
            initialState: state,
            questions: const [question1, question2],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('第一道测试题干'), findsOneWidget);
    expect(find.text('回答正确'), findsOneWidget);
    expect(find.text('下一题'), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    final buttonRect = tester.getRect(find.text('下一题'));
    expect(buttonRect.bottom, lessThanOrEqualTo(840));
    expect(buttonRect.top, greaterThan(700));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
