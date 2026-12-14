import 'package:flutter_test/flutter_test.dart';
import 'package:khutati/core/notifications/focus_notifications.dart';
import 'package:khutati/core/notifications/reminder_scheduler.dart';
import 'package:khutati/core/settings/notification_prefs.dart';
import 'package:khutati/data/database/app_database.dart';
import 'package:khutati/data/repositories/schedule_repository.dart';
import 'package:khutati/domain/plan/plan_calendar.dart';
import 'package:khutati/domain/plan/schedule_engine.dart';

ScheduledTask _task(String id, String start, {int minutes = 60}) {
  return ScheduledTask(
    task: TaskRow(
      id: id,
      dayId: 'd1',
      subjectId: 'chem',
      title: 'مهمة $id',
      type: 'lecture',
      sortOrder: 0,
      suggestedStart: start,
      suggestedEnd: null,
      attendanceMinutes: minutes,
      studyMinutes: 0,
      questionMinutes: 0,
    ),
    steps: const <StepRow>[],
    dayNumber: 1,
    order: 0,
    startClock: start,
    endClock: null,
    stepSpans: const <String, ScheduleSpan>{},
  );
}

void main() {
  final PlanCalendar calendar = PlanCalendar(
    startDate: DateTime(2026, 12, 15),
    totalDays: 3,
  );
  ScheduleSnapshot snapshot({String day1Type = 'normal'}) {
    return ScheduleSnapshot(
      days: <ScheduledDay>[
        ScheduledDay(
          dayNumber: 1,
          week: 1,
          type: day1Type,
          startClock: '07:00',
          endClock: '20:00',
          headerTitle: null,
          note: null,
          taskIds: const <String>['a', 'b'],
          breaks: const <ScheduleBreak>[],
        ),
        const ScheduledDay(
          dayNumber: 2,
          week: 1,
          type: 'rest',
          startClock: null,
          endClock: null,
          headerTitle: null,
          note: null,
          taskIds: <String>[],
          breaks: <ScheduleBreak>[],
        ),
      ],
      tasks: <ScheduledTask>[_task('a', '07:00'), _task('b', '09:00')],
      subjects: const <SubjectRow>[],
      isCustom: false,
      practicalWeekdays: const <int>[],
    );
  }

  const NotificationPrefs all = NotificationPrefs(
    tasks: true,
    daily: true,
    review: true,
    timer: true,
  );

  test('morning summary, task reminders and evening review are planned', () {
    final List<PlannedReminder> reminders = planReminders(
      schedule: snapshot(),
      calendar: calendar,
      prefs: all,
      completedTaskIds: const <String>{},
      now: DateTime(2026, 12, 14, 20),
    );
    final Set<KhutatiNotificationChannel> channels =
        reminders.map((PlannedReminder r) => r.channel).toSet();
    expect(channels, contains(KhutatiNotificationChannel.daily));
    expect(channels, contains(KhutatiNotificationChannel.tasks));
    expect(channels, contains(KhutatiNotificationChannel.review));
    // Task a at 07:00 -> reminder 06:50 on day 1.
    expect(
      reminders.any(
        (PlannedReminder r) => r.when == DateTime(2026, 12, 15, 6, 50),
      ),
      isTrue,
    );
    // Rest day gets a rest note, no task/review reminders that day.
    expect(
      reminders.any((PlannedReminder r) => r.title == 'يوم راحة'),
      isTrue,
    );
    // Ids are unique and inside the reminder range.
    final Set<int> ids = reminders.map((PlannedReminder r) => r.id).toSet();
    expect(ids.length, reminders.length);
    expect(
      ids.every(
        (int id) =>
            id >= ReminderIds.idBase &&
            id < ReminderIds.idBase + ReminderIds.idRange,
      ),
      isTrue,
    );
  });

  test('completed tasks and past times are skipped; toggles respected', () {
    final List<PlannedReminder> reminders = planReminders(
      schedule: snapshot(),
      calendar: calendar,
      prefs: const NotificationPrefs(
        tasks: true,
        daily: false,
        review: false,
        timer: true,
      ),
      completedTaskIds: const <String>{'a'},
      now: DateTime(2026, 12, 15, 8),
    );
    expect(reminders.length, 1);
    expect(reminders.single.when, DateTime(2026, 12, 15, 8, 50));
  });
}
