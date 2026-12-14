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
      settingsJson = jsonDecode(
        File('test/fixtures/medx_hassan_plan.json').readAsStringSync(),
      ) as Map<String, dynamic>;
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
      expect(
        medxPlanIdFromLink('https://medex-plan.netlify.app/p/7B3KHcaL'),
        '7B3KHcaL',
      );
      expect(
        medxPlanLinkFromInput('https://medex-plan.netlify.app/p/7B3KHcaL')
            ?.origin,
        kMedxAltSiteUrl,
      );
      expect(
        medxPlanLinkFromInput(
          'https://studyplan.medx-application.com/p/7FcQnupe',
        )?.origin,
        kMedxSiteUrl,
      );
      expect(medxPlanIdFromLink('https://example.com/p/7FcQnupe'), isNull);
      expect(medxPlanIdFromLink(''), isNull);
    });

    test('rebuilds second-site (netlify) plan from its payload', () {
      final Map<String, dynamic> netlifyJson = jsonDecode(
        File('test/fixtures/medx_netlify_plan.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final MedxBuiltPlan built = buildMedxPlan(
        catalog: catalog,
        settings: MedxPlanSettings.fromJson(netlifyJson),
        sourceId: '7B3KHcaL',
        planName: 'خطة فاطمة',
        sourceOrigin: kMedxAltSiteUrl,
      );
      expect(built.startDate, DateTime(2026, 12, 15));
      expect(built.endDate, DateTime(2027, 1, 25));
      expect(built.days, 42);
      expect(built.tasks, greaterThan(0));
      final Map<String, dynamic> dataset =
          jsonDecode(built.datasetJson) as Map<String, dynamic>;
      expect(
        (dataset['meta'] as Map<String, dynamic>)['source'],
        'https://medex-plan.netlify.app/p/7B3KHcaL',
      );
      // labDays {"3":1,"4":1} = Wednesday + Thursday labs.
      final List<dynamic> days = dataset['days'] as List<dynamic>;
      for (final dynamic d in days) {
        final Map<String, dynamic> day = d as Map<String, dynamic>;
        final DateTime date = DateTime.parse(day['date'] as String);
        final bool labWeekday = date.weekday == DateTime.wednesday ||
            date.weekday == DateTime.thursday;
        if (day['type'] == 'practical') {
          expect(labWeekday, isTrue, reason: 'practical on $date');
        }
      }
      expect(
        days.where(
          (dynamic d) => (d as Map<String, dynamic>)['type'] == 'practical',
        ),
        isNotEmpty,
      );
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
        656,
        638,
        652,
        674,
        632,
        300,
        644,
        676,
        650,
        648,
        662,
        608,
        322,
        542,
        666,
        646,
        652,
        666,
        676,
        282,
        670,
        650,
        670,
        640,
        672,
        668,
        338,
        686,
        634,
        668,
        652,
        650,
        648,
        318,
        654,
        662,
        670,
        626,
        660,
        648,
        342,
        626,
        568,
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

    test('Sunday lab day stays Sunday, Monday stays normal', () {
      // Regression (1.1.0): labDays arrives as [1] — the server-compacted
      // form of the site's {0:1} flag map (JS getDay: Sunday=0). Reading
      // the value as a weekday put Hassan's Sunday lab on Monday, so day 6
      // (Sun 20 Dec, 8 tasks, 5h) showed «يوم دراسة» and day 7 (Mon,
      // 21 tasks, 10h44) showed «يوم عملي».
      final MedxPlanSettings settings = MedxPlanSettings.fromJson(settingsJson);
      expect(settings.labWeekdays, <int>[0]); // Sunday, not Monday (1)

      final MedxBuiltPlan built = buildMedxPlan(
        catalog: catalog,
        settings: settings,
        sourceId: '7FcQnupe',
        planName: 'خطة حسن',
      );
      final PlanDataset dataset = PlanDataset.parse(
        built.datasetJson,
        builtin: false,
      );
      final PlanDay sunday = dataset.days[5];
      final PlanDay monday = dataset.days[6];
      expect(sunday.date, DateTime(2026, 12, 20));
      expect(sunday.date.weekday, DateTime.sunday);
      expect(sunday.type, PlanDayTypes.practical);
      expect(sunday.totalMinutes, 300);
      expect(monday.date, DateTime(2026, 12, 21));
      expect(monday.date.weekday, DateTime.monday);
      expect(monday.type, PlanDayTypes.normal);
      expect(monday.totalMinutes, 644);
      // Every practical day in the plan is a Sunday.
      expect(
        dataset.days
            .where((PlanDay d) => d.type == PlanDayTypes.practical)
            .every((PlanDay d) => d.date.weekday == DateTime.sunday),
        isTrue,
      );
      expect(dataset.meta.practicalDays, contains(6));
      expect(dataset.meta.practicalDays, isNot(contains(7)));
    });

    test('labDays wire shapes all map index/key to weekday', () {
      List<int> labs(Object? raw) {
        final Map<String, dynamic> copy =
            jsonDecode(jsonEncode(settingsJson)) as Map<String, dynamic>;
        copy['labDays'] = raw;
        return MedxPlanSettings.fromJson(copy).labWeekdays;
      }

      expect(labs(<int>[1]), <int>[0]); // compacted {0:1} = Sunday
      expect(labs(<Object?>[null, 1]), <int>[1]); // Monday
      expect(labs(<int>[0, 1, 0, 1]), <int>[1, 3]); // Mon + Wed
      expect(labs(<int>[1, 1]), <int>[0, 1]); // Sun + Mon
      expect(labs(<String, int>{'1': 1}), <int>[1]); // map form, Monday
      expect(labs(<String, int>{'0': 1, '3': 1}), <int>[0, 3]);
      expect(labs(<int>[]), isEmpty);
      expect(labs(<String, int>{}), isEmpty);
      expect(labs(null), isEmpty);
    });

    test('any lab-day combination labels exactly those weekdays', () {
      // 1, 2 and 3+ lab days, every weekday, both wire shapes. JS getDay:
      // Sunday=0 … Saturday=6; Dart weekday: Monday=1 … Sunday=7.
      final Map<Object?, Set<int>> cases = <Object?, Set<int>>{
        <int>[1]: <int>{DateTime.sunday},
        <Object?>[null, 1]: <int>{DateTime.monday},
        <String, int>{'6': 1}: <int>{DateTime.saturday},
        <int>[1, 1]: <int>{DateTime.sunday, DateTime.monday},
        <String, int>{'1': 1, '3': 1}: <int>{
          DateTime.monday,
          DateTime.wednesday,
        },
        <int>[0, 0, 1, 0, 1, 0, 1]: <int>{
          DateTime.tuesday,
          DateTime.thursday,
          DateTime.saturday,
        },
        <String, int>{'0': 1, '2': 1, '4': 1, '5': 1}: <int>{
          DateTime.sunday,
          DateTime.tuesday,
          DateTime.thursday,
          DateTime.friday,
        },
        <int>[]: <int>{},
      };
      cases.forEach((Object? raw, Set<int> expectedWeekdays) {
        final Map<String, dynamic> copy =
            jsonDecode(jsonEncode(settingsJson)) as Map<String, dynamic>;
        copy['labDays'] = raw;
        final MedxBuiltPlan built = buildMedxPlan(
          catalog: catalog,
          settings: MedxPlanSettings.fromJson(copy),
          sourceId: '7FcQnupe',
          planName: 'خطة حسن',
        );
        final PlanDataset dataset = PlanDataset.parse(
          built.datasetJson,
          builtin: false,
        );
        for (final PlanDay day in dataset.days) {
          if (day.type == PlanDayTypes.rest) continue;
          expect(
            day.type == PlanDayTypes.practical,
            expectedWeekdays.contains(day.date.weekday),
            reason: 'labDays=$raw day ${day.dayNumber} ${day.date} '
                'weekday ${day.date.weekday} type ${day.type}',
          );
        }
      });
    });

    test('physics teacher aqbiq rebuilds with his catalog', () {
      final Map<String, dynamic> copy =
          jsonDecode(jsonEncode(settingsJson)) as Map<String, dynamic>;
      (copy['s'] as Map<String, dynamic>)['phys'] = <Object?>[
        1,
        0,
        <String>[],
        'aqbiq',
      ];
      final List<MedxChapter> aqbiq = parseMedxPhysAqbiq(
        File('assets/medx_phys_aqbiq.json').readAsStringSync(),
      );
      expect(aqbiq.length, 17);
      final MedxBuiltPlan built = buildMedxPlan(
        catalog: catalog,
        settings: MedxPlanSettings.fromJson(copy),
        sourceId: '7FcQnupe',
        planName: 'خطة حسن',
        physAqbiqChapters: aqbiq,
      );
      final PlanDataset dataset = PlanDataset.parse(
        built.datasetJson,
        builtin: false,
      );
      final List<String> titles = dataset.days
          .expand((PlanDay d) => d.items)
          .map((PlanItem i) => i.title)
          .toList();
      // First Aqbiq foundation video; Habash-only title must be absent.
      expect(titles, contains('مقدمة الكتاب'));
      expect(titles, isNot(contains('التحويل بين الواحدات')));
      expect(
        dataset.meta.subjects
            .firstWhere((PlanSubject s) => s.key == 'phys')
            .instructor,
        'أ. عبد الرحمن أق بيق',
      );
    });

    test('numeric ticks (site stores 1) seed completion', () {
      final Map<String, dynamic> copy =
          jsonDecode(jsonEncode(settingsJson)) as Map<String, dynamic>;
      copy['t'] = <String, int>{'eng.3.0.w': 1, 'eng.3.0.s': 1};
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
