import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/ai_service.dart';
import 'data/app_database.dart';
import 'data/document_ai_import_service.dart';
import 'data/document_text_extractor.dart';
import 'data/import_service.dart';
import 'data/knowledge_list_service.dart';
import 'data/models.dart';
import 'data/web_content_service.dart';
import 'data/web_question_service.dart';
import 'data/online_source_service.dart';
import 'data/repositories.dart';
import 'data/sync_service.dart';
import 'domain/analytics.dart';
import 'domain/practice_builder.dart';

final databaseProvider = Provider<AppDatabase>(
  (ref) => throw UnimplementedError('databaseProvider must be overridden'),
);

final contentCatalogProvider = Provider<ContentCatalog>(
  (ref) =>
      throw UnimplementedError('contentCatalogProvider must be overridden'),
);

final questionRepositoryProvider = Provider<QuestionRepository>(
  (ref) => QuestionRepository(ref.watch(databaseProvider)),
);

final studyRepositoryProvider = Provider<StudyRepository>(
  (ref) => StudyRepository(ref.watch(databaseProvider)),
);

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(ref.watch(databaseProvider)),
);

final aiConfigRepositoryProvider = Provider<AiConfigRepository>(
  (ref) => AiConfigRepository(ref.watch(databaseProvider)),
);

final aiServiceProvider = Provider<AiService>((ref) => AiService());

final importServiceProvider = Provider<ImportService>(
  (ref) => ImportService(ref.watch(questionRepositoryProvider)),
);

final documentTextExtractorProvider = Provider<DocumentTextExtractor>(
  (ref) => const DocumentTextExtractor(),
);

final documentAiImportServiceProvider = Provider<DocumentAiImportService>(
  (ref) => DocumentAiImportService(
    aiService: ref.watch(aiServiceProvider),
    importService: ref.watch(importServiceProvider),
  ),
);

final onlineSourceServiceProvider = Provider<OnlineSourceService>(
  (ref) => OnlineSourceService(importService: ref.watch(importServiceProvider)),
);

final webContentServiceProvider = Provider<WebContentService>(
  (ref) => WebContentService(),
);

final webQuestionImportServiceProvider = Provider<WebQuestionImportService>(
  (ref) => WebQuestionImportService(
    aiService: ref.watch(aiServiceProvider),
    importService: ref.watch(importServiceProvider),
  ),
);

final knowledgeListServiceProvider = Provider<KnowledgeListServiceApi>(
  (ref) => KnowledgeListService(
    aiService: ref.watch(aiServiceProvider),
    importService: ref.watch(importServiceProvider),
    questionRepository: ref.watch(questionRepositoryProvider),
    catalog: ref.watch(contentCatalogProvider),
  ),
);

final syncServiceProvider = Provider<SyncService>(
  (ref) => SyncService(
    appDatabase: ref.watch(databaseProvider),
    questionRepository: ref.watch(questionRepositoryProvider),
    studyRepository: ref.watch(studyRepositoryProvider),
  ),
);

final backupServiceProvider = Provider<BackupService>(
  (ref) => BackupService(ref.watch(studyRepositoryProvider)),
);

final practiceBuilderProvider = Provider<PracticeBuilder>(
  (ref) => PracticeBuilder(
    questionRepository: ref.watch(questionRepositoryProvider),
    studyRepository: ref.watch(studyRepositoryProvider),
  ),
);

final dataVersionProvider = StateProvider<int>((ref) => 0);

final mainTabProvider = StateProvider<int>((ref) => 0);

final settingsControllerProvider =
    StateNotifierProvider<SettingsController, AsyncValue<AppSettings>>(
      (ref) =>
          SettingsController(ref.watch(settingsRepositoryProvider))..load(),
    );

class SettingsController extends StateNotifier<AsyncValue<AppSettings>> {
  SettingsController(this._repository) : super(const AsyncValue.loading());

  final SettingsRepository _repository;

  Future<void> load() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(_repository.load);
  }

  Future<void> update(AppSettings settings) async {
    await _repository.save(settings);
    state = AsyncValue.data(settings);
  }

  Future<void> markDiagnosticDone() async {
    final current = state.valueOrNull;
    if (current == null) return;
    await update(current.copyWith(diagnosticDone: true));
  }
}

final analyticsProvider = FutureProvider<AnalyticsSnapshot>((ref) async {
  ref.watch(dataVersionProvider);
  ref.watch(settingsControllerProvider);
  final settings =
      ref.watch(settingsControllerProvider).valueOrNull ??
      await ref.watch(settingsRepositoryProvider).load();
  return AnalyticsService(
    questionRepository: ref.watch(questionRepositoryProvider),
    studyRepository: ref.watch(studyRepositoryProvider),
  ).load(settings: settings, catalog: ref.watch(contentCatalogProvider));
});

final papersProvider = FutureProvider<List<Paper>>((ref) async {
  ref.watch(dataVersionProvider);
  return ref.watch(questionRepositoryProvider).getPapers();
});

final aiConfigProvider = FutureProvider<AiConfig>((ref) async {
  return ref.watch(aiConfigRepositoryProvider).loadConfig();
});

void refreshStudyData(WidgetRef ref) {
  ref.read(dataVersionProvider.notifier).state++;
}

void refreshStudyDataNotifier(Ref ref) {
  ref.read(dataVersionProvider.notifier).state++;
}
