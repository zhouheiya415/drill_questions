import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liti/data/models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'bundled sample bank and learning path are internally consistent',
    () async {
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
      final moduleIds = catalog.modules.map((module) => module.id).toSet();
      final pointIds = catalog.allKnowledgePoints
          .map((point) => point.id)
          .toSet();
      final questionIds = <String>{};

      expect(bank.questions.length, greaterThanOrEqualTo(40));
      expect(bank.papers.length, 2);
      for (final question in bank.questions) {
        expect(
          questionIds.add(question.id),
          isTrue,
          reason: 'duplicate id ${question.id}',
        );
        expect(
          moduleIds,
          contains(question.moduleId),
          reason: 'unknown module on ${question.id}',
        );
        expect(
          pointIds,
          contains(question.knowledgePointId),
          reason: 'unknown knowledge point on ${question.id}',
        );
        expect(
          question.options.length,
          greaterThanOrEqualTo(2),
          reason: 'not enough options on ${question.id}',
        );
        final optionKeys = question.options.map((option) => option.key).toSet();
        expect(
          question.options.map((option) => option.key).length,
          optionKeys.length,
          reason: 'duplicate options on ${question.id}',
        );
        expect(
          normalizeAnswer(question.answer).split('').every(optionKeys.contains),
          isTrue,
          reason: 'answer outside options on ${question.id}',
        );
        expect(
          question.hasExplanation,
          isTrue,
          reason: 'sample question without explanation: ${question.id}',
        );
      }
      for (final paper in bank.papers) {
        expect(paper.questionIds, isNotEmpty);
        expect(
          paper.questionIds.every(questionIds.contains),
          isTrue,
          reason: 'paper ${paper.id} references missing questions',
        );
      }
    },
  );
}
