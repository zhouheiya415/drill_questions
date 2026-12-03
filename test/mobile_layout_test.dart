import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liti/core/theme.dart';
import 'package:liti/data/models.dart';
import 'package:liti/pages/onboarding_page.dart';
import 'package:liti/pages/practice_setup_page.dart';
import 'package:liti/providers.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const catalog = ContentCatalog(
    phases: [],
    modules: [
      ContentModule(
        id: 'verbal',
        name: '言语理解与表达',
        shortName: '言语',
        description: '测试模块',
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

  Future<void> setMobileViewport(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget app(Widget child) {
    return ProviderScope(
      overrides: [contentCatalogProvider.overrideWithValue(catalog)],
      child: MaterialApp(theme: buildAppTheme(Brightness.light), home: child),
    );
  }

  testWidgets('onboarding lays out on a narrow phone', (tester) async {
    await setMobileViewport(tester);
    await tester.pumpWidget(app(const OnboardingPage()));
    await tester.pump();
    expect(find.textContaining('炼成上岸的底气'), findsOneWidget);
    expect(find.text('进入砺题'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('practice setup lays out on a narrow phone', (tester) async {
    await setMobileViewport(tester);
    await tester.pumpWidget(
      app(const PracticeSetupPage(lockScope: true, moduleId: 'verbal')),
    );
    await tester.pump();
    expect(find.text('碎片快刷'), findsOneWidget);
    expect(find.text('计时训练'), findsOneWidget);
    expect(find.text('开始 5 分钟快刷'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
