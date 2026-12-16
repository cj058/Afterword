import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'preferences.dart';
import 'app.dart';
import 'screens.dart';
import 'english.dart';

typedef Json = Map<String, dynamic>;
const vault = FlutterSecureStorage();
const accountKey = 'wallhaven.account';

class WallApi {
  static DateTime retryAt = DateTime(2000);
  static Uri search(String query, String sort, String ratio, int page) =>
      Uri.https('wallhaven.cc', '/api/v1/search', {
        'purity': '100',
        'sorting': sort,
        'page': '$page',
        if (query.trim().isNotEmpty) 'q': query.trim(),
        if (ratio.isNotEmpty) 'ratios': ratio,
      });
  static bool valid(Json item) {
    final id = item['id'];
    if (item['purity'] != 'sfw' ||
        id is! String ||
        !RegExp(r'^[a-z0-9]{6}$').hasMatch(id)) {
      return false;
    }
    final path = Uri.tryParse(item['path'] ?? '');
    final thumb = Uri.tryParse(item['thumbs']?['large'] ?? '');
    return path?.originSafe == 'https://w.wallhaven.cc' &&
        thumb?.originSafe == 'https://th.wallhaven.cc' &&
        [
          'jpg',
          'png',
          'jpeg',
        ].any((ext) => path!.path.endsWith('/wallhaven-$id.$ext'));
  }

  static Future<Json> get(Uri uri, [String? key]) async {
    if (uri.originSafe != 'https://wallhaven.cc' ||
        !uri.path.startsWith('/api/v1/')) {
      throw FormatException();
    }
    if (DateTime.now().isBefore(retryAt)) throw '请求频繁，请稍后重试';
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(uri);
      req.followRedirects = false;
      if (key != null) req.headers.set('X-API-Key', key);
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode == 401) throw '密钥无效，请重新绑定';
      if (res.statusCode == 429) {
        retryAt = DateTime.now().add(const Duration(minutes: 1));
        throw '请求频繁，请一分钟后重试';
      }
      if (res.statusCode != 200) throw '服务暂不可用（${res.statusCode}），请重试';
      final data = jsonDecode(
        await utf8.decoder
            .bind(res)
            .join()
            .timeout(const Duration(seconds: 15)),
      ) as Json;
      if (data['data'] == null) throw FormatException();
      return data;
    } finally {
      client.close(force: true);
    }
  }
}

extension on Uri {
  String get originSafe =>
      scheme == 'https' && userInfo.isEmpty && port == 443 ? origin : '';
}

String message(Object e) => e is String ? e : '连接失败，请检查网络后重试，或查看已下载的壁纸。';
Future<Directory> folder() async =>
    Directory('${(await getApplicationSupportDirectory()).path}/wallhaven')
        .create(recursive: true);
String filename(Json item) => Uri.parse(item['path']).pathSegments.last;

class WallGallery extends StatefulWidget {
  const WallGallery({super.key});
  @override
  State<WallGallery> createState() => _GalleryState();
}

class _GalleryState extends State<WallGallery> {
  final query = TextEditingController();
  String sort = 'hot', ratio = '', error = '', mode = '发现', term = '';
  int page = 0, last = 1, serial = 0;
  bool busy = false;
  List<Json> items = [];
  String? collection;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  Future<void> load({bool more = false}) async {
    if (more && busy) return;
    final token = ++serial;
    final next = more ? page + 1 : 1;
    setState(() {
      busy = true;
      error = '';
      if (!more) {
        items = [];
        page = 0;
        last = 1;
      }
    });
    try {
      List<Json> result = [];
      int count = 1;
      if (mode == '已下载') {
        final dir = await folder();
        await for (final f in dir.list()) {
          if (!f.path.endsWith('.json')) continue;
          try {
            final item = jsonDecode(await File(f.path).readAsString()) as Json;
            if (WallApi.valid(item) &&
                File('${dir.path}/${filename(item)}').existsSync()) {
              item['local'] = '${dir.path}/${filename(item)}';
              result.add(item);
            }
          } catch (_) {}
        }
      } else {
        String? key;
        Uri uri = WallApi.search(term, sort, ratio, next);
        if (mode == '收藏') {
          final value = await vault.read(key: accountKey);
          if (value == null) throw '连接我的 Wallhaven 后即可查看收藏';
          final account = jsonDecode(value);
          key = account['key'];
          uri = Uri.https(
            'wallhaven.cc',
            collection == null
                ? '/api/v1/collections'
                : '/api/v1/collections/${account["user"]}/$collection',
            {'page': '$next', 'purity': '100'},
          );
        }
        final data = await WallApi.get(uri, key);
        result = (data['data'] as List).cast<Json>();
        if (mode != '收藏' || collection != null) {
          result = result.where(WallApi.valid).toList();
        }
        count = data['meta']?['last_page'] ?? 1;
      }
      if (mounted && token == serial) {
        setState(() {
          items.addAll(result);
          page = next;
          last = count;
        });
      }
    } catch (e) {
      if (mounted && token == serial) setState(() => error = message(e));
    } finally {
      if (mounted && token == serial) setState(() => busy = false);
    }
  }

