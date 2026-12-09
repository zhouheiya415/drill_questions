import 'dart:math';

import '../data/models.dart';
import '../data/repositories.dart';

class PracticeUnavailableException implements Exception {
  PracticeUnavailableException(this.message);
  final String message;

  @override
  String toString() => message;
}

class PracticeBuilder {
  PracticeBuilder({
    required this.questionRepository,
    required this.studyRepository,
    Random? random,
  }) : _random = random ?? Random();

  final QuestionRepository questionRepository;
  final StudyRepository studyRepository;
  final Random _random;

  Future<PracticeConfig> smart({
    required PracticeMode mode,
    required int questionCount,
    int? durationMinutes,
    String title = '智能推荐练习',
    String sourceType = 'smart',
    String? sourceId,
    String? moduleId,
    String? knowledgePointId,
  }) async {
    final questions = await questionRepository.getQuestions(
      moduleId: moduleId,
      knowledgePointId: knowledgePointId,
    );
    if (questions.isEmpty) {
      throw PracticeUnavailableException('当前范围内还没有题目，请先导入题库。');
    }
    final selected = await _rankAndTake(questions, questionCount);
    return PracticeConfig(
      title: title,
      mode: mode,
      sourceType: sourceType,
      sourceId: sourceId,
      questionIds: selected,
      durationSeconds: mode == PracticeMode.timed
          ? (durationMinutes ?? _suggestedMinutes(questionCount)) * 60
          : null,
    );
  }

  Future<PracticeConfig> forModule({
    required String moduleId,
    required PracticeMode mode,
    required int questionCount,
    int? durationMinutes,
    String? moduleName,
    String? knowledgePointId,
    String? knowledgePointName,
  }) {
    final title = knowledgePointName != null
        ? '$knowledgePointName · ${mode.label}'
        : '${moduleName ?? '模块'} · ${mode.label}';
    return smart(
      mode: mode,
      questionCount: questionCount,
      durationMinutes: durationMinutes,
      title: title,
      sourceType: knowledgePointId == null ? 'module' : 'knowledge',
      sourceId: knowledgePointId ?? moduleId,
      moduleId: moduleId,
      knowledgePointId: knowledgePointId,
    );
  }

  Future<PracticeConfig> fromPaper(Paper paper) async {
    if (paper.questionIds.isEmpty) {
      throw PracticeUnavailableException('这套试卷还没有题目。');
    }
    return PracticeConfig(
      title: paper.title,
      mode: PracticeMode.timed,
      sourceType: 'paper',
      sourceId: paper.id,
      questionIds: List<String>.from(paper.questionIds),
      durationSeconds: paper.durationMinutes * 60,
    );
  }

  Future<PracticeConfig> fromQuestionIds(
    List<String> questionIds, {
    PracticeMode mode = PracticeMode.review,
    String title = '错题滚动复习',
  }) async {
    if (questionIds.isEmpty) {
      throw PracticeUnavailableException('当前没有需要复习的题目。');
    }
    final questions = await questionRepository.getQuestionsByIds(questionIds);
    if (questions.isEmpty) {
      throw PracticeUnavailableException('找不到待复习的题目。');
    }
    return PracticeConfig(
      title: title,
      mode: mode,
      sourceType: 'review',
      questionIds: questions.map((question) => question.id).toList(),
    );
  }

  Future<PracticeConfig> dueReview() async {
    final items = await studyRepository.getReviewItems();
    final dueIds = items
        .where((item) => item.isDue())
        .map((item) => item.questionId)
        .toSet()
        .toList();
    if (dueIds.isEmpty) {
      throw PracticeUnavailableException('今天没有到期错题，先做一组新题吧。');
    }
    return fromQuestionIds(dueIds);
  }

  Future<PracticeConfig> diagnostic({int fallbackCount = 10}) async {
    final papers = await questionRepository.getPapers();
    Paper? diagnosticPaper;
    for (final paper in papers) {
      if (paper.id == 'sample-paper-diagnostic') {
        diagnosticPaper = paper;
        break;
      }
    }
    if (diagnosticPaper != null && diagnosticPaper.questionIds.isNotEmpty) {
      return PracticeConfig(
        title: '摸底测评 · 行测',
        mode: PracticeMode.timed,
        sourceType: 'diagnostic',
        sourceId: diagnosticPaper.id,
        questionIds: diagnosticPaper.questionIds,
        durationSeconds: diagnosticPaper.durationMinutes * 60,
        purpose: SessionPurpose.diagnostic,
      );
    }
    final questions = await questionRepository.getQuestions();
    if (questions.isEmpty) {
      throw PracticeUnavailableException('题库为空，暂时无法进行摸底。');
    }
    final shuffled = List<Question>.from(questions)..shuffle(_random);
    final selected = shuffled.take(fallbackCount);
    return PracticeConfig(
      title: '摸底测评 · 行测',
      mode: PracticeMode.timed,
      sourceType: 'diagnostic',
      questionIds: selected.map((question) => question.id).toList(),
      durationSeconds: 12 * 60,
      purpose: SessionPurpose.diagnostic,
    );
  }

  Future<List<String>> _rankAndTake(
    List<Question> questions,
    int requestedCount,
  ) async {
    final attempts = await studyRepository.getAllAttempts();
    final reviewItems = await studyRepository.getReviewItems();
    final reviewByQuestion = {
      for (final item in reviewItems) item.questionId: item,
    };
    final attemptsByQuestion = <String, List<bool>>{};
    for (final attempt in attempts) {
      attemptsByQuestion
          .putIfAbsent(attempt.questionId, () => [])
          .add(attempt.isCorrect);
    }

    int priority(Question question) {
      final review = reviewByQuestion[question.id];
      if (review != null && review.isDue()) return 0;
      if (review != null) return 2;
      final history = attemptsByQuestion[question.id];
      if (history == null || history.isEmpty) return 3;
      if (history.contains(false)) return 1;
      return 4;
    }

    // A wrong question from today's earlier session is intentionally excluded
    // from smart practice until its nextReviewAt (next local day). If every
    // question is currently blocked, fall back to the full pool so practice is
    // never impossible.
    final available = questions.where((question) {
      final review = reviewByQuestion[question.id];
      return review == null || review.isDue();
    }).toList();
    final pool = List<Question>.from(available.isEmpty ? questions : available)
      ..shuffle(_random);
    pool.sort((a, b) => priority(a).compareTo(priority(b)));
    final limit = max(1, min(requestedCount, pool.length));
    return pool.take(limit).map((question) => question.id).toList();
  }

  int _suggestedMinutes(int questionCount) {
    return max(5, (questionCount * 1.2).ceil());
  }
}
