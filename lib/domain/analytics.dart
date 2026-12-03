import 'dart:math' as math;

import '../data/models.dart';
import '../data/repositories.dart';

class QuestionAttemptStat {
  const QuestionAttemptStat({
    this.attempts = 0,
    this.correct = 0,
    this.lastAttemptAt,
  });

  final int attempts;
  final int correct;
  final DateTime? lastAttemptAt;

  double get accuracy => attempts == 0 ? 0 : correct / attempts;
}

class KnowledgeProgress {
  const KnowledgeProgress({
    required this.point,
    required this.availableQuestions,
    required this.attemptedQuestions,
    required this.attempts,
    required this.correct,
  });

  final KnowledgePoint point;
  final int availableQuestions;
  final int attemptedQuestions;
  final int attempts;
  final int correct;

  double get accuracy => attempts == 0 ? 0 : correct / attempts;

  double get coverage {
    if (availableQuestions == 0) return 0;
    return (attemptedQuestions / availableQuestions).clamp(0.0, 1.0);
  }

  double get masteryScore {
    if (attempts == 0) return 0;
    final confidence = (0.25 + attempts * 0.08).clamp(0.25, 0.85);
    final accuracyPart = accuracy * confidence;
    final coverageBonus = coverage * 0.15;
    return (accuracyPart + coverageBonus).clamp(0.0, 1.0);
  }

  String get statusLabel {
    if (attempts == 0) return '未开始';
    if (masteryScore >= 0.8) return '已掌握';
    if (masteryScore >= 0.5) return '巩固中';
    return '薄弱';
  }

  bool get needsWork => attempts == 0 || masteryScore < 0.8;
}

class ModuleProgress {
  const ModuleProgress({
    required this.module,
    required this.points,
    required this.totalQuestions,
    required this.attemptedQuestions,
    required this.attempts,
    required this.correct,
  });

  final ContentModule module;
  final List<KnowledgeProgress> points;
  final int totalQuestions;
  final int attemptedQuestions;
  final int attempts;
  final int correct;

  double get accuracy => attempts == 0 ? 0 : correct / attempts;

  double get coverage {
    if (totalQuestions == 0) return 0;
    return (attemptedQuestions / totalQuestions).clamp(0.0, 1.0);
  }

  double get mastery {
    final scored = points.where((point) => point.availableQuestions > 0);
    if (scored.isEmpty) return 0;
    final total = scored.fold<double>(
      0,
      (sum, point) => sum + point.masteryScore,
    );
    return total / scored.length;
  }

  int get weakPointCount => points
      .where((point) => point.needsWork && point.availableQuestions > 0)
      .length;

  KnowledgeProgress? get weakestPoint {
    final candidates = points
        .where((point) => point.availableQuestions > 0)
        .toList();
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => a.masteryScore.compareTo(b.masteryScore));
    return candidates.first;
  }
}

class ReviewEntry {
  const ReviewEntry({required this.item, required this.question});

  final ReviewItem item;
  final Question question;
}

class DailyActivity {
  const DailyActivity({
    required this.date,
    required this.answered,
    required this.correct,
    required this.minutes,
  });

  final DateTime date;
  final int answered;
  final int correct;
  final int minutes;

  double get accuracy => answered == 0 ? 0 : correct / answered;
}

class AnalyticsSnapshot {
  const AnalyticsSnapshot({
    required this.settings,
    required this.questions,
    required this.questionById,
    required this.knowledgePoints,
    required this.moduleProgress,
    required this.reviewEntries,
    required this.reviewByQuestionId,
    required this.questionStats,
    required this.attempts,
    required this.activeSession,
    required this.totalQuestions,
    required this.attemptedQuestions,
    required this.totalAttempts,
    required this.correctAttempts,
    required this.todayAttempts,
    required this.todayCorrect,
    required this.todayMinutes,
    required this.currentStreak,
    required this.dueReviewCount,
    required this.wrongBookCount,
    required this.weekActivity,
    required this.todayTimedAttempts,
    required this.phaseIndex,
    required this.overallMastery,
    required this.recentAttempts,
  });

