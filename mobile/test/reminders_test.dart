import 'package:afterword/database.dart';
import 'package:afterword/domain.dart';
import 'package:afterword/services.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:timezone/timezone.dart' as tz;

class NotificationsRecorder implements FlutterLocalNotificationsPlugin {
  final scheduled = <int, ({DateTime date, String? payload})>{};
  @override
  Future<List<PendingNotificationRequest>>
  pendingNotificationRequests() async => scheduled.keys
      .map((id) => PendingNotificationRequest(id, '', '', ''))
      .toList();
  @override
  Future<void> cancel({required int id, String? tag}) async {
    scheduled.remove(id);
  }

  @override
  Future<void> zonedSchedule({
    required int id,
    required tz.TZDateTime scheduledDate,
    required NotificationDetails notificationDetails,
    required AndroidScheduleMode androidScheduleMode,
    String? title,
    String? body,
    String? payload,
    DateTimeComponents? matchDateTimeComponents,
  }) async {
    scheduled[id] = (date: scheduledDate, payload: payload);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;
  late AppDatabase db;
  late LocalRepository repo;
  late ReminderService service;
  late NotificationsRecorder recorder;
  setUp(() async {
    zones.initializeTimeZones();
    // 测试时钟和模拟手机使用同一时区，避免 UTC 构建机把当晚提醒判为已过期。
    now = tz.TZDateTime(tz.getLocation('Asia/Shanghai'), 2026, 11, 29, 19);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_timezone'),
          (_) async => 'Asia/Shanghai',
        );
    db = AppDatabase(NativeDatabase.memory());
    repo = LocalRepository(db, clock: () => now);
    recorder = NotificationsRecorder();
    service = ReminderService(repo, notifications: recorder)
      ..initialized = true;
    await repo.setSetting('reminders', 'true');
  });
  tearDown(() async {
    await db.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_timezone'),
          null,
        );
  });
  test(
    'same-slot English plan and daily listening create only one reminder',
    () async {
      await repo.createPlan(
        title: '听一句',
        kind: TaskKind.english,
        week: now,
        date: now,
        time: '20:30',
        target: 1,
      );
      await repo.setSetting('daily-listening', 'true');
      await service.reconcile();
      expect(recorder.scheduled.length, 7);
      expect(
        recorder.scheduled.values
            .where((n) => dateKey(n.date) == dateKey(now))
            .length,
        1,
      );
    },
  );
  test('moving a plan retains notification identity and reassigns date; skipping cancels it', () async {
    await repo.createPlan(
      title: '跑步',
      kind: TaskKind.exercise,
      week: now,
      date: now,
      time: '20:30',
    );
    final task = (await repo.week(now)).plans.single;
    await service.reconcile();
    final id = recorder.scheduled.keys.single;
    await repo.reschedule(task.id, DateTime(2026, 11, 30));
    await service.reconcile();
    expect(recorder.scheduled.keys.single, id);
    expect(dateKey(recorder.scheduled[id]!.date), '2026-11-30');
    expect(
      recorder.scheduled[id]!.payload,
      contains(Uri.encodeComponent(task.id)),
    );
    await repo.setStatus(task.id, 'skipped');
    await service.reconcile();
    expect(recorder.scheduled, isEmpty);
  });
  test(
    'quiet hours and disabling reminders produce no scheduled deliveries',
    () async {
      await repo.createPlan(
        title: '夜读',
        kind: TaskKind.reading,
        week: now,
        date: now,
        time: '23:00',
      );
      await service.reconcile();
      expect(recorder.scheduled, isEmpty);
      await repo.createPlan(
        title: '散步',
        kind: TaskKind.exercise,
        week: now,
        date: now,
        time: '20:00',
      );
      await service.reconcile();
      expect(recorder.scheduled.length, 1);
      await repo.setSetting('reminders', 'false');
      await service.reconcile();
      expect(recorder.scheduled, isEmpty);
    },
  );
  test('recording English today cancels only today daily listening', () async {
    await repo.setSetting('daily-listening', 'true');
    await service.reconcile();
    expect(recorder.scheduled.length, 7);
    await repo.saveActivity(
      Activity(
        id: 'listen',
        kind: TaskKind.english,
        title: 'After the Show',
        occurredAt: now,
        minutes: 1,
      ),
    );
    await service.reconcile();
    expect(recorder.scheduled.length, 6);
    expect(
      recorder.scheduled.values.where((n) => dateKey(n.date) == dateKey(now)),
      isEmpty,
    );
  });
}
