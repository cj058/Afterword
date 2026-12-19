import 'dart:io';
import 'dart:ui' as ui;

import 'package:afterword/app.dart';
import 'package:afterword/cloud_controls.dart';
import 'package:afterword/database.dart';
import 'package:afterword/domain.dart';
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final now = DateTime(2026, 11, 29, 20);
  late AppDatabase db;
  late LocalRepository repo;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = LocalRepository(db, clock: () => now);
  });
  Directory? temporary;
  tearDown(() async {
    await db.close();
    temporary?.deleteSync(recursive: true);
    temporary = null;
  });
  Future<void> mount(WidgetTester tester, {double textScale = 1}) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [repositoryProvider.overrideWithValue(repo)],
        child: const AfterwordApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('个人版偏好页不展示账号或邀请码入口', (tester) async {
    await mount(tester);
    await tester.tap(find.byTooltip('偏好与外观'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -1500));
    await tester.pumpAndSettle();
    expect(find.textContaining('计划、活动与学习进度保存在本机'), findsOneWidget);
    expect(find.byType(CloudControls), findsNothing);
    if (cloudOrigin.isNotEmpty) {
      expect(find.text('个人云同步 · admin'), findsOneWidget);
    }
    expect(find.text('登录并同步'), findsNothing);
    expect(find.text('创建新账号'), findsNothing);
    expect(find.text('注册邀请码'), findsNothing);
  }, skip: accountsEnabled);

  testWidgets(
    'saved wallpaper appears on Today and settings, reset clears both',
    (tester) async {
      await repo.setSetting(
        'wallpaper',
        File('android/app/src/main/res/mipmap-hdpi/ic_launcher.png')
            .absolute
            .path,
      );
      await repo.setSetting('wallpaperVisibility', '0.65');
      await mount(tester);
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.byTooltip('偏好与外观'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('壁纸可见度 65%'), findsOneWidget);
      await tester.ensureVisible(find.text('恢复纯色背景'));
      await tester.tap(find.text('恢复纯色背景'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
    },
  );

  testWidgets(
    'create a reading plan, log page and minutes, then see weekly record',
    (tester) async {
      // 用独立文件验证关闭重开后仍能读到页码，避免内存缓存掩盖问题。
      await db.close();
      temporary = Directory.systemTemp.createTempSync('afterword-reading-');
      final file = File('${temporary!.path}/reading.sqlite');
      db = AppDatabase(NativeDatabase(file));
      repo = LocalRepository(db, clock: () => now);
      await mount(tester);
      await tester.tap(find.text('安排一件事'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, '想做什么'), '读书');
      await tester.enterText(find.widgetWithText(TextFormField, '书名'), '自卑与超越');
      await tester.ensureVisible(find.text('放进我的计划'));
      await tester.tap(find.text('放进我的计划'));
      await tester.pumpAndSettle();
      expect(find.text('继续阅读'), findsOneWidget);
      expect(find.textContaining('10 分钟'), findsWidgets);
      await tester.tap(find.text('继续阅读'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, '读到第几页'), '38');
      await tester.enterText(find.widgetWithText(TextFormField, '实际分钟'), '10');
      await tester.ensureVisible(find.text('保存这次记录'));
      await tester.tap(find.text('保存这次记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('记录'));
      await tester.pumpAndSettle();
      expect(find.text('读书'), findsOneWidget);
      expect(find.textContaining('读到第 38 页'), findsOneWidget);
      await tester.tap(find.text('今日'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('已完成与跳过 · 1'));
      await tester.pumpAndSettle();
      expect(find.textContaining('· 已完成'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await db.close();
      db = AppDatabase(NativeDatabase(file));
      repo = LocalRepository(db, clock: () => now);
      await mount(tester);
      await tester.tap(find.text('记录'));
      await tester.pumpAndSettle();
      expect(find.textContaining('读到第 38 页'), findsOneWidget);
      expect((await repo.week(now)).minutes(TaskKind.reading), 10);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('窄屏长标题仍可直接操作首项', (tester) async {
    await repo.createPlan(
      title: '读书和整理笔记' * 10,
      kind: TaskKind.reading,
      date: now,
      week: now,
    );
    await mount(tester);
    tester.view.physicalSize = const Size(320, 568);
    await tester.pumpAndSettle();
    expect(find.text('继续阅读').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('three screens fit a 390px phone with large text', (
    tester,
  ) async {
    await repo.createPlan(
      title: '读《自卑与超越》',
      kind: TaskKind.reading,
      date: now,
      week: now,
    );
    await mount(tester);
    for (final label in ['计划', '记录', '今日']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final label in ['计划', '记录', '今日']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
  testWidgets('render the three main screens for visual inspection', (
    tester,
  ) async {
    final icons = File(
      '../.tools/flutter/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
    );
    if (icons.existsSync()) {
      final loader = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
      await loader.load();
    }
    final serif = FontLoader('SourceSerif4')
      ..addFont(rootBundle.load('assets/fonts/SourceSerif4.ttf'));
    await serif.load();
    // Optional font is used only for local QA. It is never copied into the app.
    final font = File('C:/Windows/Fonts/msyh.ttc');
    if (font.existsSync()) {
      for (final family in ['Roboto']) {
        final loader = FontLoader(family)
          ..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync())));
        await loader.load();
      }
    }
    await repo.createPlan(
      title: '读《自卑与超越》',
      kind: TaskKind.reading,
      date: now,
      week: now,
      time: '20:30',
      book: '自卑与超越',
    );
    await repo.createPlan(
      title: '晚饭后散步',
      kind: TaskKind.exercise,
      date: now,
      week: now,
      target: 15,
      time: '21:00',
    );
    await repo.createPlan(
      title: '听一句 · 约 1 分钟',
      kind: TaskKind.english,
      date: now,
      week: now,
      target: 1,
    );
    await repo.saveActivity(
      Activity(
        id: 'past',
        kind: TaskKind.reading,
        title: '读《自卑与超越》',
        occurredAt: now.subtract(const Duration(days: 1)),
        minutes: 12,
        endPage: 36,
      ),
    );
    await mount(tester);
    for (final entry in [('today', '今日'), ('plan', '计划'), ('records', '记录')]) {
      await tester.tap(find.text(entry.$2));
      await tester.pumpAndSettle();
      final boundary = tester.firstRenderObject<RenderRepaintBoundary>(
        find.byType(RepaintBoundary).first,
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('../artifacts/screenshots/${entry.$1}.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });
      expect(tester.takeException(), isNull);
    }
  });
}