  final AppSettings settings;
  final List<Question> questions;
  final Map<String, Question> questionById;
  final List<KnowledgePoint> knowledgePoints;
  final List<ModuleProgress> moduleProgress;
  final List<ReviewEntry> reviewEntries;
  final Map<String, ReviewEntry> reviewByQuestionId;
  final Map<String, QuestionAttemptStat> questionStats;
  final List<Attempt> attempts;
  final PracticeState? activeSession;
  final int totalQuestions;
  final int attemptedQuestions;
  final int totalAttempts;
  final int correctAttempts;
  final int todayAttempts;
  final int todayCorrect;
  final int todayMinutes;
  final int currentStreak;
  final int dueReviewCount;
  final int wrongBookCount;
  final List<DailyActivity> weekActivity;
  final int todayTimedAttempts;
  final int phaseIndex;
  final double overallMastery;
  final List<Attempt> recentAttempts;

  double get overallAccuracy =>
      totalAttempts == 0 ? 0 : correctAttempts / totalAttempts;

  double get todayAccuracy =>
      todayAttempts == 0 ? 0 : todayCorrect / todayAttempts;

  int get targetDaysLeft => settings.targetDaysLeft;

  List<ModuleProgress> get sortedModules =>
      List<ModuleProgress>.from(moduleProgress);

  List<KnowledgeProgress> get weakestPoints {
    final result = <KnowledgeProgress>[];
    for (final module in moduleProgress) {
      for (final point in module.points) {
        if (point.availableQuestions > 0 && point.needsWork) {
          result.add(point);
        }
      }
    }
    result.sort((a, b) {
      if (a.attempts == 0 && b.attempts != 0) return 1;
      if (b.attempts == 0 && a.attempts != 0) return -1;
      return a.masteryScore.compareTo(b.masteryScore);
    });
    return result;
  }

  KnowledgeProgress? get primaryWeakPoint {
    final points = weakestPoints;
    return points.isEmpty ? null : points.first;
  }

  int get dailyGoal => settings.dailyGoalQuestions;

  int get todayGoalRemaining => math.max(0, dailyGoal - todayAttempts);

  List<ReviewEntry> dueReviews({DateTime? at}) {
    final now = at ?? DateTime.now();
    return reviewEntries.where((entry) => entry.item.isDue(now)).toList()
      ..sort((a, b) {
        final byDate = a.item.nextReviewAt.compareTo(b.item.nextReviewAt);
        if (byDate != 0) return byDate;
        return b.item.wrongCount.compareTo(a.item.wrongCount);
      });
  }

  List<ReviewEntry> get learningReviews =>
      reviewEntries.where((entry) => entry.item.status != 'mastered').toList()
        ..sort((a, b) => b.item.wrongCount.compareTo(a.item.wrongCount));

  List<ReviewEntry> get masteredReviews =>
      reviewEntries.where((entry) => entry.item.isMastered).toList()..sort(
        (a, b) => (b.item.lastReviewedAt ?? DateTime(0)).compareTo(
          a.item.lastReviewedAt ?? DateTime(0),
        ),
      );
}

class AnalyticsService {
  AnalyticsService({
    required this.questionRepository,
    required this.studyRepository,
  });

  final QuestionRepository questionRepository;
  final StudyRepository studyRepository;

