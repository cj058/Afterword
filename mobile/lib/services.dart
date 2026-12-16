import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:timezone/timezone.dart' as tz;
import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

import 'database.dart';
import 'domain.dart';

class ReminderService {
  ReminderService(
    this.repository, {
    FlutterLocalNotificationsPlugin? notifications,
  }) : plugin = notifications ?? FlutterLocalNotificationsPlugin();
  final LocalRepository repository;
  final FlutterLocalNotificationsPlugin plugin;
  final route = ValueNotifier<String?>(null);
  bool initialized = false;
  Future<void>? reconciliation;
  bool get supported => Platform.isAndroid || Platform.isIOS;
  Future<void> initialize() async {
    if (!supported) return;
    zones.initializeTimeZones();
    await _timezone();
    await plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/ic_notification'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (response) =>
          route.value = response.payload,
    );
    final launch = await plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) {
      route.value = launch?.notificationResponse?.payload;
    }
    initialized = true;
  }

  Future<void> _timezone() async {
    final info = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(info.identifier));
  }

  Future<bool> requestPermission() async {
    if (!initialized) return false;
    if (Platform.isAndroid) {
      return await plugin
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >()!
              .requestNotificationsPermission() ??
          false;
    }
    return await plugin
            .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin
            >()!
            .requestPermissions(alert: true, badge: true, sound: true) ??
        false;
  }

  Future<bool> get enabled async =>
      await repository.setting('reminders') == 'true';
  Future<void> reconcile() async {
    if (!initialized) return;
    if (reconciliation != null) {
      await reconciliation;
    }
    final work = _reconcile();
    reconciliation = work;
    try {
      await work;
    } finally {
      if (identical(work, reconciliation)) reconciliation = null;
    }
  }

  Future<int> _id(String key) async {
    final old = await repository.setting('notification:$key');
    if (old != null) return int.parse(old);
    final next = int.parse(
      await repository.setting('notification-next') ?? '1000',
    );
    await repository.setSetting('notification:$key', '$next');
    await repository.setSetting('notification-next', '${next + 1}');
    return next;
  }

  Future<void> _reconcile() async {
    await _timezone();
    final pending = await plugin.pendingNotificationRequests();
    for (final entry in pending) {
      await plugin.cancel(id: entry.id);
    }
    if (!await enabled) return;
    final now = repository.clock();
    final dates = <String>{};
    for (var offset = 0; offset < 2; offset++) {
      final week = await repository.week(now.add(Duration(days: offset * 7)));
      for (final task in week.plans) {
        if (!task.pending || task.date == null || task.time == null) continue;
        final time = task.time!.split(':').map(int.parse).toList();
        final date = tz.TZDateTime(
          tz.local,
          task.date!.year,
          task.date!.month,
          task.date!.day,
          time[0],
          time[1],
        );
        // Default quiet hours: 22:00–08:00. Ordinary reminders follow OS delivery policy.
        if (!date.isAfter(tz.TZDateTime.from(now, tz.local)) ||
            date.hour >= 22 ||
            date.hour < 8) {
          continue;
        }
        if (task.kind == TaskKind.english) {
          dates.add('${dateKey(date)} ${task.time}');
        }
        await _schedule(
          await _id(task.id),
          date,
          task.title,
          '留一点时间，做这一件小事。',
          task.kind == TaskKind.english
              ? '/english?task=${Uri.encodeComponent(task.id)}'
              : '/?task=${Uri.encodeComponent(task.id)}',
        );
      }
    }
    if (await repository.setting('daily-listening') != 'true') return;
    for (var i = 0; i < 7; i++) {
      final local = DateTime(now.year, now.month, now.day + i);
      final date = tz.TZDateTime(
        tz.local,
        local.year,
        local.month,
        local.day,
        20,
        30,
      );
      if (!date.isAfter(tz.TZDateTime.from(now, tz.local)) ||
          dates.contains('${dateKey(date)} 20:30')) {
        continue;
      }
      final records = (await repository.week(local)).activities;
      if (records.any(
        (a) =>
            a.kind == TaskKind.english &&
            dateKey(a.occurredAt) == dateKey(local),
      )) {
        continue;
      }
      await _schedule(
        await _id('daily:${dateKey(date)}'),
        date,
        '今晚听一小段？',
        '继续《散场之后》',
        '/english',
      );
    }
  }

  Future<void> _schedule(
    int id,
    tz.TZDateTime date,
    String title,
    String body,
    String payload,
  ) => plugin.zonedSchedule(
    id: id,
    scheduledDate: date,
    title: title,
    body: body,
    payload: payload,
    androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    notificationDetails: const NotificationDetails(
      android: AndroidNotificationDetails(
        'plans',
        '计划提醒',
        channelDescription: '你主动开启的本地计划提醒',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      ),
      iOS: DarwinNotificationDetails(),
    ),
  );
}

// The article owns the media session. Independent word pronunciations can still
// use short-lived players without replacing the article's progress or metadata.
class ArticleMediaHandler extends BaseAudioHandler with SeekHandler {
  ArticleMediaHandler(this.player) {
    subscription = player.playbackEventStream.listen(
      (_) => playbackState.add(
        PlaybackState(
          controls: [
            MediaControl.skipToPrevious,
            player.playing ? MediaControl.pause : MediaControl.play,
            MediaControl.skipToNext,
          ],
          systemActions: const {MediaAction.seek},
          androidCompactActionIndices: const [0, 1, 2],
          processingState: switch (player.processingState) {
            ProcessingState.idle => AudioProcessingState.idle,
            ProcessingState.loading => AudioProcessingState.loading,
            ProcessingState.buffering => AudioProcessingState.buffering,
            ProcessingState.ready => AudioProcessingState.ready,
            ProcessingState.completed => AudioProcessingState.completed,
          },
          playing: player.playing,
          updatePosition: player.position,
          bufferedPosition: player.bufferedPosition,
          speed: player.speed,
        ),
      ),
    );
  }
  final AudioPlayer player;
  late final StreamSubscription<PlaybackEvent> subscription;
  Future<void> Function(int delta)? sentence;
  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> seek(Duration position) => player.seek(position);
  @override
  Future<void> skipToNext() async => sentence?.call(1);
  @override
  Future<void> skipToPrevious() async => sentence?.call(-1);
  @override
  Future<void> stop() async {
    await player.pause();
    await super.stop();
  }
}
