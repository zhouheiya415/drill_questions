import 'package:flutter_test/flutter_test.dart';
import 'package:liti/domain/review_scheduler.dart';

void main() {
  final base = DateTime(2026, 1, 1, 9);
  final nextDay = DateTime(2026, 1, 2);

  test('wrong answer schedules review for the next local day', () {
    final item = ReviewScheduler.onWrong('q1', null, now: base);
    expect(item.questionId, 'q1');
    expect(item.stage, 0);
    expect(item.wrongCount, 1);
    expect(item.nextReviewAt, nextDay);
    expect(item.isDue(base), isFalse);
    expect(item.isDue(nextDay), isTrue);

    final repeated = ReviewScheduler.onWrong(
      'q1',
      item,
      now: base.add(const Duration(hours: 2)),
    );
    expect(repeated.wrongCount, 2);
    expect(repeated.isDue(base), isFalse);
    expect(repeated.nextReviewAt, nextDay);
  });

  test('correct due review advances intervals and eventually masters', () {
    var item = ReviewScheduler.onWrong('q1', null, now: base);
    item = ReviewScheduler.onCorrect(item, now: DateTime(2026, 1, 2, 9))!;
    expect(item.stage, 1);
    expect(item.nextReviewAt, DateTime(2026, 1, 3, 9));
    expect(item.isMastered, isFalse);

    final tooEarly = ReviewScheduler.onCorrect(
      item,
      now: DateTime(2026, 1, 2, 10),
    );
    expect(tooEarly!.stage, 1);

    item = ReviewScheduler.onCorrect(item, now: DateTime(2026, 1, 3, 9))!;
    expect(item.stage, 2);
    expect(item.nextReviewAt, DateTime(2026, 1, 6, 9));

    item = ReviewScheduler.onCorrect(item, now: DateTime(2026, 1, 6, 9))!;
    expect(item.stage, 3);
    expect(item.nextReviewAt, DateTime(2026, 1, 13, 9));

    item = ReviewScheduler.onCorrect(item, now: DateTime(2026, 1, 13, 9))!;
    expect(item.stage, 4);
    expect(item.nextReviewAt, DateTime(2026, 1, 27, 9));

    item = ReviewScheduler.onCorrect(item, now: DateTime(2026, 1, 27, 9))!;
    expect(item.stage, 5);
    expect(item.isMastered, isTrue);
  });

  test('wrong answer resets a mastered review item to next day', () {
    var item = ReviewScheduler.onWrong('q1', null, now: base);
    for (var i = 0; i < 5; i++) {
      item = ReviewScheduler.onCorrect(item, now: item.nextReviewAt)!;
    }
    expect(item.isMastered, isTrue);
    final reset = ReviewScheduler.onWrong('q1', item, now: item.nextReviewAt);
    expect(reset.stage, 0);
    expect(reset.isMastered, isFalse);
    expect(reset.wrongCount, 2);
    expect(
      reset.nextReviewAt,
      DateTime(
        item.nextReviewAt.year,
        item.nextReviewAt.month,
        item.nextReviewAt.day + 1,
      ),
    );
  });
}
