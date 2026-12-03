import 'dart:convert';

import 'package:flutter/services.dart';

import 'app_database.dart';
import 'models.dart';
import 'repositories.dart';

class SeedService {
  SeedService(this._database);

  final AppDatabase _database;

  Future<void> seed() async {
    final learningRaw = await rootBundle.loadString(
      'assets/data/learning_path.json',
    );
    final questionsRaw = await rootBundle.loadString(
      'assets/data/sample_questions.json',
    );
    final catalog = ContentCatalog.fromJson(
      Map<String, dynamic>.from(jsonDecode(learningRaw) as Map),
    );
    final bank = SampleBank.fromJson(
      Map<String, dynamic>.from(jsonDecode(questionsRaw) as Map),
    );

    final questionRepository = QuestionRepository(_database);
    await questionRepository.insertBuiltInKnowledgePoints(
      catalog.allKnowledgePoints,
    );
    await questionRepository.insertQuestions(bank.questions);
    await questionRepository.upsertPapers(bank.papers);
    await _database.writeSetting('seed_version', '1');
  }
}
