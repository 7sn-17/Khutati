import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:khutati/data/database/app_database.dart';
import 'package:khutati/data/database/tables.dart';
import 'package:khutati/data/repositories/medx_import_repository.dart';
import 'package:khutati/data/repositories/template_repository.dart';
import 'package:khutati/data/repositories/user_state_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:khutati/domain/plan/medx_plan.dart';
import 'package:khutati/domain/plan/step_progress.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late MedxImportRepository repo;

  setUp(() {
    db = AppDatabase.memory();
    repo = MedxImportRepository(db);
  });

  tearDown(() => db.close());

  Map<String, dynamic> fixture() => jsonDecode(
        File('test/fixtures/medx_hassan_plan.json').readAsStringSync(),
      ) as Map<String, dynamic>;

  test('import activates personal plan, switch back and forth keeps progress',
      () async {
    final MedxPreview preview = await repo.buildPreview('7FcQnupe', fixture());
    await repo.saveAndActivate(preview);

    expect(await repo.activeSource(), '7FcQnupe');
    final PlanRow? plan = await TemplateRepository(db).activePlan();
    expect(plan?.id, 'medx-7FcQnupe');
    expect(plan?.totalDays, 43);
    expect((await db.select(db.tasks).get()).length, 638);
    expect(await repo.ensureActiveImported(), isTrue);

    // Mark a step done on the imported plan.
    final StepRow step = (await db.select(db.steps).get()).first;
    await UserStateRepository(db)
        .setStepCompleted(step.id, StepProgress.completed);

    // Switch to the built-in 68-day plan and back: progress survives.
    await repo.activateBuiltin();
    expect(await repo.activeSource(), MedxImportRepository.builtinSource);
    expect((await TemplateRepository(db).activePlan())?.totalDays, 68);

    await repo.activateImported('7FcQnupe');
    expect((await TemplateRepository(db).activePlan())?.totalDays, 43);
    final UserStepStateRow? state = await (db.select(db.userStepStates)
          ..where((UserStepStates t) => t.stepId.equals(step.id)))
        .getSingleOrNull();
    expect(state?.progress, StepProgress.completed.code);
  });

  test('malformed site response surfaces as badData, not a crash', () async {
    final MedxImportRepository bad = MedxImportRepository(
      db,
      client: MockClient((_) async => http.Response('<html>oops', 200)),
    );
    await expectLater(
      bad.fetchPreview('https://studyplan.medx-application.com/p/7FcQnupe'),
      throwsA(
        isA<MedxException>().having(
          (MedxException e) => e.message,
          'message',
          'badData',
        ),
      ),
    );
  });

  test('invalid link and missing plan are friendly errors', () async {
    await expectLater(
      repo.fetchPreview('not a link'),
      throwsA(isA<MedxException>()),
    );
    final MedxImportRepository missing = MedxImportRepository(
      db,
      client: MockClient((_) async => http.Response('{}', 404)),
    );
    await expectLater(
      missing.fetchPreview('7FcQnupe'),
      throwsA(
        isA<MedxException>().having(
          (MedxException e) => e.message,
          'message',
          'notFound',
        ),
      ),
    );
  });

  test('netlify link fetches from its own origin and stores that link',
      () async {
    final List<Uri> requested = <Uri>[];
    final MedxImportRepository netlify = MedxImportRepository(
      db,
      client: MockClient((http.Request req) async {
        requested.add(req.url);
        return http.Response.bytes(
          utf8.encode(jsonEncode(<String, dynamic>{'data': fixture()})),
          200,
        );
      }),
    );
    final MedxPreview preview = await netlify.fetchPreview(
      'https://medex-plan.netlify.app/p/7B3KHcaL',
    );
    expect(requested.single.host, 'medex-plan.netlify.app');
    expect(preview.link, 'https://medex-plan.netlify.app/p/7B3KHcaL');
    await netlify.saveAndActivate(preview);
    final ImportedPlanRow row = (await netlify.importedPlans()).single;
    expect(row.link, 'https://medex-plan.netlify.app/p/7B3KHcaL');
  });

  test('rootBundle catalog asset is bundled', () async {
    final String text = await rootBundle.loadString('assets/medx_catalog.json');
    expect(jsonDecode(text), isList);
  });
}
