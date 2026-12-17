import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'database.dart';
import 'domain.dart';

typedef Json = Map<String, dynamic>;

class CloudError implements Exception {
  const CloudError(this.message, [this.status]);
  final int? status;
  final String message;
  @override
  String toString() => message;
}

class CloudClient {
  CloudClient(this.origin) {
    // 正式构建只允许 HTTPS。调试时可把设备回环地址转发到 SSH 隧道。
    if (origin.host.isEmpty ||
        origin.userInfo.isNotEmpty ||
        origin.hasQuery ||
        origin.hasFragment ||
        (origin.scheme != 'https' &&
            !(kDebugMode &&
                origin.scheme == 'http' &&
                origin.host == '127.0.0.1'))) {
      throw const CloudError('请配置 HTTPS 服务地址。');
    }
  }
  final Uri origin;
  final _http = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  String? _token;
  String? _owner;

  void close() {
    _token = null;
    _owner = null;
    _http.close(force: true);
  }

  Future<dynamic> request(String path, [Object? body, String? invite]) async {
    final req = await _http.openUrl(
      body == null ? 'GET' : 'POST',
      origin.resolve('/api/$path'),
    );
    req.followRedirects = false;
    // 邀请码只交给注册网关，不能随登录或数据同步请求发送。
    if (path == 'auth/register' && invite != null && invite.isNotEmpty) {
      req.headers.set('X-Afterword-Invite', invite);
    }
    if (_token != null) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
    }
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
    }
    final response = await req.close().timeout(const Duration(seconds: 20));
    final raw = await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw CloudError(switch (response.statusCode) {
        401 => '登录失败或已过期，请检查账号和密码。',
        403 => '请检查注册邀请码。',
        409 => '账号已存在或有并发写入，请检查后重试。',
        422 => '服务端无法应用这条记录，已保留本地数据。',
        429 => '操作太频繁，请稍后重试。',
        _ => '请求失败（${response.statusCode}），本地数据仍保留。',
      }, response.statusCode);
    }
    return jsonDecode(raw);
  }

  Future<Json> login(
    String name,
    String password, {
    bool register = false,
    String? invite,
    String? deviceKey,
    String? pairCode,
  }) async {
    _owner = null;
    _token = null;
    final data = {
      'name': name,
      'password': password,
      'deviceKey': ?deviceKey,
      'pairCode': ?pairCode,
    };
    if (register) await request('auth/register', data, invite?.trim());
    final result = await request('auth/login', data);
    _token = result['accessToken'] as String;
    final profile = await request('me') as Json;
    _owner = '${origin.origin}/${profile['id']}';
    return profile;
  }
}

class CloudSync {
  CloudSync(this.repo, this.client);
  final LocalRepository repo;
  final CloudClient client;

  // 服务端的改期、跳过和编辑共用 occurrence 版本，不能直接使用 SQLite 的本地版本。
  String _version(String entity, String id) =>
      'sync-version:${entity == 'reschedule' || entity == 'status' ? 'occurrence' : entity}:$id';

  Future<int> _known(String key) async =>
      int.parse(await repo.setting(key) ?? '0');

