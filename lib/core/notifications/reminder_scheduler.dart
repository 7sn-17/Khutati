import '../../data/repositories/schedule_repository.dart';
import '../../domain/plan/plan_calendar.dart';
import '../settings/notification_prefs.dart';
import 'focus_notifications.dart';

/// One planned local reminder. Pure data so the planning rules are unit
/// tested without the platform plugin.
class PlannedReminder {
  const PlannedReminder({
    required this.id,
    required this.channel,
    required this.when,
    required this.title,
    required this.body,
  });

  final int id;
  final KhutatiNotificationChannel channel;
  final DateTime when;
  final String title;
  final String body;
}

/// Reminder notification ids live in [idBase, idBase + idRange) so a
/// reschedule can cancel exactly its own set and never touch the focus
/// timer alerts (1001/1002).
///
/// Ids are assigned sequentially (idBase + position) after sorting, never
/// hashed: with ~140 reminders a week, hashing into a 9000 range collides
/// more often than not (birthday bound), and a collided id silently
/// overwrites another reminder's alarm — it simply never fires.
abstract final class ReminderIds {
  static const int idBase = 10000;
  static const int idRange = 9000;
}

/// Builds the next [horizonDays] of reminders from the effective schedule —
/// the same snapshot Today renders, so imported plans, practical-day
/// changes and manual reschedules are all reflected exactly.
///
/// * tasks channel: 10 minutes before each unfinished task starts.
/// * daily channel: 7:00 AM morning summary (or rest-day note).
/// * review channel: 9:00 PM evening review / unfinished nudge.
List<PlannedReminder> planReminders({
  required ScheduleSnapshot schedule,
  required PlanCalendar calendar,
  required NotificationPrefs prefs,
  required Set<String> completedTaskIds,
  required DateTime now,
  int horizonDays = 7,
}) {
  final List<PlannedReminder> out = <PlannedReminder>[];
  final DateTime today = DateTime(now.year, now.month, now.day);

  for (int offset = 0; offset < horizonDays; offset++) {
    final DateTime date = DateTime(today.year, today.month, today.day + offset);
    final int? dayNumber = calendar.dayNumberFor(date);
    if (dayNumber == null) continue;
    final ScheduledDay? day = schedule.day(dayNumber);
    if (day == null) continue;
    final List<ScheduledTask> tasks = schedule.tasksForDay(dayNumber);
    final List<ScheduledTask> remaining = tasks
        .where((ScheduledTask t) => !completedTaskIds.contains(t.task.id))
        .toList();

    if (prefs.daily) {
      final DateTime when = DateTime(date.year, date.month, date.day, 7);
      if (when.isAfter(now)) {
        final int minutes = remaining.fold<int>(
          0,
          (int sum, ScheduledTask t) => sum + t.plannedMinutes,
        );
        out.add(
          PlannedReminder(
            id: 0,
            channel: KhutatiNotificationChannel.daily,
            when: when,
            title: day.isRest ? 'يوم راحة' : 'صباح الخير، يومك الدراسي جاهز',
            body: day.isRest
                ? 'اليوم راحة في خطتك. استرح وارجع غداً بقوة.'
                : remaining.isEmpty
                    ? 'مهام اليوم منجزة. أحسنت!'
                    : 'عندك ${remaining.length} مهمة اليوم '
                        '(${_hoursLabel(minutes)}). أولها: '
                        '${remaining.first.task.title}',
          ),
        );
      }
    }

    if (prefs.tasks && !day.isRest) {
      for (final ScheduledTask task in remaining) {
        final DateTime? start = _atClock(date, task.startClock);
        if (start == null) continue;
        final DateTime when = start.subtract(const Duration(minutes: 10));
        if (!when.isAfter(now)) continue;
        out.add(
          PlannedReminder(
            id: 0,
            channel: KhutatiNotificationChannel.tasks,
            when: when,
            title: 'مهمة بعد 10 دقائق',
            body: '${task.task.title} — تبدأ ${task.startClock}. جهّز نفسك.',
          ),
        );
      }
    }

    if (prefs.review && !day.isRest && remaining.isNotEmpty) {
      final DateTime when = DateTime(date.year, date.month, date.day, 21);
      if (when.isAfter(now)) {
        out.add(
          PlannedReminder(
            id: 0,
            channel: KhutatiNotificationChannel.review,
            when: when,
            title: 'مراجعة المساء',
            body: offset == 0
                ? 'بقي عندك ${remaining.length} مهمة اليوم. '
                    'أنهِ ما تستطيع وحافظ على سلسلة أيامك.'
                : 'راجع مهام اليوم قبل النوم وحافظ على سلسلة أيامك.',
          ),
        );
      }
    }
  }

  out.sort((PlannedReminder a, PlannedReminder b) => a.when.compareTo(b.when));
  // A full week is ~140 reminders (18 tasks/day + daily + review); the cap
  // must cover the whole horizon or the last days silently lose theirs.
  // Android's per-app pending-alarm quota is far above this, but never hand
  // the platform an unbounded list.
  final List<PlannedReminder> capped =
      out.length <= 250 ? out : out.sublist(0, 250);
  // Sequential ids: unique by construction, inside the reminder range.
  return <PlannedReminder>[
    for (int i = 0; i < capped.length; i++)
      PlannedReminder(
        id: ReminderIds.idBase + i,
        channel: capped[i].channel,
        when: capped[i].when,
        title: capped[i].title,
        body: capped[i].body,
      ),
  ];
}

String _hoursLabel(int minutes) {
  final int hours = minutes ~/ 60;
  final int rest = minutes % 60;
  if (hours == 0) return '$rest دقيقة';
  if (rest == 0) return '$hours ساعة';
  return '$hours ساعة و$rest دقيقة';
}

DateTime? _atClock(DateTime date, String? clock) {
  if (clock == null) return null;
  final List<String> parts = clock.split(':');
  if (parts.length != 2) return null;
  final int? hour = int.tryParse(parts[0]);
  final int? minute = int.tryParse(parts[1]);
  if (hour == null || minute == null) return null;
  return DateTime(date.year, date.month, date.day, hour, minute);
}
