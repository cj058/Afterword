package cn.afterword.afterword

// 保持旧版 v1 文件结构，升级安装不重建表。
internal val schema =
    listOf(
        """CREATE TABLE templates (id TEXT PRIMARY KEY, title TEXT NOT NULL,
      kind TEXT NOT NULL, book TEXT NOT NULL, exercise TEXT NOT NULL,
      target INTEGER NOT NULL CHECK(target > 0), start_date TEXT NOT NULL,
      repeat_days TEXT NOT NULL, time TEXT, version INTEGER NOT NULL DEFAULT 1)""",
        """CREATE TABLE occurrences (id TEXT PRIMARY KEY, template_id TEXT NOT NULL REFERENCES templates(id),
      original_date TEXT NOT NULL, date TEXT, week TEXT NOT NULL, title TEXT NOT NULL,
      kind TEXT NOT NULL, book TEXT NOT NULL, exercise TEXT NOT NULL,
      target INTEGER NOT NULL, time TEXT, status TEXT NOT NULL DEFAULT 'pending',
      focus INTEGER NOT NULL DEFAULT 0, version INTEGER NOT NULL DEFAULT 1,
      UNIQUE(template_id, original_date))""",
        """CREATE TABLE activities (id TEXT PRIMARY KEY, occurrence_id TEXT REFERENCES occurrences(id),
      kind TEXT NOT NULL, title TEXT NOT NULL, occurred_at TEXT NOT NULL,
      minutes INTEGER NOT NULL CHECK(minutes >= 0), start_page INTEGER, end_page INTEGER,
      distance REAL, note TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1)""",
        """CREATE TABLE outbox (id TEXT PRIMARY KEY, entity TEXT NOT NULL, entity_id TEXT NOT NULL,
      payload TEXT NOT NULL, created_at TEXT NOT NULL)""",
        """CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)""",
        """CREATE TABLE words (word TEXT PRIMARY KEY, meaning TEXT NOT NULL,
      sentence_id TEXT NOT NULL, due TEXT NOT NULL, interval_days INTEGER NOT NULL DEFAULT 0)""",
        """CREATE TABLE reviews (id TEXT PRIMARY KEY, word TEXT NOT NULL REFERENCES words(word),
      rating INTEGER NOT NULL, reviewed_at TEXT NOT NULL, next_due TEXT NOT NULL,
      scheduler TEXT NOT NULL DEFAULT 'afterword-interval-v1')""",
        """CREATE TABLE progress (article_id TEXT PRIMARY KEY, position_ms INTEGER NOT NULL,
      furthest_ms INTEGER NOT NULL, updated_at TEXT NOT NULL)""",
        """CREATE INDEX occurrence_week ON occurrences(week, date)""",
        """CREATE INDEX activity_date ON activities(occurred_at)""",
    )
