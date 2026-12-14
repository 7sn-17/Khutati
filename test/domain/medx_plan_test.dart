import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:khutati/domain/plan/medx_plan.dart';
import 'package:khutati/domain/plan/plan_dataset.dart';

void main() {
  group('MedX plan link import', () {
    late List<MedxSubject> catalog;
    late Map<String, dynamic> settingsJson;

    setUpAll(() {
      catalog = parseMedxCatalog(
        File('assets/medx_catalog.json').readAsStringSync(),
      );
      settingsJson =
          jsonDecode(
                File('test/fixtures/medx_hassan_plan.json').readAsStringSync(),
              )
              as Map<String, dynamic>;
    });

    test('catalog carries all five subjects and 665 videos', () {
      expect(catalog.length, 5);
      final int videos = catalog.fold<int>(
        0,
        (int sum, MedxSubject s) =>
            sum +
            s.chapters.fold<int>(
              0,
              (int a, MedxChapter c) => a + c.videos.length,
            ),
      );
      expect(videos, 665);
    });

    test('extracts the plan id from a pasted link', () {
      expect(
        medxPlanIdFromLink('https://studyplan.medx-application.com/p/7FcQnupe'),
        '7FcQnupe',
      );
      expect(medxPlanIdFromLink(' 7FcQnupe '), '7FcQnupe');
      expect(medxPlanIdFromLink('https://example.com/p/7FcQnupe'), isNull);
      expect(medxPlanIdFromLink(''), isNull);
    });

    test('rebuilds Hassan plan exactly as the site summary', () {
      final MedxBuiltPlan built = buildMedxPlan(
        catalog: catalog,
        settings: MedxPlanSettings.fromJson(settingsJson),
        sourceId: '7FcQnupe',
        planName: 'خطة حسن',
      );
      // Site summary for this link: 2026-12-15 → 2027-01-26, tm=25912.
      expect(built.days, 43);
      expect(built.tasks, 638);
      expect(built.totalMinutes, 25912);
      expect(built.startDate, DateTime(2026, 12, 15));
      expect(built.endDate, DateTime(2027, 1, 26));

      final PlanDataset dataset = PlanDataset.parse(
        built.datasetJson,
        builtin: false,
      );
      expect(dataset.days.length, 43);
      expect(dataset.itemCount, 638);
      // Per-day loads printed by the site (sum.pd).
      const List<int> expectedLoads = <int>[
        656, 638, 652, 674, 632, 300, 644, 676, 650, 648, 662, 608, 322,
        542, 666, 646, 652, 666, 676, 282, 670, 650, 670, 640, 672, 668,
        338, 686, 634, 668, 652, 650, 648, 318, 654, 662, 670, 626, 660,
        648, 342, 626, 568,
      ];
      expect(
        dataset.days.map((PlanDay d) => d.totalMinutes).toList(),
        expectedLoads,
      );
      // First task of day 1 keeps the site clock times.
      final PlanItem first = dataset.days.first.items.first;
      expect(first.attendance!.start, '07:00');
      expect(first.id, startsWith('medx-7FcQnupe-'));
    });

    test('already-done lessons are excluded, ticks seed completion', () {
      final Map<String, dynamic> copy =
          jsonDecode(jsonEncode(settingsJson)) as Map<String, dynamic>;
      copy['t'] = <String, bool>{'eng.3.0.w': true, 'eng.3.0.s': true};
      final MedxBuiltPlan built = buildMedxPlan(
        catalog: catalog,
        settings: MedxPlanSettings.fromJson(copy),
        sourceId: '7FcQnupe',
        planName: 'خطة حسن',
      );
      expect(
        built.completedStepIds,
        containsAll(<String>[
          'medx-7FcQnupe-eng-3-0-attend',
          'medx-7FcQnupe-eng-3-0-study',
        ]),
      );
    });
  });
}