  Future<void> account() async {
    final user = TextEditingController(), secret = TextEditingController();
    String feedback = '';
    bool checking = false;
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('连接我的 Wallhaven'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: () => launchUrl(
                    Uri.parse('https://wallhaven.cc/settings/account'),
                    mode: LaunchMode.externalApplication,
                  ),
                  child: const Text('打开官网获取 API Key ↗'),
                ),
                TextField(
                  controller: user,
                  decoration: const InputDecoration(labelText: 'Wallhaven 用户名'),
                ),
                TextField(
                  controller: secret,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'API Key'),
                ),
                const Text('仅用于读取收藏，密钥保存在本机安全存储中。'),
                Text(feedback),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: checking ? null : () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: checking
                  ? null
                  : () async {
                      await vault.delete(key: accountKey);
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    },
              child: const Text('解绑'),
            ),
            FilledButton(
              onPressed: checking
                  ? null
                  : () async {
                      final name = user.text.trim(), key = secret.text.trim();
                      if (!RegExp(r'^[\w.-]+$').hasMatch(name) ||
                          name.startsWith('.') ||
                          key.isEmpty) {
                        update(() => feedback = '请填写用户名和密钥');
                        return;
                      }
                      update(() => checking = true);
                      try {
                        await WallApi.get(
                          Uri.https('wallhaven.cc', '/api/v1/settings'),
                          key,
                        );
                        if (!ctx.mounted) return;
                        await vault.write(
                          key: accountKey,
                          value: jsonEncode({'user': name, 'key': key}),
                        );
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } catch (e) {
                        if (ctx.mounted) {
                          update(() {
                            checking = false;
                            feedback = message(e);
                          });
                        }
                      }
                    },
              child: Text(checking ? '验证中…' : '验证并绑定'),
            ),
          ],
        ),
      ),
    );
    secret.clear();
    if (changed == true && mounted) {
      mode = '收藏';
      collection = null;
      load();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Wallhaven'),
      actions: [
        IconButton(
          onPressed: account,
          tooltip: '连接我的 Wallhaven',
          icon: const Icon(Icons.person_outline),
        ),
      ],
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final name in ['发现', '收藏', '已下载'])
                ChoiceChip(
                  label: Text(name),
                  selected: mode == name,
                  onSelected: (_) {
                    mode = name;
                    collection = null;
                    load();
                  },
                ),
            ],
          ),
          if (mode == '发现') ...[
            const SizedBox(height: 12),
            TextField(
              controller: query,
              textInputAction: TextInputAction.search,
              onSubmitted: (v) {
                term = v;
                load();
              },
              decoration: InputDecoration(
                hintText: '搜索壁纸，如 forest',
                suffixIcon: IconButton(
                  tooltip: '搜索',
                  icon: const Icon(Icons.search),
                  onPressed: () {
                    term = query.text;
                    load();
                  },
                ),
              ),
            ),
            Row(
              children: [
                DropdownButton(
                  value: sort,
                  items: const [
                    DropdownMenuItem(value: 'hot', child: Text('热门')),
                    DropdownMenuItem(value: 'date_added', child: Text('最新')),
                  ],
                  onChanged: (v) {
                    sort = v!;
                    load();
                  },
                ),
                const Spacer(),
                DropdownButton(
                  value: ratio,
                  items: const [
                    DropdownMenuItem(value: '', child: Text('全部比例')),
                    DropdownMenuItem(value: 'portrait', child: Text('竖屏')),
                    DropdownMenuItem(value: '16x9', child: Text('横屏 16∶9')),
                    DropdownMenuItem(value: '9x16', child: Text('竖屏 9∶16')),
                  ],
                  onChanged: (v) {
                    ratio = v!;
                    load();
                  },
                ),
              ],
            ),
          ],
          if (mode == '收藏')
            TextButton(
              onPressed: collection == null
                  ? account
                  : () {
                      collection = null;
                      load();
                    },
              child: Text(collection == null ? '连接我的 Wallhaven' : '返回收藏夹'),
            ),
          if (mode == '收藏' && collection == null)
            for (final item in items)
              ListTile(
                title: Text(item['label']),
                trailing: Text('${item["count"]}'),
                onTap: () {
                  collection = '${item["id"]}';
                  load();
                },
              )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: .84,
              ),
              itemCount: items.length,
              itemBuilder: (context, i) {
                final item = items[i];
                return ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: GestureDetector(
                    onTap: () async {
                      final deleted = await Navigator.push<bool>(
                        context,
                        MaterialPageRoute(builder: (_) => WallDetail(item)),
                      );
                      if (mounted && deleted == true) load();
                    },
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        thumbnail(item),
                        Align(
                          alignment: Alignment.bottomLeft,
                          child: Container(
                            color: Colors.black54,
                            padding: const EdgeInsets.all(6),
                            child: Text(
                              item['resolution'],
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          if (busy)
            const LinearProgressIndicator()
          else if (error.isNotEmpty) ...[
            Text(error),
            TextButton(
              onPressed: () => load(more: page > 0),
              child: const Text('重试'),
            ),
          ] else if (page < last)
            TextButton(
              onPressed: () => load(more: true),
              child: const Text('加载更多'),
            )
          else if (items.isEmpty)
            const Text('这里还没有壁纸'),
        ],
      ),
    ),
  );
}