  Future<AnalyticsSnapshot> load({
    required AppSettings settings,
    required ContentCatalog catalog,
  }) async {
    final results = await Future.wait<Object?>([
      questionRepository.getQuestions(),
      questionRepository.getKnowledgePoints(),
      studyRepository.getAllAttempts(),
      studyRepository.getReviewItems(),
      studyRepository.getLatestActiveSession(),
    ]);
    final questions = results[0] as List<Question>;
    final knowledgePoints = results[1] as List<KnowledgePoint>;
    final attempts = results[2] as List<Attempt>;
    final reviewItems = results[3] as List<ReviewItem>;
    final activeSession = results[4] as PracticeState?;
    final now = DateTime.now();

    final questionById = {
      for (final question in questions) question.id: question,
    };
    final questionToModule = {
      for (final question in questions) question.id: question.moduleId,
    };
    final questionToPoint = {
      for (final question in questions) question.id: question.knowledgePointId,
    };

    final questionStats = <String, QuestionAttemptStat>{};
    final totalAttemptsByQuestion = <String, int>{};
    final correctAttemptsByQuestion = <String, int>{};
    final lastAttemptByQuestion = <String, DateTime>{};
    var totalAttempts = 0;
    var correctAttempts = 0;
    var todayAttempts = 0;
    var todayCorrect = 0;
    var todayMinutes = 0;
    var todayElapsedMs = 0;
    var todayTimed = 0;
    final today = startOfDay(now);
    final dateKeys = <String>{};
    final perDay = <String, List<int>>{};

    for (final attempt in attempts) {
      final question = questionById[attempt.questionId];
      if (question == null) continue;
      totalAttempts++;
      if (attempt.isCorrect) correctAttempts++;
      final key = localDateKey(attempt.createdAt);
      dateKeys.add(key);
      totalAttemptsByQuestion[attempt.questionId] =
          (totalAttemptsByQuestion[attempt.questionId] ?? 0) + 1;
      if (attempt.isCorrect) {
        correctAttemptsByQuestion[attempt.questionId] =
            (correctAttemptsByQuestion[attempt.questionId] ?? 0) + 1;
      }
      final last = lastAttemptByQuestion[attempt.questionId];
      if (last == null || attempt.createdAt.isAfter(last)) {
        lastAttemptByQuestion[attempt.questionId] = attempt.createdAt;
      }
      if (!attempt.createdAt.isBefore(today)) {
        todayAttempts++;
        if (attempt.isCorrect) todayCorrect++;
        todayElapsedMs += attempt.elapsedMs;
        if (attempt.mode == PracticeMode.timed.name) todayTimed++;
      }
      final dayList = perDay.putIfAbsent(key, () => [0, 0, 0]);
      dayList[0]++;
      if (attempt.isCorrect) dayList[1]++;
      dayList[2] += attempt.elapsedMs;
    }

    for (final id in totalAttemptsByQuestion.keys) {
      questionStats[id] = QuestionAttemptStat(
        attempts: totalAttemptsByQuestion[id] ?? 0,
        correct: correctAttemptsByQuestion[id] ?? 0,
        lastAttemptAt: lastAttemptByQuestion[id],
      );
    }

    final reviewByQuestionId = <String, ReviewEntry>{};
    for (final item in reviewItems) {
      final question = questionById[item.questionId];
      if (question != null) {
        reviewByQuestionId[item.questionId] = ReviewEntry(
          item: item,
          question: question,
        );
      }
    }
    final reviewEntries = reviewByQuestionId.values.toList()
      ..sort((a, b) {
        final byDue = a.item.isDue(now) == b.item.isDue(now)
            ? 0
            : (a.item.isDue(now) ? -1 : 1);
        if (byDue != 0) return byDue;
        return a.item.nextReviewAt.compareTo(b.item.nextReviewAt);
      });
    final dueCount = reviewEntries
        .where((entry) => entry.item.isDue(now))
        .length;
    final wrongBookCount = reviewEntries
        .where((entry) => entry.item.status != 'mastered')
        .length;

    final pointsByModule = <String, List<KnowledgePoint>>{};
    for (final point in knowledgePoints) {
      pointsByModule.putIfAbsent(point.moduleId, () => []).add(point);
    }
    final attemptsByPoint = <String, int>{};
    final correctByPoint = <String, int>{};
    final attemptedQuestionsByPoint = <String, Set<String>>{};
    for (final attempt in attempts) {
      final pointId = questionToPoint[attempt.questionId];
      if (pointId == null) continue;
      attemptsByPoint[pointId] = (attemptsByPoint[pointId] ?? 0) + 1;
      if (attempt.isCorrect) {
        correctByPoint[pointId] = (correctByPoint[pointId] ?? 0) + 1;
      }
      attemptedQuestionsByPoint
          .putIfAbsent(pointId, () => <String>{})
          .add(attempt.questionId);
    }
    final availableByPoint = <String, int>{};
    for (final question in questions) {
      availableByPoint[question.knowledgePointId] =
          (availableByPoint[question.knowledgePointId] ?? 0) + 1;
    }

    final moduleProgress = <ModuleProgress>[];
    for (final module in catalog.modules) {
      final modulePoints = <KnowledgeProgress>[];
      final dbPoints = pointsByModule[module.id] ?? const <KnowledgePoint>[];
      final orderedPoints = _sortPoints(module, dbPoints);
      for (final point in orderedPoints) {
        modulePoints.add(
          KnowledgeProgress(
            point: point,
            availableQuestions: availableByPoint[point.id] ?? 0,
            attemptedQuestions:
                attemptedQuestionsByPoint[point.id]?.length ?? 0,
            attempts: attemptsByPoint[point.id] ?? 0,
            correct: correctByPoint[point.id] ?? 0,
          ),
        );
      }

      final moduleQuestions = questions
          .where((question) => question.moduleId == module.id)
          .toList();
      final moduleAttemptedIds = <String>{};
      var moduleAttempts = 0;
      var moduleCorrect = 0;
      for (final attempt in attempts) {
        if (questionToModule[attempt.questionId] != module.id) continue;
        moduleAttempts++;
        moduleAttemptedIds.add(attempt.questionId);
        if (attempt.isCorrect) moduleCorrect++;
      }
      moduleProgress.add(
        ModuleProgress(
          module: module,
          points: modulePoints,
          totalQuestions: moduleQuestions.length,
          attemptedQuestions: moduleAttemptedIds.length,
          attempts: moduleAttempts,
          correct: moduleCorrect,
        ),
      );
    }

    final masteredOrMore = [...moduleProgress];
    final overallMastery = masteredOrMore.isEmpty
        ? 0.0
        : masteredOrMore.fold<double>(
                0,
                (sum, module) => sum + module.mastery,
              ) /
              masteredOrMore.length;

    final activity = <DailyActivity>[];
    for (var i = 6; i >= 0; i--) {
      final day = today.subtract(Duration(days: i));
      final key = localDateKey(day);
      final values = perDay[key] ?? const [0, 0, 0];
      activity.add(
        DailyActivity(
          date: day,
          answered: values[0],
          correct: values[1],
          minutes: values[2] ~/ 60000,
        ),
      );
    }

    todayMinutes = todayElapsedMs ~/ 60000;
    final currentStreak = _calculateStreak(dateKeys, today);
    final daysLeft = settings.targetDaysLeft;
    final phaseIndex = _phaseIndex(
      diagnosticDone: settings.diagnosticDone,
      progress: overallMastery,
      daysLeft: daysLeft,
    );

    final recentAttempts = List<Attempt>.from(attempts)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    return AnalyticsSnapshot(
      settings: settings,
      questions: questions,
      questionById: questionById,
      knowledgePoints: knowledgePoints,
      moduleProgress: moduleProgress,
      reviewEntries: reviewEntries,
      reviewByQuestionId: reviewByQuestionId,
      questionStats: questionStats,
      attempts: attempts,
      activeSession: activeSession,
      totalQuestions: questions.length,
      attemptedQuestions: totalAttemptsByQuestion.length,
      totalAttempts: totalAttempts,
      correctAttempts: correctAttempts,
      todayAttempts: todayAttempts,
      todayCorrect: todayCorrect,
      todayMinutes: todayMinutes,
      currentStreak: currentStreak,
      dueReviewCount: dueCount,
      wrongBookCount: wrongBookCount,
      weekActivity: activity,
      todayTimedAttempts: todayTimed,
      phaseIndex: phaseIndex,
      overallMastery: overallMastery,
      recentAttempts: recentAttempts,
    );
  }

