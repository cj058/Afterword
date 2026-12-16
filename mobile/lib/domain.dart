import 'dart:convert';

DateTime day(DateTime value) => DateTime(value.year, value.month, value.day);
DateTime monday(DateTime value) =>
    day(value).subtract(Duration(days: value.weekday - 1));
String dateKey(DateTime value) =>
    '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
String shortDate(DateTime value) => '${value.month}月${value.day}日';
const weekdays = ['一', '二', '三', '四', '五', '六', '日'];

enum TaskKind {
  reading('阅读', '从两页开始'),
  exercise('锻炼', '散步五分钟也很好'),
  english('英语', '听一句 · 约 1 分钟'),
  general('其他', '留一点时间给自己');

  const TaskKind(this.label, this.hint);
  final String label;
  final String hint;
}

class PlanItem {
  const PlanItem({
    required this.id,
    required this.templateId,
    required this.title,
    required this.kind,
    required this.week,
    required this.status,
    required this.target,
    this.date,
    this.time,
    this.book = '',
    this.exercise = '',
    this.focus = false,
  });
  final String id, templateId, title, week, status, book, exercise;
  final TaskKind kind;
  final DateTime? date;
  final String? time;
  final int target;
  final bool focus;
  bool get pending => status == 'pending';
  factory PlanItem.fromRow(Map<String, dynamic> row) => PlanItem(
    id: row['id'] as String,
    templateId: row['template_id'] as String,
    title: row['title'] as String,
    kind: TaskKind.values.byName(row['kind'] as String),
    week: row['week'] as String,
    status: row['status'] as String,
    target: row['target'] as int,
    date: row['date'] == null ? null : DateTime.parse(row['date'] as String),
    time: row['time'] as String?,
    book: row['book'] as String,
    exercise: row['exercise'] as String,
    focus: row['focus'] == 1,
  );
}

class Activity {
  const Activity({
    required this.id,
    required this.kind,
    required this.title,
    required this.occurredAt,
    required this.minutes,
    this.occurrenceId,
    this.startPage,
    this.endPage,
    this.distance,
    this.note = '',
  });
  final String id, title, note;
  final String? occurrenceId;
  final TaskKind kind;
  final DateTime occurredAt;
  final int minutes;
  final int? startPage, endPage;
  final double? distance;
  String get detail => [
    if (endPage != null) '读到第 $endPage 页',
    if (minutes > 0) '$minutes 分钟',
    if (distance != null) '$distance 公里',
    if (kind == TaskKind.general) '已完成',
    if (note.isNotEmpty) note,
  ].join(' · ');
  factory Activity.fromRow(Map<String, dynamic> row) => Activity(
    id: row['id'] as String,
    occurrenceId: row['occurrence_id'] as String?,
    kind: TaskKind.values.byName(row['kind'] as String),
    title: row['title'] as String,
    occurredAt: DateTime.parse(row['occurred_at'] as String),
    minutes: row['minutes'] as int,
    startPage: row['start_page'] as int?,
    endPage: row['end_page'] as int?,
    distance: (row['distance'] as num?)?.toDouble(),
    note: row['note'] as String,
  );
}

class WeekSnapshot {
  const WeekSnapshot(this.plans, this.activities);
  final List<PlanItem> plans;
  final List<Activity> activities;
  int minutes(TaskKind kind) =>
      activities.where((a) => a.kind == kind).fold(0, (n, a) => n + a.minutes);
}

class WordCard {
  const WordCard({
    required this.word,
    required this.meaning,
    required this.sentenceId,
    required this.due,
    this.interval = 0,
  });
  final String word, meaning, sentenceId;
  final DateTime due;
  final int interval;
  factory WordCard.fromRow(Map<String, dynamic> row) => WordCard(
    word: row['word'] as String,
    meaning: row['meaning'] as String,
    sentenceId: row['sentence_id'] as String,
    due: DateTime.parse(row['due'] as String),
    interval: row['interval_days'] as int,
  );
}

class Lesson {
  Lesson(Map<String, dynamic> json)
    : id = json['id'] as String,
      title = json['title'] as String,
      translation = json['translation'] as String,
      audio = json['audio'] as String,
      sentences = (json['sentences'] as List)
          .map((s) => Sentence(s as Map<String, dynamic>))
          .toList();
  final String id, title, translation, audio;
  final List<Sentence> sentences;
  static Lesson decode(String source) =>
      Lesson(jsonDecode(source) as Map<String, dynamic>);
  int get durationMs => sentences.last.end;
}

class Sentence {
  Sentence(Map<String, dynamic> json)
    : id = json['id'] as String,
      en = json['en'] as String,
      zh = json['zh'] as String,
      start = json['start'] as int,
      end = json['end'] as int;
  final String id, en, zh;
  final int start, end;
}
