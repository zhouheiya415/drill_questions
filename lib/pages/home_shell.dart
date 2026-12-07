import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/widgets.dart';
import '../providers.dart';
import 'dashboard_page.dart';
import 'import_page.dart';
import 'learning_path_page.dart';
import 'profile_page.dart';
import 'question_bank_page.dart';
import 'wrong_book_page.dart';

class HomeShell extends ConsumerWidget {
  const HomeShell({super.key});

  static const _pages = <Widget>[
    DashboardPage(),
    LearningPathPage(),
    QuestionBankPage(),
    WrongBookPage(),
    ProfilePage(),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final index = ref.watch(mainTabProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isWide = MediaQuery.sizeOf(context).width >= 920;
    Widget shell;

    if (!isWide) {
      shell = Scaffold(
        body: IndexedStack(index: index, children: _pages),
        bottomNavigationBar: NavigationBar(
          selectedIndex: index,
          onDestinationSelected: (value) =>
              ref.read(mainTabProvider.notifier).state = value,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.space_dashboard_outlined),
              selectedIcon: Icon(Icons.space_dashboard_rounded),
              label: '首页',
            ),
            NavigationDestination(
              icon: Icon(Icons.route_outlined),
              selectedIcon: Icon(Icons.route_rounded),
              label: '学习',
            ),
            NavigationDestination(
              icon: Icon(Icons.menu_book_outlined),
              selectedIcon: Icon(Icons.menu_book_rounded),
              label: '题库',
            ),
            NavigationDestination(
              icon: Icon(Icons.replay_outlined),
              selectedIcon: Icon(Icons.replay_rounded),
              label: '错题',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline_rounded),
              selectedIcon: Icon(Icons.person_rounded),
              label: '我的',
            ),
          ],
        ),
      );
    }

    shell = Scaffold(
      body: Row(
        children: [
          Container(
            width: 220,
            decoration: BoxDecoration(
              color: scheme.surface.withValues(alpha: 0.65),
              border: Border(right: BorderSide(color: scheme.outlineVariant)),
            ),
            child: SafeArea(
              child: Column(
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(22, 24, 22, 28),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: AppBrand(size: 40),
                    ),
                  ),
                  Expanded(
                    child: NavigationRail(
                      selectedIndex: index,
                      onDestinationSelected: (value) =>
                          ref.read(mainTabProvider.notifier).state = value,
                      labelType: NavigationRailLabelType.none,
                      extended: true,
                      leading: const SizedBox.shrink(),
                      destinations: const [
                        NavigationRailDestination(
                          icon: Icon(Icons.space_dashboard_outlined),
                          selectedIcon: Icon(Icons.space_dashboard_rounded),
                          label: Text('首页'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.route_outlined),
                          selectedIcon: Icon(Icons.route_rounded),
                          label: Text('学习路径'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.menu_book_outlined),
                          selectedIcon: Icon(Icons.menu_book_rounded),
                          label: Text('题库与试卷'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.replay_outlined),
                          selectedIcon: Icon(Icons.replay_rounded),
                          label: Text('错题复习'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.person_outline_rounded),
                          selectedIcon: Icon(Icons.person_rounded),
                          label: Text('我的'),
                        ),
                      ],
                    ),
                  ),
                  if (Theme.of(context).platform == TargetPlatform.windows)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 8, 22, 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Ctrl+I 补充题库',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurface.withValues(alpha: 0.32),
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 16, 22, 22),
                    child: Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(
                            color: AppColors.success,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '本地模式 · 数据仅存本机',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurface.withValues(alpha: 0.38),
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: IndexedStack(index: index, children: _pages),
          ),
        ],
      ),
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyI, control: true): () =>
            _openImport(context, ref),
      },
      child: Focus(autofocus: true, child: shell),
    );
  }

  Future<void> _openImport(BuildContext context, WidgetRef ref) async {
    await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => const ImportPage()));
    if (context.mounted) refreshStudyData(ref);
  }
}
