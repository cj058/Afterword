import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'cloud.dart';

const cloudOrigin = String.fromEnvironment('AFTERWORD_API');
// 个人版即使配置了服务器地址也不展示账号入口，避免构建脚本意外启用登录。
const accountsEnabled = bool.fromEnvironment('AFTERWORD_ACCOUNTS');

class CloudControls extends ConsumerStatefulWidget {
  const CloudControls({super.key});
  @override
  ConsumerState<CloudControls> createState() => _CloudControlsState();
}

class _CloudControlsState extends ConsumerState<CloudControls> {
  final name = TextEditingController();
  final password = TextEditingController();
  final invite = TextEditingController();
  bool busy = false;
  bool register = false;
  String feedback = '';

  @override
  void dispose() {
    password.dispose();
    invite.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> sync() async {
    if (busy) return;
    setState(() {
      busy = true;
      feedback = '正在连接…';
    });
    CloudClient? client;
    try {
      final repo = ref.read(repositoryProvider);
      final service = CloudClient(Uri.parse(cloudOrigin));
      client = service;
      final user = await service.login(
        name.text.trim(),
        password.text,
        register: register,
        invite: invite.text,
      );
      if (!mounted) return;
      password.clear();
      setState(() => register = false);
      final owner = '${service.origin.origin}/${user['id']}';
      final bound = await repo.setting('sync-owner');
      if (!mounted) return;
      if (bound == null) {
        final confirm = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('绑定本机记录？'),
            content: Text(
              '将本机计划、活动、单词和学习进度与 ${user['name']} 双向同步。绑定后不能直接切换其他账号。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('绑定并同步'),
              ),
            ],
          ),
        );
        if (confirm != true) {
          feedback = '已取消，未上传记录。';
          return;
        }
      }
      if (!mounted) return;
      setState(() => feedback = '正在同步…');
      final total = await CloudSync(repo, service).run(owner);
      feedback = total == 0 ? '已是最新。' : '同步完成，共处理 $total 条记录。';
    } on CloudError catch (error) {
      feedback = error.message;
    } catch (_) {
      feedback = '同步中断，本地记录仍保留。请检查连接后重试。';
    } finally {
      client?.close();
      if (mounted) {
        password.clear();
        invite.clear();
        refresh(ref);
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (cloudOrigin.isEmpty) return const Text('当前使用本机存储，未配置云服务。');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('手动同步至 $cloudOrigin'),
        TextField(
          controller: name,
          enabled: !busy,
          decoration: const InputDecoration(labelText: '账号'),
        ),
        TextField(
          controller: password,
          enabled: !busy,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          decoration: const InputDecoration(labelText: '密码'),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: register,
          onChanged: busy ? null : (v) => setState(() => register = v ?? false),
          title: const Text('创建新账号'),
          subtitle: register
              ? const Text('账号使用 3–48 位英文字母、数字或 _.-，密码 12–128 位。')
              : null,
        ),
        if (register)
          TextField(
            controller: invite,
            enabled: !busy,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: '注册邀请码'),
          ),
        FilledButton(
          onPressed: busy ? null : sync,
          child: Text(register ? '注册并同步' : '登录并同步'),
        ),
        if (feedback.isNotEmpty) Text(feedback),
      ],
    );
  }
}