  List<KnowledgePoint> _sortPoints(
    ContentModule module,
    List<KnowledgePoint> points,
  ) {
    final builtInOrder = {
      for (final point in module.knowledgePoints) point.id: point.sortOrder,
    };
    final copy = List<KnowledgePoint>.from(points);
    copy.sort((a, b) {
      final aOrder = builtInOrder[a.id] ?? 1000 + a.sortOrder;
      final bOrder = builtInOrder[b.id] ?? 1000 + b.sortOrder;
      if (aOrder != bOrder) return aOrder.compareTo(bOrder);
      return a.name.compareTo(b.name);
    });
    return copy;
  }

  int _calculateStreak(Set<String> dateKeys, DateTime today) {
    if (dateKeys.isEmpty) return 0;
    var cursor = today;
    if (!dateKeys.contains(localDateKey(cursor))) {
      cursor = cursor.subtract(const Duration(days: 1));
    }
    var streak = 0;
    while (dateKeys.contains(localDateKey(cursor))) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return streak;
  }

  int _phaseIndex({
    required bool diagnosticDone,
    required double progress,
    required int daysLeft,
  }) {
    if (!diagnosticDone) return 0;
    if (daysLeft <= 21 && progress >= 0.2) return 3;
    if (progress >= 0.72) return 3;
    if (progress >= 0.32) return 2;
    return 1;
  }
}
