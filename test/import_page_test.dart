import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liti/core/theme.dart';
import 'package:liti/pages/import_page.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> pumpImportPage(WidgetTester tester, {required Size size}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const ImportPage(),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('shows local material flow and online source cards', (
    tester,
  ) async {
    await pumpImportPage(tester, size: const Size(1360, 840));
    expect(find.text('上传真题或学习资料'), findsOneWidget);
    expect(find.text('知识清单补题'), findsOneWidget);
    expect(find.text('打开知识清单补题'), findsOneWidget);
    expect(find.text('PDF'), findsNothing);

    await tester.tap(find.text('在线题库').first);
    await tester.pump();
    expect(find.text('公开许可题库'), findsOneWidget);
    expect(find.text('LogiQA 2.0 中文逻辑题'), findsOneWidget);
    expect(find.text('C-Eval 公务员基础题'), findsOneWidget);
    expect(find.textContaining('CC BY-NC-SA'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('knowledge list entry fits a narrow phone', (tester) async {
    await pumpImportPage(tester, size: const Size(390, 844));
    expect(find.text('知识清单补题'), findsOneWidget);
    expect(find.text('打开知识清单补题'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+1 and Ctrl+2 switch import tabs', (tester) async {
    await pumpImportPage(tester, size: const Size(1360, 840));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(find.text('公开许可题库'), findsOneWidget);
    expect(find.text('上传真题或学习资料'), findsNothing);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(find.text('上传真题或学习资料'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('online source layout fits a narrow phone', (tester) async {
    await pumpImportPage(tester, size: const Size(390, 844));
    await tester.tap(find.text('在线题库').first);
    await tester.pump();
    expect(find.text('LogiQA 2.0 中文逻辑题'), findsOneWidget);
    expect(find.text('自定义在线源'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
