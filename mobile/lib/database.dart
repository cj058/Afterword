import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'domain.dart';

// Explicit SQL keeps the storage contract readable and avoids generated source.
class AppDatabase extends GeneratedDatabase {
  AppDatabase(super.executor);
  @override
  int get schemaVersion => 1;
  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      for (final sql in _schema) {
        await customStatement(sql);
      }
    },
    beforeOpen: (_) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  static const _schema = [
    '''CREATE TABLE templates (id TEXT PRIMARY KEY, title TEXT NOT NULL,
      kind TEXT NOT NULL, book TEXT NOT NULL, exercise TEXT NOT NULL,
      target INTEGER NOT NULL CHECK(target > 0), start_date TEXT NOT NULL,
      repeat_days TEXT NOT NULL, time TEXT, version INTEGER NOT NULL DEFAULT 1)''',
    '''CREATE TABLE occurrences (id TEXT PRIMARY KEY, template_id TEXT NOT NULL REFERENCES templates(id),
      original_date TEXT NOT NULL, date TEXT, week TEXT NOT NULL, title TEXT NOT NULL,
      kind TEXT NOT NULL, book TEXT NOT NULL, exercise TEXT NOT NULL,
      target INTEGER NOT NULL, time TEXT, status TEXT NOT NULL DEFAULT 'pending',
      focus INTEGER NOT NULL DEFAULT 0, version INTEGER NOT NULL DEFAULT 1,
      UNIQUE(template_id, original_date))''',
    '''CREATE TABLE activities (id TEXT PRIMARY KEY, occurrence_id TEXT REFERENCES occurrences(id),
      kind TEXT NOT NULL, title TEXT NOT NULL, occurred_at TEXT NOT NULL,
      minutes INTEGER NOT NULL CHECK(minutes >= 0), start_page INTEGER, end_page INTEGER,
      distance REAL, note TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1)''',
    '''CREATE TABLE outbox (id TEXT PRIMARY KEY, entity TEXT NOT NULL, entity_id TEXT NOT NULL,
      payload TEXT NOT NULL, created_at TEXT NOT NULL)''',
    'CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    '''CREATE TABLE words (word TEXT PRIMARY KEY, meaning TEXT NOT NULL,
      sentence_id TEXT NOT NULL, due TEXT NOT NULL, interval_days INTEGER NOT NULL DEFAULT 0)''',
    '''CREATE TABLE reviews (id TEXT PRIMARY KEY, word TEXT NOT NULL REFERENCES words(word),
      rating INTEGER NOT NULL, reviewed_at TEXT NOT NULL, next_due TEXT NOT NULL,
      scheduler TEXT NOT NULL DEFAULT 'afterword-interval-v1')''',
    '''CREATE TABLE progress (article_id TEXT PRIMARY KEY, position_ms INTEGER NOT NULL,
      furthest_ms INTEGER NOT NULL, updated_at TEXT NOT NULL)''',
    'CREATE INDEX occurrence_week ON occurrences(week, date)',
    'CREATE INDEX activity_date ON activities(occurred_at)',
  ];
}

class LocalRepository {
  LocalRepository(this.db, {DateTime Function()? clock, this.replaying = false})
    : clock = clock ?? DateTime.now;
  final AppDatabase db;
  // 回放使用单独的仓库实例，不能用全局开关，否则可能吞掉同时发生的本地编辑。
  final bool replaying;
  final DateTime Function() clock;
  static const uuid = Uuid();
  Future<List<Map<String, dynamic>>> rows(
    String sql, [
    List<Object> args = const [],
  ]) async =>
      (await db
              .customSelect(
                sql,
                variables: args.map((a) => Variable(a)).toList(),
              )
              .get())
          .map((r) => r.data)
          .toList();
  // 必须在业务写入的同一事务里调用。重试沿用这条记录的 UUID，服务端才能去重。
  Future<void> _outbox(
    String entity,
    String id,
    Map<String, Object?> payload,
  ) async {
    if (replaying) return;
    await db.customStatement('INSERT INTO outbox VALUES (?, ?, ?, ?, ?)', [
      uuid.v4(),
      entity,
      id,
      jsonEncode(payload),
      clock().toIso8601String(),
    ]);
  }

  Future<String> createPlan({
    String? remoteId,
    required String title,
    required TaskKind kind,
    required DateTime week,
    DateTime? date,
    int target = 10,
    String book = '',
    String exercise = '散步',
    String? time,
    List<int> repeatDays = const [],
  }) async {
    if (title.trim().isEmpty ||
        target <= 0 ||
        repeatDays.any((d) => d < 1 || d > 7)) {
      throw ArgumentError('请填写任务名称和有效目标');
    }
    final id = remoteId ?? uuid.v4();
    final start = date ?? monday(week);
    await db.transaction(() async {
      await db.customStatement(
        'INSERT INTO templates(id,title,kind,book,exercise,target,start_date,repeat_days,time) VALUES(?,?,?,?,?,?,?,?,?)',
        [
          id,
          title.trim(),
          kind.name,
          book.trim(),
          exercise,
          target,
          dateKey(start),
          jsonEncode(repeatDays),
          time,
        ],
      );
      if (repeatDays.isEmpty) {
        await _insertOccurrence(
          id,
          date == null ? 'unscheduled' : dateKey(date),
          date,
          monday(week),
        );
      } else {
        await ensureWeek(week);
      }
      await _outbox('plan', id, {
        'title': title.trim(),
        'kind': kind.name,
        'date': date == null ? null : dateKey(date),
        'week': dateKey(monday(week)),
        'repeatDays': repeatDays,
        'target': target,
        'book': book,
        'exercise': exercise,
        'time': time,
      });
    });
    return id;
  }

  Future<void> _insertOccurrence(
    String template,
    String original,
    DateTime? date,
    DateTime week,
  ) async {
    await db.customStatement(
      '''INSERT OR IGNORE INTO occurrences
      (id,template_id,original_date,date,week,title,kind,book,exercise,target,time)
      SELECT ?,id,?,?,?,title,kind,book,exercise,target,time FROM templates WHERE id=?''',
      [
        '$template:$original',
        original,
        date == null ? null : dateKey(date),
        dateKey(week),
        template,
      ],
    );
  }

  // 任务 ID 固定使用模板 ID 和原始日期，改期后再次打开原周也不会生成重复任务。
  Future<void> ensureWeek(DateTime selected) async {
    final week = monday(selected);
    final templates = await rows(
      "SELECT * FROM templates WHERE repeat_days != '[]'",
    );
    for (final t in templates) {
      final days = (jsonDecode(t['repeat_days'] as String) as List).cast<int>();
      for (final weekday in days) {
        final date = week.add(Duration(days: weekday - 1));
        if (dateKey(date).compareTo(t['start_date'] as String) >= 0) {
          await _insertOccurrence(t['id'] as String, dateKey(date), date, week);
        }
      }
    }
  }

  Future<WeekSnapshot> week(DateTime selected) async {
    await ensureWeek(selected);
    final start = monday(selected);
    final plans = await rows(
      "SELECT * FROM occurrences WHERE week = ? ORDER BY focus DESC,date,COALESCE(time,'99:99'),id",
      [dateKey(start)],
    );
    final activities = await rows(
      'SELECT * FROM activities WHERE occurred_at >= ? AND occurred_at < ? ORDER BY occurred_at DESC',
      [dateKey(start), dateKey(start.add(const Duration(days: 7)))],
    );
    return WeekSnapshot(
      plans.map(PlanItem.fromRow).toList(),
      activities.map(Activity.fromRow).toList(),
    );
  }

  Future<PlanItem?> plan(String id) async {
    final result = await rows('SELECT * FROM occurrences WHERE id=?', [id]);
    return result.isEmpty ? null : PlanItem.fromRow(result.single);
  }

  Future<void> reschedule(String id, DateTime? date, {DateTime? week}) async {
    await db.transaction(() async {
      await db.customStatement(
        'UPDATE occurrences SET date=?,week=?,version=version+1 WHERE id=? AND status=?',
        [
          date == null ? null : dateKey(date),
          dateKey(monday(date ?? week ?? clock())),
          id,
          'pending',
        ],
      );
      await _outbox('reschedule', id, {
        'date': date == null ? null : dateKey(date),
        'week': dateKey(monday(date ?? week ?? clock())),
      });
    });
  }

  Future<void> setStatus(String id, String status) async {
    if (!['pending', 'completed', 'skipped'].contains(status)) {
      throw ArgumentError('任务状态无效');
    }
    await db.transaction(() async {
      await db.customStatement(
        'UPDATE occurrences SET status=?,focus=0,version=version+1 WHERE id=?',
        [status, id],
      );
      await _outbox('status', id, {'status': status});
    });
  }

  Future<void> editOccurrence(String id, String title, int target) async {
    if (title.trim().isEmpty || target <= 0) {
      throw ArgumentError('请填写有效目标');
    }
    await db.transaction(() async {
      await db.customStatement(
        'UPDATE occurrences SET title=?,target=?,version=version+1 WHERE id=?',
        [title.trim(), target, id],
      );
      await _outbox('occurrence', id, {
        'title': title.trim(),
        'target': target,
      });
    });
  }

  Future<void> focus(String id) async => db.transaction(() async {
    await db.customStatement('UPDATE occurrences SET focus=0');
    await db.customStatement('UPDATE occurrences SET focus=1 WHERE id=?', [id]);
  });

  Future<void> saveActivity(
    Activity activity, {
    bool finish = true,
    bool correction = false,
  }) async {
    if (activity.minutes < 0 ||
        (activity.endPage != null && activity.endPage! < 0) ||
        (activity.startPage != null &&
            activity.endPage != null &&
            activity.startPage! > activity.endPage!) ||
        (activity.distance != null &&
            (!activity.distance!.isFinite || activity.distance! < 0))) {
      throw ArgumentError('请检查页码、分钟和距离');
    }
    await db.transaction(() async {
      // 普通重试不能重复累计时长或再次完成任务。只有明确更正时才允许覆盖原记录。
      final existing = await rows('SELECT id FROM activities WHERE id=?', [
        activity.id,
      ]);
      if (existing.isNotEmpty && !correction) {
        return;
      }
      await db.customStatement(
        '''INSERT INTO activities
        (id,occurrence_id,kind,title,occurred_at,minutes,start_page,end_page,distance,note)
        VALUES(?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET
        occurred_at=excluded.occurred_at,minutes=excluded.minutes,start_page=excluded.start_page,
        end_page=excluded.end_page,distance=excluded.distance,note=excluded.note,version=activities.version+1''',
        [
          activity.id,
          activity.occurrenceId,
          activity.kind.name,
          activity.title,
          activity.occurredAt.toIso8601String(),
          activity.minutes,
          activity.startPage,
          activity.endPage,
          activity.distance,
          activity.note,
        ],
      );
      if (finish && activity.occurrenceId != null) {
        await db.customStatement(
          "UPDATE occurrences SET status='completed',focus=0,version=version+1 WHERE id=?",
          [activity.occurrenceId],
        );
      }
      await _outbox('activity', activity.id, {
        'occurrenceId': activity.occurrenceId,
        'kind': activity.kind.name,
        'title': activity.title,
        'minutes': activity.minutes,
        'occurredAt': activity.occurredAt.toUtc().toIso8601String(),
        'startPage': activity.startPage,
        'endPage': activity.endPage,
        'distance': activity.distance,
        'note': activity.note,
        'finish': finish,
      });
    });
  }

  Future<int?> lastPage(String book) async {
    final found = await rows(
      '''SELECT a.end_page FROM activities a JOIN occurrences o ON a.occurrence_id=o.id
      WHERE o.book=? AND a.end_page IS NOT NULL ORDER BY a.occurred_at DESC LIMIT 1''',
      [book],
    );
    return found.isEmpty ? null : found.first['end_page'] as int;
  }

  Future<String?> setting(String key) async {
    final result = await rows('SELECT value FROM settings WHERE key=?', [key]);
    return result.isEmpty ? null : result.single['value'] as String;
  }

  Future<void> setSetting(String key, String value) => db.customStatement(
    'INSERT INTO settings VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value',
    [key, value],
  );

  Future<void> saveWord(String word, String meaning, String sentenceId) async {
    await db.transaction(() async {
      if ((await rows('SELECT word FROM words WHERE word=?', [
        word,
      ])).isNotEmpty) {
        return;
      }
      await db.customStatement(
        'INSERT OR IGNORE INTO words(word,meaning,sentence_id,due) VALUES(?,?,?,?)',
        [word, meaning, sentenceId, clock().toIso8601String()],
      );
      await _outbox('word', word, {
        'word': word,
        'meaning': meaning,
        'sentenceId': sentenceId,
      });
    });
  }

  Future<List<WordCard>> words({bool dueOnly = false}) async => (await rows(
    dueOnly
        ? 'SELECT * FROM words WHERE due<=? ORDER BY due LIMIT 3'
        : 'SELECT * FROM words ORDER BY rowid DESC',
    dueOnly ? [clock().toIso8601String()] : [],
  )).map(WordCard.fromRow).toList();
  Future<DateTime> review(String eventId, WordCard card, int rating) async {
    if (rating < 0 || rating > 3) {
      throw ArgumentError('评分无效');
    }
    return db.transaction(() async {
      final old = await rows('SELECT next_due FROM reviews WHERE id=?', [
        eventId,
      ]);
      if (old.isNotEmpty) {
        return DateTime.parse(old.single['next_due'] as String);
      }
      // 与服务端 afterword-interval-v1 保持一致，避免反复倍增导致日期溢出。
      final interval = [
        0,
        1,
        card.interval == 0 ? 3 : card.interval * 2,
        card.interval == 0 ? 7 : card.interval * 3,
      ][rating].clamp(0, 3650).toInt();
      final reviewedAt = clock();
      final due = reviewedAt.add(
        rating == 0 ? const Duration(minutes: 10) : Duration(days: interval),
      );
      await db.customStatement(
        'INSERT INTO reviews(id,word,rating,reviewed_at,next_due) VALUES(?,?,?,?,?)',
        [
          eventId,
          card.word,
          rating,
          reviewedAt.toIso8601String(),
          due.toIso8601String(),
        ],
      );
      await db.customStatement(
        'UPDATE words SET due=?,interval_days=? WHERE word=?',
        [due.toIso8601String(), interval, card.word],
      );
      await _outbox('review', eventId, {
        'word': card.word,
        'rating': rating,
        'scheduler': 'afterword-interval-v1',
        'reviewedAt': reviewedAt.toUtc().toIso8601String(),
      });
      return due;
    });
  }

  Future<int> position(String id) async {
    final found = await rows(
      'SELECT position_ms FROM progress WHERE article_id=?',
      [id],
    );
    return found.isEmpty ? 0 : found.single['position_ms'] as int;
  }

  Future<void> savePosition(String id, int ms, {int? furthest}) =>
      db.transaction(() async {
        await db.customStatement(
          '''INSERT INTO progress VALUES(?,?,?,?)
    ON CONFLICT(article_id) DO UPDATE SET position_ms=excluded.position_ms,
    furthest_ms=MAX(progress.furthest_ms,excluded.furthest_ms),updated_at=excluded.updated_at''',
          [id, ms, furthest ?? ms, clock().toIso8601String()],
        );
        // 播放过程中频繁落盘，只在同步开始时为最新位置生成一个不可变事件。
        if (!replaying) await setSetting('progress-dirty:$id', '1');
      });

  Future<void> queueProgress() => db.transaction(() async {
    final changed = await rows("""SELECT p.* FROM progress p JOIN settings s
      ON s.key='progress-dirty:' || p.article_id WHERE s.value='1'""");
    for (final row in changed) {
      final id = row['article_id'] as String;
      await _outbox('progress', id, {
        'positionMs': row['position_ms'],
        'furthestMs': row['furthest_ms'],
      });
      await setSetting('progress-dirty:$id', '0');
    }
  });
}