Widget thumbnail(Json item) => item['local'] != null
    ? Image.file(
        File(item['local']),
        cacheWidth: 500,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
      )
    : Image.network(
        item['thumbs']['large'],
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const Center(child: Text('缩略图加载失败')),
      );

class WallDetail extends ConsumerStatefulWidget {
  const WallDetail(this.item, {super.key});
  final Json item;
  @override
  ConsumerState<WallDetail> createState() => _DetailState();
}

class _DetailState extends ConsumerState<WallDetail> {
  HttpClient? client;
  double progress = 0;
  String status = '';
  late String? local = widget.item['local'];
  @override
  void dispose() {
    client?.close(force: true);
    super.dispose();
  }

  Future<void> download() async {
    if (client != null) return;
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    setState(() {
      client = http;
      progress = 0;
      status = '';
    });
    File? temp;
    try {
      final item = widget.item;
      final target = File('${(await folder()).path}/${filename(item)}');
      if (!await target.exists()) {
        final req = await http.getUrl(Uri.parse(item['path']));
        req.followRedirects = false;
        final res = await req.close().timeout(const Duration(seconds: 18));
        if (res.statusCode != 200) throw '下载失败，请重试';
        temp = File('${target.path}.part');
        final sink = temp.openWrite();
        int bytes = 0;
        try {
          await for (final chunk in res.timeout(const Duration(seconds: 20))) {
            bytes += chunk.length;
            if (bytes > 32000000) throw '图片超过 32 MB，请换一张';
            sink.add(chunk);
            if (mounted) {
              setState(
                () =>
                    progress = (bytes / (item['file_size'] as int)).clamp(0, 1),
              );
            }
          }
        } finally {
          await sink.close();
        }
        if (bytes != item['file_size']) throw '图片不完整，请重试';
        final codec = await ui.instantiateImageCodec(
          await temp.readAsBytes(),
          targetWidth: 480,
        );
        final frame = await codec.getNextFrame();
        frame.image.dispose();
        codec.dispose();
        if (!mounted || client == null) return;
        await temp.rename(target.path);
        temp = null;
      }
      await File('${target.path}.json').writeAsString(jsonEncode(item));
      if (mounted) setState(() => local = target.path);
    } catch (_) {
      if (mounted) {
        setState(() => status = client == null ? '已取消下载' : '下载失败，请检查网络后重试');
      }
    } finally {
      http.close(force: true);
      if (temp != null && await temp.exists()) await temp.delete();
      if (mounted) setState(() => client = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return Scaffold(
      appBar: AppBar(title: const Text('壁纸详情')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(22),
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                height: 310,
                child: local == null
                    ? thumbnail(item)
                    : Image.file(
                        File(local!),
                        cacheWidth: 900,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.broken_image),
                      ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
              '${item["resolution"]}  ·  ${(item["file_size"] / 1048576).toStringAsFixed(1)} MB',
            ),
            TextButton(
              onPressed: () => launchUrl(
                Uri.https('wallhaven.cc', '/w/${item["id"]}'),
                mode: LaunchMode.externalApplication,
              ),
              child: Text('Wallhaven  #${item["id"]} ↗'),
            ),
            if (status.isNotEmpty) Text(status),
            if (client != null) ...[
              LinearProgressIndicator(value: progress),
              TextButton(
                onPressed: () {
                  client?.close(force: true);
                  client = null;
                },
                child: const Text('取消下载'),
              ),
            ] else if (local == null)
              FilledButton(onPressed: download, child: const Text('下载到本机'))
            else ...[
              FilledButton(
                onPressed: () async {
                  final yes = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => Dialog.fullscreen(
                      child: DefaultTabController(
                        length: 2,
                        child: Scaffold(
                          appBar: AppBar(
                            title: const Text('预览壁纸'),
                            bottom: const TabBar(
                              tabs: [
                                Tab(text: '今日'),
                                Tab(text: '听读'),
                              ],
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text('应用'),
                              ),
                            ],
                          ),
                          body: WallpaperSurface(
                            preview: local,
                            child: TabBarView(
                              children: [
                                const IgnorePointer(child: TodayScreen()),
                                Consumer(
                                  builder: (context, ref, _) => ref
                                      .watch(lessonProvider)
                                      .when(
                                        data: (lesson) => ListView(
                                          padding: const EdgeInsets.all(24),
                                          children: [
                                            Text(
                                              lesson.title,
                                              style: const TextStyle(
                                                fontFamily: 'SourceSerif4',
                                                fontSize: 38,
                                              ),
                                            ),
                                            for (final s
                                                in lesson.sentences) ...[
                                              const SizedBox(height: 24),
                                              Text(
                                                s.en,
                                                style: const TextStyle(
                                                  fontFamily: 'SourceSerif4',
                                                  fontSize: 23,
                                                ),
                                              ),
                                              Text(
                                                s.zh,
                                                style: const TextStyle(
                                                  fontSize: 16,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        loading: () => const Center(
                                          child: CircularProgressIndicator(),
                                        ),
                                        error: (_, _) => const Text('课文未能加载'),
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                  if (yes == true && mounted) {
                    await ref
                        .read(repositoryProvider)
                        .setSetting('wallpaper', local!);
                    if (!mounted) return;
                    ref.invalidate(wallpaperProvider);
                    setState(() => status = '已应用壁纸');
                  }
                },
                child: const Text('预览并用作 App 壁纸'),
              ),
              TextButton(
                onPressed: () async {
                  try {
                    await Gal.putImage(local!);
                    if (mounted) setState(() => status = '已保存到相册');
                  } catch (_) {
                    if (mounted) setState(() => status = '未能保存，请检查相册权限');
                  }
                },
                child: const Text('保存到相册'),
              ),
              TextButton(
                onPressed: () async {
                  if (await ref.read(repositoryProvider).setting('wallpaper') ==
                      local) {
                    if (mounted) setState(() => status = '正在使用，请先更换壁纸');
                    return;
                  }
                  if (!context.mounted) return;
                  final yes = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('删除本机下载的壁纸？'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('取消'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('删除'),
                        ),
                      ],
                    ),
                  );
                  if (yes == true && context.mounted) {
                    await guarded(context, () async {
                      await File(local!).delete();
                      await File('$local.json').delete();
                      if (context.mounted) Navigator.pop(context, true);
                    });
                  }
                },
                child: const Text('删除下载'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
