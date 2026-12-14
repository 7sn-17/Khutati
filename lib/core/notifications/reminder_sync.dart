import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database/app_database.dart';
import '../../data/database/database_provider.dart';
import '../../data/providers.dart';
import '../../data/repositories/schedule_repository.dart';
import '../../domain/plan/plan_calendar.dart';
import '../settings/notification_prefs.dart';
import 'focus_notifications.dart';
import 'reminder_scheduler.dart';

/// Keeps scheduled local reminders in step with the effective schedule.
///
/// Reschedules (debounced, replacing the whole reminder set) on: app start,
/// resume, plan switch/import, manual reschedule edits, practical-day
/// changes, task completion and notification-toggle changes. Boot and app
/// update are covered by the plugin's boot receiver restoring the persisted
/// alarms, and the next open re-plans them anyway.
class ReminderSync extends ConsumerStatefulWidget {
  const ReminderSync({required this.child, super.key});
  final Widget child;

  @override
  ConsumerState<ReminderSync> createState() => _ReminderSyncState();
}

class _ReminderSyncState extends ConsumerState<ReminderSync>
    with WidgetsBindingObserver {
  Timer? _debounce;
  final List<StreamSubscription<dynamic>> _subs =
      <StreamSubscription<dynamic>>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final AppDatabase db = ref.read(appDatabaseProvider);
    void poke(dynamic _) => _schedule();
    _subs.add(db.select(db.plans).watch().skip(1).listen(poke));
    _subs.add(db.select(db.scheduleOverrides).watch().skip(1).listen(poke));
    _subs.add(db.select(db.userTaskStates).watch().skip(1).listen(poke));
    _subs.add(db.select(db.userStepStates).watch().skip(1).listen(poke));
    _subs.add(db.select(db.importedPlans).watch().skip(1).listen(poke));
    _subs.add(db.select(db.appSettings).watch().skip(1).listen(poke));
    WidgetsBinding.instance.addPostFrameCallback((_) => _schedule());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    for (final StreamSubscription<dynamic> sub in _subs) {
      unawaited(sub.cancel());
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _schedule();
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 800), () {
      unawaited(_reschedule());
    });
  }

  Future<void> _reschedule() async {
    try {
      final PlanCalendar? calendar = await ref.read(
        planCalendarProvider.future,
      );
      if (calendar == null) return;
      final ScheduleSnapshot snapshot =
          await ref.read(scheduleRepositoryProvider).load(calendar);
      final AppDatabase db = ref.read(appDatabaseProvider);
      final List<UserTaskStateRow> states =
          await db.select(db.userTaskStates).get();
      final List<PlannedReminder> reminders = planReminders(
        schedule: snapshot,
        calendar: calendar,
        prefs: ref.read(notificationPrefsProvider),
        completedTaskIds: <String>{
          for (final UserTaskStateRow state in states)
            if (state.status == 'completed') state.taskId,
        },
        now: DateTime.now(),
      );
      await FocusNotifications.rescheduleReminders(reminders);
    } catch (_) {
      // Never let reminder planning break the app; it retries on next change.
    }
  }

  @override
  Widget build(BuildContext context) {
    // Toggle changes re-plan immediately (channels are also created/deleted
    // by the prefs controller itself).
    ref.listen<NotificationPrefs>(
      notificationPrefsProvider,
      (NotificationPrefs? previous, NotificationPrefs next) => _schedule(),
    );
    return widget.child;
  }
}
