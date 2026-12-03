import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liti/core/theme.dart';
import 'package:liti/pages/web_question_page.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('web question page renders on a narrow phone', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const WebQuestionPage(),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('网页 / 百科出题'), findsOneWidget);
    expect(find.text('搜索科普 / 百科'), findsOneWidget);
    expect(find.text('或者直接粘贴网页链接'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
