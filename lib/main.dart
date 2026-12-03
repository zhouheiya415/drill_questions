import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/theme.dart';
import 'data/app_database.dart';
import 'data/models.dart';
import 'data/seed_service.dart';
import 'providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
  try {
    final database = await AppDatabase.open();
    await SeedService(database).seed();
    final learningRaw = await rootBundle.loadString(
      'assets/data/learning_path.json',
    );
    final catalog = ContentCatalog.fromJson(
      Map<String, dynamic>.from(jsonDecode(learningRaw) as Map),
    );
    runApp(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(database),
          contentCatalogProvider.overrideWithValue(catalog),
        ],
        child: const LitiApp(),
      ),
    );
  } catch (error) {
    runApp(StartupErrorApp(error: error.toString()));
  }
}

class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({super.key, required this.error});

  final String error;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(Brightness.light),
      home: Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.error_outline_rounded, size: 44),
                  const SizedBox(height: 16),
                  const Text(
                    '砺题启动失败',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  SelectableText(
                    error,
                    textAlign: TextAlign.center,
                    style: const TextStyle(height: 1.6),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    '请尝试重新启动应用；如果问题持续，请检查本地数据目录权限。',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
