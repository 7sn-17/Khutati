import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'reminder_scheduler.dart';

/// The one place that owns the local-notification plugin and every Android
/// channel. The first channel definition on Android is permanent, so all four
/// are created here with their final importance.
enum KhutatiNotificationChannel { tasks, daily, review, timer }

extension KhutatiNotificationChannelInfo on KhutatiNotificationChannel {
  String get id => switch (this) {
        KhutatiNotificationChannel.tasks => 'khutati_reminders_tasks_v1',
        KhutatiNotificationChannel.daily => 'khutati_reminders_daily_v1',
        KhutatiNotificationChannel.review => 'khutati_reminders_review_v1',
        KhutatiNotificationChannel.timer => 'khutati_timer_alerts',
      };

  String get name => switch (this) {
        KhutatiNotificationChannel.tasks => 'تذكير المهام',
        KhutatiNotificationChannel.daily => 'ملخص اليوم',
        KhutatiNotificationChannel.review => 'مراجعة المهام',
        KhutatiNotificationChannel.timer => 'تنبيهات الجلسات',
      };

  String get description => switch (this) {
        KhutatiNotificationChannel.tasks => 'تنبيه قبل بدء مهمة من جدول اليوم',
        KhutatiNotificationChannel.daily => 'ملخص إنجاز اليوم وخطة الغد',
        KhutatiNotificationChannel.review =>
          'تذكير بمراجعة المهام والأسئلة المعلّمة',
        KhutatiNotificationChannel.timer =>
          'صوت واهتزاز عند انتهاء جلسة التركيز أو الاستراحة',
      };

  int get notificationId => switch (this) {
        KhutatiNotificationChannel.tasks => 2001,
        KhutatiNotificationChannel.daily => 2002,
        KhutatiNotificationChannel.review => 2003,
        KhutatiNotificationChannel.timer => 1001,
      };

  AndroidNotificationDetails get androidDetails => AndroidNotificationDetails(
        id,
        name,
        channelDescription: description,
        importance: this == KhutatiNotificationChannel.timer
            ? Importance.max
            : Importance.high,
        priority: Priority.high,
        category: this == KhutatiNotificationChannel.timer
            ? AndroidNotificationCategory.alarm
            : AndroidNotificationCategory.reminder,
        playSound: true,
        enableVibration: true,
        visibility: NotificationVisibility.public,
      );

  AndroidNotificationChannel get platformChannel => AndroidNotificationChannel(
        id,
        name,
        description: description,
        importance: this == KhutatiNotificationChannel.timer
            ? Importance.max
            : Importance.high,
        playSound: true,
        enableVibration: true,
        showBadge: this != KhutatiNotificationChannel.timer,
      );
}

abstract final class FocusNotifications {
  /// Set by the app shell: receives the payload of a tapped notification
  /// ('reminder:tasks' | 'reminder:daily' | 'reminder:review' |
  /// 'focus:done' | 'focus:break-done') so taps deep-link to the right tab.
  /// A tap that cold-starts the app is replayed once the shell registers.
  static void Function(String payload)? onTap;
  static String? _pendingTap;

  static void registerTapHandler(void Function(String payload) handler) {
    onTap = handler;
    final String? pending = _pendingTap;
    _pendingTap = null;
    if (pending != null) handler(pending);
  }

  static void _handleTap(String? payload) {
    if (payload == null || payload.isEmpty) return;
    final void Function(String)? handler = onTap;
    if (handler == null) {
      _pendingTap = payload;
    } else {
      handler(payload);
    }
  }

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static const String alertChannelId = 'khutati_timer_alerts';
  static const String alertChannelName = 'تنبيهات الجلسات';

  /// Mirrors the persisted timer preference so [showCompletion] can never fire
  /// on a channel the user switched off.
  static bool _timerEnabled = true;

  /// Called once from `main()` before the first frame.
  static bool _tzReady = false;

  static void _ensureTimezone() {
    if (_tzReady) return;
    tz_data.initializeTimeZones();
    _tzReady = true;
  }

  /// Replaces every scheduled reminder with [reminders]. Cancels the whole
  /// reminder id range first, so plan switches, edits and toggle changes can
  /// never leave duplicates or stale alarms behind. Exact alarms are used
  /// when Android grants them, inexact otherwise — a reminder a few minutes
  /// late beats no reminder at all.
  static Future<void> rescheduleReminders(
    List<PlannedReminder> reminders,
  ) async {
    _ensureTimezone();
    try {
      final List<PendingNotificationRequest> pending =
          await _plugin.pendingNotificationRequests();
      for (final PendingNotificationRequest request in pending) {
        if (request.id >= ReminderIds.idBase &&
            request.id < ReminderIds.idBase + ReminderIds.idRange) {
          await _plugin.cancel(request.id);
        }
      }
      final bool exact =
          await _android?.canScheduleExactNotifications() ?? false;
      // Channels must exist with their final importance before scheduling;
      // recreating is a no-op when they already do.
      for (final KhutatiNotificationChannel channel
          in reminders.map((PlannedReminder r) => r.channel).toSet()) {
        await _android?.createNotificationChannel(channel.platformChannel);
      }
      for (final PlannedReminder reminder in reminders) {
        // One rejected alarm must never abort the rest of the set.
        try {
          await _scheduleOne(reminder, exact: exact);
        } catch (_) {
          if (exact) {
            try {
              await _scheduleOne(reminder, exact: false);
            } catch (_) {}
          }
        }
      }
    } catch (_) {
      // Permission denied / OEM restriction: scheduling retries on the next
      // app open, plan change or resume.
    }
  }

