import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'screens.dart';
import 'wallhaven.dart';

final wallpaperProvider = FutureProvider(
  (ref) => ref.watch(repositoryProvider).setting('wallpaper'),
);

final wallpaperVisibilityProvider = FutureProvider<double>((ref) async {
  final raw = await ref
      .watch(repositoryProvider)
      .setting('wallpaperVisibility');
  return (double.tryParse(raw ?? '') ?? .5).clamp(.15, .85).toDouble();
});

class WallpaperDraft extends Notifier<double?> {
  @override
  double? build() => null;
  void change(double value) => state = value;
}

final wallpaperDraft = NotifierProvider<WallpaperDraft, double?>(
  WallpaperDraft.new,
);

class WallpaperSurface extends ConsumerWidget {
  const WallpaperSurface({super.key, required this.child, this.preview});
  final Widget child;
  final String? preview;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = preview ?? ref.watch(wallpaperProvider).asData?.value;
    if (path == null || path.isEmpty || !File(path).existsSync()) return child;
    final visibility =
        ref.watch(wallpaperDraft) ??
        ref.watch(wallpaperVisibilityProvider).asData?.value ??
        .5;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.file(
          File(path),
          fit: BoxFit.cover,
          cacheWidth: 1080,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
        ColoredBox(
          color: Theme.of(context).colorScheme.surface
              .withValues(alpha: 1 - visibility),
        ),
        child,
      ],
    );
  }
}

class ReminderControls extends ConsumerStatefulWidget {
  const ReminderControls({super.key});
  @override
  ConsumerState<ReminderControls> createState() => _ReminderControlsState();
}

class _ReminderControlsState extends ConsumerState<ReminderControls> {
  bool enabled = false, daily = false, denied = false, busy = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = ref.read(repositoryProvider);
    final first = await repo.setting('reminders'),
        second = await repo.setting('daily-listening');
    if (mounted) {
      setState(() {
        enabled = first == 'true';
        daily = second == 'true';
      });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SectionTitle('提醒'),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('计划的本地提醒'),
        subtitle: const Text('为指定了时间的安排提醒；22:00—08:00 免打扰。'),
        value: enabled,
        onChanged: busy
            ? null
            : (value) async {
                setState(() => busy = true);
                await guarded(context, () async {
                  final service = ref.read(remindersProvider);
                  final allowed = !value || await service.requestPermission();
                  if (!mounted) return;
                  if (!allowed) {
                    setState(() => denied = true);
                    return;
                  }
                  await ref
                      .read(repositoryProvider)
                      .setSetting('reminders', '$value');
                  await service.reconcile();
                  if (mounted) {
                    setState(() {
                      enabled = value;
                      denied = false;
                    });
                  }
                });
                if (mounted) setState(() => busy = false);
              },
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('每日听一小段'),
        subtitle: const Text('20:30 · 当天已学或已有英语提醒时不再打扰。'),
        value: daily,
        onChanged: !enabled || busy
            ? null
            : (value) async {
                await guarded(context, () async {
                  await ref
                      .read(repositoryProvider)
                      .setSetting('daily-listening', '$value');
                  await ref.read(remindersProvider).reconcile();
                  if (mounted) setState(() => daily = value);
                });
              },
      ),
      if (denied) ...[
        const Text('系统通知尚未获准。仍然可以照常计划与学习。'),
        if (Platform.isAndroid)
          TextButton(
            onPressed: () =>
                const MethodChannel('afterword/system')
                    .invokeMethod<void>('notificationSettings'),
            child: const Text('打开系统设置'),
          ),
      ],
      const SizedBox(height: 8),
      const Text(
        '提醒遵循系统的送达策略，可能稍有延后。远程到期复习提醒尚未接入。',
        style: TextStyle(fontSize: 12),
      ),
    ],
  );
}

class WallpaperControls extends ConsumerStatefulWidget {
  const WallpaperControls({super.key});
  @override
  ConsumerState<WallpaperControls> createState() => _WallpaperControlsState();
}

class _WallpaperControlsState extends ConsumerState<WallpaperControls> {
  bool busy = false;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SectionTitle('壁纸'),
      if (ref.watch(wallpaperProvider).asData?.value case final String path
          when path.isNotEmpty)
        Consumer(
          builder: (context, ref, _) {
            final visibility =
                ref.watch(wallpaperDraft) ??
                ref.watch(wallpaperVisibilityProvider).asData?.value ??
                .5;
            return Column(
              children: [
                Text('壁纸可见度 ${(visibility * 100).round()}%'),
                Slider(
                  value: visibility,
                  min: .15,
                  max: .85,
                  divisions: 14,
                  onChanged: ref.read(wallpaperDraft.notifier).change,
                  onChangeEnd: (value) async {
                    await ref
                        .read(repositoryProvider)
                        .setSetting('wallpaperVisibility', value.toString());
                  },
                ),
              ],
            );
          },
        ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.landscape_outlined),
        title: const Text('Wallhaven'),
        subtitle: const Text('在线图库 · 我的收藏 · 已下载'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const WallGallery()),
        ),
      ),
      const Text('选一张自己的照片，先看看它在今日页上的样子。'),
      const SizedBox(height: 16),
      OutlinedButton.icon(
        icon: const Icon(Icons.photo_library_outlined),
        label: Text(busy ? '正在准备…' : '从相册选择'),
        onPressed: busy
            ? null
            : () async {
                setState(() => busy = true);
                String? candidate;
                await guarded(context, () async {
                  final image = await ImagePicker().pickImage(
                    source: ImageSource.gallery,
                    maxWidth: 1600,
                    maxHeight: 2400,
                    imageQuality: 82,
                  );
                  if (image == null) return;
                  final bytes = await image.readAsBytes();
                  final codec = await ui.instantiateImageCodec(
                    bytes,
                    targetWidth: 600,
                  );
                  final frame = await codec.getNextFrame();
                  frame.image.dispose();
                  codec.dispose();
                  final dir = await getApplicationSupportDirectory();
                  candidate =
                      '${dir.path}/wallpaper-${DateTime.now().microsecondsSinceEpoch}.jpg';
                  await File(candidate!).writeAsBytes(bytes);
                  if (!context.mounted) return;
                  final accepted = await showDialog<bool>(
                    context: context,
                    builder: (context) => Dialog.fullscreen(
                      child: Scaffold(
                        appBar: AppBar(
                          title: const Text('预览今日页'),
                          leading: IconButton(
                            tooltip: '取消',
                            onPressed: () => Navigator.pop(context, false),
                            icon: const Icon(Icons.close),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: const Text('应用'),
                            ),
                          ],
                        ),
                        body: WallpaperSurface(
                          preview: candidate,
                          child: const IgnorePointer(child: TodayScreen()),
                        ),
                      ),
                    ),
                  );
                  if (accepted == true) {
                    await ref
                        .read(repositoryProvider)
                        .setSetting('wallpaper', candidate!);
                    ref.invalidate(wallpaperProvider);
                    candidate = null;
                    if (context.mounted) {
                      ScaffoldMessenger.of(context)
                          .showSnackBar(const SnackBar(content: Text('已应用壁纸')));
                    }
                  }
                });
                if (candidate != null) {
                  final file = File(candidate!);
                  if (await file.exists()) await file.delete();
                }
                if (mounted) setState(() => busy = false);
              },
      ),
      TextButton(
        onPressed: () async {
          await ref.read(repositoryProvider).setSetting('wallpaper', '');
          ref.invalidate(wallpaperProvider);
        },
        child: const Text('恢复纯色背景'),
      ),
    ],
  );
}
