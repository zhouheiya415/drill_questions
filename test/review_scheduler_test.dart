import 'package:flutter_test/flutter_test.dart';
import 'package:liti/domain/review_scheduler.dart';

void main() {
  final base = DateTime(2026, 1, 1, 9);

  test('wrong answer creates an immediately due review item', () {
    final item = ReviewScheduler.onWrong('q1', null, now: base);
    expect(item.questionId, 'q1');
    expect(item.stage, 0);
    expect(item.wrongCount, 1);
    expect(item.isDue(base), isTrue);

    final repeated = ReviewScheduler.onWrong('q1', item, now: base);
    expect(repeated.wrongCount, 2);
    expect(repeated.isDue(base), isTrue);
  });

  test('correct due review advances intervals and eventually masters', () {
    var item = ReviewScheduler.onWrong('q1', null, now: base);
    item = ReviewScheduler.onCorrect(item, now: base)!;
    expect(item.stage, 1);
    expect(item.nextReviewAt, base.add(const Duration(days: 1)));
    expect(item.isMastered, isFalse);

    final tooEarly = ReviewScheduler.onCorrect(
      item,
      now: base.add(const Duration(hours: 2)),
    );
    expect(tooEarly!.stage, 1);

    item = ReviewScheduler.onCorrect(
      item,
      now: base.add(const Duration(days: 1)),
    )!;
    expect(item.stage, 2);
    item = ReviewScheduler.onCorrect(
      item,
      now: base.add(const Duration(days: 4)),
    )!;
    expect(item.stage, 3);
    item = ReviewScheduler.onCorrect(
      item,
      now: base.add(const Duration(days: 11)),
    )!;
    expect(item.stage, 4);
    item = ReviewScheduler.onCorrect(
      item,
      now: base.add(const Duration(days: 25)),
    )!;
    expect(item.stage, 5);
    expect(item.isMastered, isTrue);
  });

  test('wrong answer resets a mastered review item', () {
    var item = ReviewScheduler.onWrong('q1', null, now: base);
    for (var i = 0; i < 5; i++) {
      item = ReviewScheduler.onCorrect(item, now: item.nextReviewAt)!;
    }
    expect(item.isMastered, isTrue);
    final reset = ReviewScheduler.onWrong('q1', item, now: item.nextReviewAt);
    expect(reset.stage, 0);
    expect(reset.isMastered, isFalse);
    expect(reset.wrongCount, 2);
  });
}
