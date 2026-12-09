import '../data/models.dart';

/// Spaced-review policy used by the wrong-question notebook.
///
/// Stage 0 means the first scheduled review is due on the next local day.
/// Re-answering the same question during the current session is handled by the
/// session queue; it does not advance the schedule because [nextReviewAt] is
/// already in the future.
class ReviewScheduler {
  const ReviewScheduler._();

  static const List<int> intervalDays = [0, 1, 3, 7, 14, 30];

  static ReviewItem onWrong(
    String questionId,
    ReviewItem? existing, {
    DateTime? now,
  }) {
    final at = now ?? DateTime.now();
    return ReviewItem(
      questionId: questionId,
      stage: 0,
      nextReviewAt: DateTime(at.year, at.month, at.day + 1),
      lastReviewedAt: at,
      correctStreak: 0,
      wrongCount: (existing?.wrongCount ?? 0) + 1,
      status: 'learning',
    );
  }

  /// Advances a review item when it is due. If it is not due, returns the
  /// existing item unchanged so ordinary practice cannot inflate mastery.
  static ReviewItem? onCorrect(ReviewItem? existing, {DateTime? now}) {
    if (existing == null) return null;
    final at = now ?? DateTime.now();
    if (!existing.isDue(at)) return existing;

    final nextStage = (existing.stage + 1).clamp(0, intervalDays.length - 1);
    final interval = intervalDays[nextStage];
    return existing.copyWith(
      stage: nextStage,
      nextReviewAt: at.add(Duration(days: interval)),
      lastReviewedAt: at,
      correctStreak: existing.correctStreak + 1,
      wrongCount: existing.wrongCount,
      status: nextStage >= intervalDays.length - 1 ? 'mastered' : 'learning',
    );
  }

  static int totalStages() => intervalDays.length - 1;

  static double masteryProgress(ReviewItem item) {
    if (item.isMastered) return 1;
    return (item.stage / totalStages()).clamp(0.0, 1.0);
  }

  static String nextReviewLabel(ReviewItem item, {DateTime? now}) {
    final at = now ?? DateTime.now();
    if (item.isMastered) return '已掌握';
    if (item.isDue(at)) return '待复习';
    final diff = item.nextReviewAt.difference(at);
    if (diff.inDays >= 1) return '${diff.inDays} 天后';
    if (diff.inHours >= 1) return '${diff.inHours} 小时后';
    return '${diff.inMinutes.clamp(1, 59)} 分钟后';
  }
}
