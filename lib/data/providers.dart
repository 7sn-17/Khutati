import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/plan/plan_calendar.dart';
import 'database/app_database.dart';
import 'database/database_provider.dart';
import 'repositories/medx_import_repository.dart';
import 'repositories/plan_progress_repository.dart';
import 'repositories/schedule_repository.dart';
import 'repositories/template_repository.dart';
import 'repositories/user_state_repository.dart';

/// Single wiring point for the data layer. Screens depend on repositories, not
/// on Drift, so the plan engine can be tested without Flutter (PRD section 7).
final Provider<TemplateRepository> templateRepositoryProvider =
    Provider<TemplateRepository>((Ref ref) {
  return TemplateRepository(ref.watch(appDatabaseProvider));
});

final Provider<UserStateRepository> userStateRepositoryProvider =
    Provider<UserStateRepository>((Ref ref) {
  return UserStateRepository(ref.watch(appDatabaseProvider));
});

/// The single owner of practical-weekday settings and effective schedule
/// generation. Both tabs and every derived read model use this repository.
final Provider<ScheduleRepository> scheduleRepositoryProvider =
    Provider<ScheduleRepository>((Ref ref) {
  return ScheduleRepository(
    ref.watch(appDatabaseProvider),
    ref.watch(templateRepositoryProvider),
  );
});

final Provider<PlanProgressRepository> planProgressRepositoryProvider =
    Provider<PlanProgressRepository>((Ref ref) {
  return PlanProgressRepository(ref.watch(appDatabaseProvider));
});

final Provider<MedxImportRepository> medxImportRepositoryProvider =
    Provider<MedxImportRepository>((Ref ref) {
  return MedxImportRepository(ref.watch(appDatabaseProvider));
});

/// The active plan row (built-in or imported); re-emits on plan switch.
final StreamProvider<PlanRow?> activePlanProvider =
    StreamProvider<PlanRow?>((Ref ref) {
  return ref.watch(templateRepositoryProvider).watchActivePlan();
});

/// Date mapping derived from the active plan row, never hard-coded.
/// The importer stores the start date at UTC noon, so its UTC components
/// are the plan's calendar date in every timezone. Existing installs whose
/// built-in row predates that convention keep the dataset's fixed date.
final FutureProvider<PlanCalendar?> planCalendarProvider =
    FutureProvider<PlanCalendar?>((Ref ref) async {
  final PlanRow? plan = await ref.watch(activePlanProvider.future);
  if (plan == null) return null;
  if (plan.id == 'medx-68') {
    return PlanCalendar(
      startDate: DateTime(2026, 11, 19),
      totalDays: plan.totalDays,
    );
  }
  final DateTime start = plan.startDate.toUtc();
  return PlanCalendar(
    startDate: DateTime(start.year, start.month, start.day),
    totalDays: plan.totalDays,
  );
});