  static Future<void> _scheduleOne(
    PlannedReminder reminder, {
    required bool exact,
  }) {
    return _plugin.zonedSchedule(
      reminder.id,
      reminder.title,
      reminder.body,
      // Preserve the device-local instant; the plan's clock times are
      // wall-clock in the device timezone (Asia/Damascus for the user).
      tz.TZDateTime.from(reminder.when, tz.local),
      NotificationDetails(android: reminder.channel.androidDetails),
      androidScheduleMode: exact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      payload: 'reminder:${reminder.channel.name}',
    );
  }

  static Future<void> init({
    bool tasks = true,
    bool daily = true,
    bool review = true,
    bool timer = true,
  }) async {
    const AndroidInitializationSettings android = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    await _plugin.initialize(
      const InitializationSettings(android: android),
      // A tap on the notification body only opens the app. It must never carry
      // an action: state reconciliation happens in FocusController on resume.
      onDidReceiveNotificationResponse: (NotificationResponse response) =>
          _handleTap(response.payload),
    );
    try {
      final NotificationAppLaunchDetails? launch =
          await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        _handleTap(launch!.notificationResponse?.payload);
      }
    } catch (_) {}
    await applyPreferences(
      tasks: tasks,
      daily: daily,
      review: review,
      timer: timer,
    );
  }

  /// Creates the channels whose toggles are ON and removes the ones that are
  /// OFF. Removing a channel is the only way Android lets an app truly
  /// suppress it; merely not posting a notification would leave the toggle
  /// cosmetic.
  static Future<void> applyPreferences({
    required bool tasks,
    required bool daily,
    required bool review,
    required bool timer,
  }) async {
    await _setEnabled(KhutatiNotificationChannel.tasks, tasks);
    await _setEnabled(KhutatiNotificationChannel.daily, daily);
    await _setEnabled(KhutatiNotificationChannel.review, review);
    await _setEnabled(KhutatiNotificationChannel.timer, timer);
  }

  static Future<void> setEnabled(
    KhutatiNotificationChannel channel,
    bool enabled,
  ) {
    return _setEnabled(channel, enabled);
  }

  static Future<void> _setEnabled(
    KhutatiNotificationChannel channel,
    bool enabled,
  ) async {
    if (channel == KhutatiNotificationChannel.timer) {
      _timerEnabled = enabled;
    }
    final AndroidFlutterLocalNotificationsPlugin? android = _android;
    if (android == null) return;
    try {
      if (enabled) {
        await android.createNotificationChannel(channel.platformChannel);
      } else {
        await _plugin.cancel(channel.notificationId);
        // The timer channel owns two ids (focus and break). The reminder
        // channels own exactly one; cancelling `id + 1` there would silently
        // clear the next channel's notification.
        if (channel == KhutatiNotificationChannel.timer) {
          await _plugin.cancel(channel.notificationId + 1);
        }
        await android.deleteNotificationChannel(channel.id);
      }
    } catch (_) {
      // A denied permission or an OEM restriction must not break Settings.
    }
  }

  /// Android 13+ runtime permission (`POST_NOTIFICATIONS`).
  static Future<bool> requestPermission() async {
    try {
      final bool? granted = await _android?.requestNotificationsPermission();
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> areEnabled() async {
    try {
      final bool? enabled = await _android?.areNotificationsEnabled();
      return enabled ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Fires at 00:00, from the Dart state machine.
  static Future<void> showCompletion({required bool isBreak}) async {
    if (!_timerEnabled) return;
    try {
      await _plugin.show(
        isBreak ? 1002 : 1001,
        isBreak ? 'انتهت الاستراحة' : 'انتهى وقت التركيز',
        isBreak ? 'وقت العودة للدراسة.' : 'أحسنت! أكملت جلسة التركيز.',
        NotificationDetails(
          android: KhutatiNotificationChannel.timer.androidDetails,
        ),
        payload: isBreak ? 'focus:break-done' : 'focus:done',
      );
    } catch (_) {
      // A denied permission must not break the timer.
    }
  }

  static AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
}
