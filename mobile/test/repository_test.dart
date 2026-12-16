import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:afterword/database.dart';
import 'package:afterword/domain.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 11, 29, 20);
  late AppDatabase db;
  late LocalRepository repo;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = LocalRepository(db, clock: () => now);
  });
  tearDown(() => db.close());
  Future<PlanItem> reading() async {
    await repo.createPlan(
      title: '读《自卑与超越》',
      kind: TaskKind.reading,
      week: now,
      date: now,
      book: '自卑与超越',
    );
    return (await repo.week(now)).plans.last;
  }

  Activity activity(
    PlanItem task, {
    String id = 'event-1',
    DateTime? date,
    int minutes = 10,
    int page = 38,
  }) => Activity(
    id: id,
    occurrenceId: task.id,
    kind: task.kind,
    title: task.title,
    occurredAt: date ?? now,
    minutes: minutes,
    endPage: page,
  );

  test('reading progress, linked completion and outbox commit together; retry counts once', () async {
    final task = await reading();
    await repo.saveActivity(activity(task));
    await repo.saveActivity(activity(task));
    final week = await repo.week(now);
    expect(week.plans.single.status, 'completed');
    expect(week.activities.length, 1);
    expect(week.minutes(TaskKind.reading), 10);
    expect(await repo.lastPage('自卑与超越'), 38);
    expect(
      (await repo.rows("SELECT * FROM outbox WHERE entity='activity'")).length,
      1,
    );
  });
  test('same type on same day completes only the linked occurrence', () async {
    final first = await reading();
    await reading();
    await repo.saveActivity(activity(first));
    final week = await repo.week(now);
    expect(week.plans.where((p) => p.status == 'completed').length, 1);
    expect(week.plans.where((p) => p.pending).length, 1);
  });
  test('partial activity stays pending; correcting record changes total without adding activity', () async {
    final task = await reading();
    await repo.saveActivity(activity(task), finish: false);
    expect((await repo.plan(task.id))!.pending, true);
    await repo.saveActivity(
      activity(task, minutes: 7, page: 35),
      correction: true,
      finish: false,
    );
    final week = await repo.week(now);
    expect(week.activities.length, 1);
    expect(week.minutes(TaskKind.reading), 7);
    expect(await repo.lastPage('自卑与超越'), 35);
  });
  test(
    'moving Saturday to Sunday does not recreate Saturday or alter next week',
    () async {
      final saturday = DateTime(2026, 11, 28);
      await repo.createPlan(
        title: '跑步',
        kind: TaskKind.exercise,
        week: saturday,
        date: saturday,
        repeatDays: [6],
        target: 30,
      );
      final task = (await repo.week(saturday)).plans.single;
      await repo.reschedule(task.id, now);
      await repo.ensureWeek(saturday);
      expect((await repo.week(now)).plans.single.date, day(now));
      expect(
        (await repo.week(DateTime(2026, 12, 5))).plans.single.date,
        DateTime(2026, 12, 5),
      );
      await repo.setStatus(task.id, 'skipped');
      await repo.ensureWeek(saturday);
      expect((await repo.week(now)).plans.single.status, 'skipped');
    },
  );
  test(
    'cross-week moves and undated plans retain stable occurrence identity',
    () async {
      await repo.createPlan(title: '想做的事', kind: TaskKind.general, week: now);
      final task = (await repo.week(now)).plans.single;
      expect(task.date, null);
      await repo.reschedule(task.id, DateTime(2026, 12, 1));
      expect((await repo.week(now)).plans, isEmpty);
      expect((await repo.week(DateTime(2026, 12, 1))).plans.single.id, task.id);
    },
  );
  test(
    'summary uses actual activity date even when plan belongs to another week',
    () async {
      final task = await reading();
      await repo.saveActivity(activity(task, date: DateTime(2026, 12, 1)));
      expect((await repo.week(now)).activities, isEmpty);
      expect(
        (await repo.week(DateTime(2026, 12, 1))).minutes(TaskKind.reading),
        10,
      );
    },
  );
  test('foreign-key failure rolls back activity, status and outbox', () async {
    await expectLater(
      repo.saveActivity(
        Activity(
          id: 'bad',
          occurrenceId: 'missing',
          kind: TaskKind.reading,
          title: '无效关联',
          occurredAt: now,
          minutes: 5,
        ),
      ),
      throwsA(anything),
    );
    expect(await repo.rows('SELECT * FROM activities'), isEmpty);
    expect(await repo.rows('SELECT * FROM outbox'), isEmpty);
  });
  test(
    'word and review event are idempotent; answer schedules next review',
    () async {
      await repo.saveWord('expect', '预料', 's8');
      await repo.saveWord('expect', '预料', 's8');
      expect((await repo.words()).length, 1);
      final card = (await repo.words()).single;
      final due = await repo.review('review-1', card, 2);
      expect(await repo.review('review-1', card, 2), due);
      expect(await repo.words(dueOnly: true), isEmpty);
      expect((await repo.rows('SELECT * FROM reviews')).length, 1);
    },
  );
  test('rewind preserves furthest position while allowing current position to move back', () async {
    await repo.savePosition('article', 9000);
    await repo.savePosition('article', 1000);
    expect(await repo.position('article'), 1000);
    expect(
      (await repo.rows('SELECT * FROM progress')).single['furthest_ms'],
      9000,
    );
  });
  test(
    'database reopened from disk preserves offline plan, pages and settings',
    () async {
      final dir = await Directory.systemTemp.createTemp('afterword-test-');
      final file = File('${dir.path}/app.sqlite');
      await db.close();
      final first = db = AppDatabase(NativeDatabase(file));
      final repository = LocalRepository(first, clock: () => now);
      await repository.createPlan(
        title: '纸书阅读',
        kind: TaskKind.reading,
        week: now,
        date: now,
        book: '纸书',
      );
      final task = (await repository.week(now)).plans.single;
      await repository.saveActivity(activity(task));
      await repository.setSetting('theme', 'night');
      await first.close();
      final second = db = AppDatabase(NativeDatabase(file));
      final reopened = LocalRepository(second);
      expect((await reopened.week(now)).activities.single.endPage, 38);
      expect(await reopened.setting('theme'), 'night');
      await second.close();
      await dir.delete(recursive: true);
    },
  );
  test('bundled lesson timestamps fit the final PCM and glossary sounds are real WAVs', () {
    final json = jsonDecode(
      File('assets/lesson/lesson.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final lesson = Lesson(json),
        bytes = File('assets/lesson/after-the-show.wav').readAsBytesSync();
    final view = bytes.buffer.asByteData();
    final byteRate = view.getUint32(28, Endian.little);
    final duration = ((bytes.length - 44) / byteRate * 1000).round();
    expect(lesson.sentences.length, 12);
    var previous = 0;
    for (final sentence in lesson.sentences) {
      expect(sentence.start, greaterThanOrEqualTo(previous));
      expect(sentence.end, greaterThan(sentence.start));
      previous = sentence.end;
    }
    expect(lesson.durationMs, duration);
    for (final word in ['expect', 'seat', 'song']) {
      expect(File('assets/lesson/$word.wav').lengthSync(), greaterThan(1000));
    }
  });
}
