import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liti/core/theme.dart';
import 'package:liti/pages/knowledge_list_page.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> pumpPage(WidgetTester tester, {required Size size}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const KnowledgeListPage(),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('knowledge list page renders on a wide screen', (tester) async {
    await pumpPage(tester, size: const Size(1360, 840));
    expect(find.text('知识清单补题'), findsOneWidget);
    expect(find.text('上传知识清单'), findsOneWidget);
    expect(find.text('选择知识清单文件'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('knowledge list page fits a narrow phone', (tester) async {
    await pumpPage(tester, size: const Size(390, 844));
    expect(find.text('知识清单补题'), findsOneWidget);
    expect(find.text('选择知识清单文件'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
