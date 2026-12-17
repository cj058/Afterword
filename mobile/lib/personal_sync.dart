import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'cloud.dart';
import 'cloud_controls.dart';

final personalProvider = NotifierProvider<PersonalSync, String>(
  PersonalSync.new,
);

class PersonalSync extends Notifier<String> {
  static const vault = FlutterSecureStorage();
  bool busy = false;
  bool bound = false;

  @override
  String build() => '未绑定，记录保存在本机';

  Future<void> run({String? code}) async {
    if (busy || accountsEnabled || cloudOrigin.isEmpty) return;
    busy = true;
    CloudClient? client;
    try {
      final origin = Uri.parse(cloudOrigin);
      final slot = 'afterword-device:${origin.origin}';
      var secret = await vault.read(key: slot);
      if (secret == null && code == null) return;
      if (secret == null) {
        final random = Random.secure();
        secret = List.generate(
          32,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        // 先安全落盘再消费绑定码。即使首次响应丢失，下次也能用同一密钥恢复。
        await vault.write(key: slot, value: secret);
      }
      if (!ref.mounted) return;
      state = '正在同步…';
      client = CloudClient(origin);
      final user = await client.login(
        'admin',
        '',
        deviceKey: secret,
        pairCode: code,
      );
      if (!ref.mounted) return;
      bound = true;
      final repo = ref.read(repositoryProvider);
      final n = await CloudSync(
        repo,
        client,
      ).run('${origin.origin}/${user['id']}');
      if (!ref.mounted) return;
      if (n > 0) {
        ref.invalidate(weekProvider);
        ref.invalidate(wordsProvider);
        await ref.read(remindersProvider).reconcile().catchError((Object _) {});
      }
      if (ref.mounted) {
        state = '已同步 · ${DateTime.now().toString().substring(0, 16)}';
      }
    } on CloudError catch (e) {
      if (!ref.mounted) return;
      if (e.status == 401) {
        bound = false;
        state = '请检查设备绑定码或重新授权';
      } else {
        state = e.message;
      }
    } catch (_) {
      if (ref.mounted) state = '暂未同步，本机记录已保留，稍后自动重试';
    } finally {
      client?.close();
      busy = false;
    }
  }
}

class PersonalControls extends ConsumerStatefulWidget {
  const PersonalControls({super.key});
  @override
  ConsumerState<PersonalControls> createState() => _PersonalControlsState();
}

class _PersonalControlsState extends ConsumerState<PersonalControls> {
  final code = TextEditingController();
  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(personalProvider);
    final sync = ref.read(personalProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('个人云同步 · admin'),
        Text(status),
        if (!sync.bound) ...[
          const Text('首次绑定后，本机记录会与个人云端双向同步。'),
          TextField(
            controller: code,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: const InputDecoration(labelText: '一次性设备绑定码'),
          ),
        ],
        FilledButton(
          onPressed: sync.busy
              ? null
              : () {
                  final value = code.text.trim();
                  code.clear();
                  sync.run(code: sync.bound || value.isEmpty ? null : value);
                },
          child: Text(sync.bound ? '立即同步' : '绑定并同步'),
        ),
      ],
    );
  }
}
