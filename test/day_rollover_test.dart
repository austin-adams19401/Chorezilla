import 'package:chorezilla/logic/day_rollover.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('counts down to the start of the next day', () {
    expect(
      untilNextLocalMidnight(DateTime(2026, 3, 10, 23, 58)),
      const Duration(minutes: 2),
    );
  });

  test('at midnight it waits for the following midnight, never zero', () {
    final now = DateTime(2026, 3, 10);
    expect(now.add(untilNextLocalMidnight(now)), DateTime(2026, 3, 11));
  });

  test('rolls over the end of a month and a year', () {
    final now = DateTime(2026, 12, 31, 12);
    expect(now.add(untilNextLocalMidnight(now)), DateTime(2027, 1, 1));
  });

  test('lands on midnight for every day of a year, clock changes included', () {
    for (var d = 0; d < 366; d++) {
      final now = DateTime(2026, 1, 1 + d, 15, 30);
      final wait = untilNextLocalMidnight(now);
      expect(now.add(wait), DateTime(2026, 1, 2 + d));
      expect(wait, greaterThan(Duration.zero));
    }
  });
}
