import 'package:afterword/cloud.dart';
import 'package:afterword/database.dart';
import 'package:afterword/domain.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

void main() {
  const endpoint = String.fromEnvironment('TEST_API');
  test('replay is local and progress snapshots are coalesced', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = LocalRepository(db);
    final client = CloudClient(Uri.parse('https://example.invalid'));
    addTearDown(client.close);
    await CloudSync(
      repo,
      client,
    ).replay('word', 'test', {'sentenceId': 's', 'meaning': '测试'});
    expect(await repo.rows('SELECT * FROM outbox'), isEmpty);
    await repo.savePosition('article', 900);
    await repo.savePosition('article', 300);
    await repo.queueProgress();
    await repo.queueProgress();
    expect((await repo.rows('SELECT * FROM outbox')).length, 1);
  });

  test(
    'two Flutter stores share one temporary API and keep conflicts',
    () async {
      final first = LocalRepository(AppDatabase(NativeDatabase.memory()));
      final second = LocalRepository(AppDatabase(NativeDatabase.memory()));
      addTearDown(first.db.close);
      addTearDown(second.db.close);
      final a = CloudClient(Uri.parse(endpoint));
      final b = CloudClient(Uri.parse(endpoint));
      addTearDown(a.close);
      addTearDown(b.close);
      const uuid = Uuid();
      final name = uuid.v4(), password = uuid.v4();
      final user = await a.login(name, password, register: true);
      await b.login(name, password);
      final owner = '${a.origin.origin}/${user['id']}';
      final left = CloudSync(first, a), right = CloudSync(second, b);
      final day = DateTime(2026, 12, 14);
      final id = await first.createPlan(
        title: '阅读',
        kind: TaskKind.reading,
        week: day,
        date: day,
      );
      final task = '$id:2026-12-14';
      await first.saveActivity(
        Activity(
          id: uuid.v4(),
          occurrenceId: task,
          kind: TaskKind.reading,
          title: '阅读',
          occurredAt: day,
          minutes: 12,
        ),
      );
      await first.saveWord('read', '阅读', 's1');
      await first.review(uuid.v4(), (await first.words()).single, 2);
      await first.savePosition('article', 700);
      expect(await left.run(owner), 5);
      expect(await right.run(owner), 5);
      expect((await second.week(day)).activities.single.minutes, 12);
      expect((await second.words()).single.interval, 3);
      expect((await second.words()).single.meaning, '阅读');
      expect(await second.position('article'), 700);
      expect(await right.run(owner), 0);
      await second.setStatus(task, 'pending');
      await right.run(owner);
      await left.run(owner);
      await first.editOccurrence(task, 'A', 5);
      await second.editOccurrence(task, 'B', 6);
      await left.run(owner);
      await expectLater(right.run(owner), throwsA(isA<CloudError>()));
      expect(await second.rows('SELECT * FROM outbox'), hasLength(1));
      await expectLater(right.run('other'), throwsA(isA<CloudError>()));
    },
    skip: endpoint.isEmpty,
  );
}