  Future<int> run(String owner) async {
    // 只允许当前认证过的服务与账号读取或提交本机队列。
    if (client._owner != owner) throw const CloudError('账号已变化，请重新登录。');
    await repo.db.transaction(() async {
      final bound = await repo.setting('sync-owner');
      if (bound != null && bound != owner) {
        throw const CloudError('本机数据已绑定其他账号或服务器，已停止同步。');
      }
      await repo.setSetting('sync-owner', owner);
    });
    await repo.queueProgress();
    var count = 0;
    // 按本地提交顺序发送，父记录确认后才上传子记录。任何失败都保留未确认的队列。
    final entries = await repo.rows('SELECT * FROM outbox ORDER BY rowid');
    for (final entry in entries) {
      final id = entry['entity_id'] as String;
      final type = entry['entity'] as String;
      final key = _version(type, id);
      final payload = jsonDecode(entry['payload'] as String) as Json;
      for (final date in ['occurredAt', 'reviewedAt']) {
        if (payload[date] != null) {
          payload[date] = DateTime.parse(payload[date])
              .toUtc()
              .toIso8601String();
        }
      }
      final result = await client.request('sync/push', [
        {
          'id': entry['id'],
          'entity': type,
          'entityId': id,
          'baseVersion': await _known(key),
          'payload': payload,
        },
      ]);
      final receipt = (result as List).single as Json;
      if (receipt['id'] != entry['id'] ||
          !['accepted', 'duplicate'].contains(receipt['status'])) {
        throw CloudError('同步冲突（$type）。本地修改已保留，未覆盖云端。');
      }
      await repo.db.transaction(() async {
        await repo.setSetting(key, receipt['version'].toString());
        await repo.db.customStatement('DELETE FROM outbox WHERE id=?', [
          entry['id'],
        ]);
      });
      count++;
    }
    while (true) {
      final cursor = await _known('sync-cursor');
      final page =
          await client.request('sync/pull?cursor=$cursor&limit=50') as Json;
      await repo.db.transaction(() async {
        // 回放与推进游标原子提交。同步期间若用户又修改了数据，优先保护新编辑。
        if ((await repo.rows(
          "SELECT 1 FROM outbox UNION ALL SELECT 1 FROM settings WHERE key LIKE 'progress-dirty:%' AND value='1' LIMIT 1",
        )).isNotEmpty) {
          throw const CloudError('本机又有新记录，请再同步一次。');
        }
        for (final row in (page['items'] as List).cast<Json>()) {
          final type = row['entity'] as String;
          final id = row['entityId'] as String;
          final key = _version(type, id);
          final version = row['version'] as int;
          // 自己上传的事件已在本机执行，不重复累计活动与复习次数。
          if (version <= await _known(key)) continue;
          await replay(type, id, row['payload'] as Json);
          await repo.setSetting(key, version.toString());
          count++;
        }
        await repo.setSetting('sync-cursor', page['nextCursor'].toString());
      });
      if (page['hasMore'] != true) return count;
    }
  }

  Future<void> replay(String type, String id, Json x) async {
    final at = x['reviewedAt'];
    final local = LocalRepository(
      repo.db,
      replaying: true,
      clock: at == null ? repo.clock : () => DateTime.parse(at).toLocal(),
    );
    DateTime? date(String key) =>
        x[key] == null ? null : DateTime.parse(x[key]);
    final task = type == 'activity' ? x['occurrenceId'] : id;
    if (task != null &&
        ['activity', 'occurrence', 'reschedule', 'status'].contains(type)) {
      final original = DateTime.tryParse((task as String).split(':').last);
      if (original != null) await local.ensureWeek(original);
      if ((await local.rows('SELECT 1 FROM occurrences WHERE id=?', [
        task,
      ])).isEmpty) {
        throw const CloudError('找不到关联任务，已暂停同步。');
      }
    }
    switch (type) {
      case 'plan':
        await local.createPlan(
          remoteId: id,
          title: x['title'],
          kind: TaskKind.values.byName(x['kind']),
          week: date('week')!,
          date: date('date'),
          target: x['target'],
          book: x['book'] ?? '',
          exercise: x['exercise'] ?? '',
          time: x['time'],
          repeatDays: (x['repeatDays'] as List? ?? []).cast<int>(),
        );
      case 'occurrence':
        await local.editOccurrence(id, x['title'], x['target']);
      case 'status':
        await local.setStatus(id, x['status']);
      case 'reschedule':
        await local.reschedule(id, date('date'), week: date('week'));
      case 'activity':
        await local.saveActivity(
          Activity(
            id: id,
            occurrenceId: x['occurrenceId'],
            title: x['title'],
            kind: TaskKind.values.byName(x['kind']),
            occurredAt: date('occurredAt')!.toLocal(),
            minutes: x['minutes'],
            startPage: x['startPage'],
            endPage: x['endPage'],
            distance: (x['distance'] as num?)?.toDouble(),
            note: x['note'] ?? '',
          ),
          finish: x['finish'] ?? false,
          correction: true,
        );
      case 'word':
        await local.saveWord(id, x['meaning'] ?? '', x['sentenceId']);
        await local.db.customStatement(
          'UPDATE words SET meaning=?,sentence_id=? WHERE word=?',
          [x['meaning'] ?? '', x['sentenceId'], id],
        );
      case 'review':
        final row = (await local.rows('SELECT * FROM words WHERE word=?', [
          x['word'],
        ])).single;
        await local.review(id, WordCard.fromRow(row), x['rating']);
      case 'progress':
        await local.savePosition(
          id,
          x['positionMs'],
          furthest: x['furthestMs'],
        );
      default:
        throw const CloudError('存在新版本记录，请升级客户端。');
    }
  }
}
