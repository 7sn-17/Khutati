import 'package:flutter_test/flutter_test.dart';
import 'package:khutati/features/achievements/application/achievements_controller.dart';

void main() {
  test('built-in 68-day plan keeps reference thresholds', () {
    expect(planDayThresholds(68), <int>[7, 17, 34, 51, 68]);
    expect(planDayThresholds(90), <int>[7, 17, 34, 51, 68]);
  });

  test('shorter imported plans scale and end at their last day', () {
    expect(planDayThresholds(43), <int>[5, 11, 22, 33, 43]);
    final List<int> t = planDayThresholds(20);
    expect(t.last, 20);
    for (int i = 1; i < t.length; i++) {
      expect(t[i], greaterThan(t[i - 1]));
    }
  });
}
