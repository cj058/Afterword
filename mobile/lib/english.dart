import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';

import 'app.dart';
import 'database.dart';
import 'domain.dart';
import 'screens.dart';
import 'preferences.dart';
import 'services.dart';

const glossary = {
  'expect': ('预料；期待', '/ɪkˈspekt/'),
  'seat': ('座位', '/siːt/'),
  'song': ('歌曲', '/sɔːŋ/'),
};
final lessonProvider = FutureProvider(
  (ref) async =>
      Lesson.decode(await rootBundle.loadString('assets/lesson/lesson.json')),
);
final audioProvider = Provider((ref) {
  final controller = LessonAudio(ref.read(repositoryProvider));
  ref.onDispose(controller.dispose);
  return controller;
});

class LessonAudio {
  LessonAudio(this.repository);
  final LocalRepository repository;
  final player = AudioPlayer();
  final current = ValueNotifier(0);
  final played = <int>{};
  final listening = Stopwatch();
  final subscriptions = <StreamSubscription<dynamic>>[];
  Lesson? lesson;
  bool loop = false;
  int? stopAtMs;
  Future<void>? initialization;
  int lastSaved = -1;
  ArticleMediaHandler? media;
  Future<void> load(Lesson value) =>
      initialization ??= _load(value).catchError((Object e) {
        initialization = null;
        throw e;
      });
  Future<void> _load(Lesson value) async {
    lesson = value;
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.speech());
    await player.setAsset(value.audio);
    if (Platform.isAndroid || Platform.isIOS) {
      media ??= await AudioService.init(
        builder: () => ArticleMediaHandler(player),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'cn.afterword.audio',
          androidNotificationChannelName: '英语听读',
          androidNotificationIcon: 'drawable/ic_notification',
        ),
      );
      media!.mediaItem.add(
        MediaItem(
          id: value.id,
          title: value.title,
          album: value.translation,
          duration: Duration(milliseconds: value.durationMs),
        ),
      );
      media!.sentence = (delta) => seek(current.value + delta);
    }
    final position = await repository.position(value.id);
    await player.seek(
      Duration(milliseconds: position.clamp(0, value.durationMs)),
    );
    subscriptions.add(
      player.playingStream.listen((playing) {
        if (playing) {
          listening.start();
        } else {
          listening.stop();
        }
      }),
    );
    subscriptions.add(
      session.becomingNoisyEventStream.listen((_) => player.pause()),
    );
    subscriptions.add(
      player.positionStream.listen((position) {
        final ms = position.inMilliseconds;
        var index = value.sentences.indexWhere(
          (s) => ms >= s.start && ms < s.end,
        );
        if (index < 0) index = value.sentences.length - 1;
        final sentence = value.sentences[index];
        if (player.playing && ms >= sentence.end - 250) played.add(index);
        if (!loop && stopAtMs != null && ms >= stopAtMs! && player.playing) {
          unawaited(player.pause());
        }
        if (loop && current.value != index && player.playing) {
          player.seek(
            Duration(milliseconds: value.sentences[current.value].start),
          );
          return;
        }
        current.value = index;
        if ((ms - lastSaved).abs() >= 2000) {
          lastSaved = ms;
          unawaited(repository.savePosition(value.id, ms));
        }
      }),
    );
    subscriptions.add(
      player.processingStateStream.listen((state) {
        if (state == ProcessingState.completed) {
          played.add(value.sentences.length - 1);
          listening.stop();
          if (loop) {
            unawaited(seek(current.value).then((_) => player.play()));
          }
        }
      }),
    );
  }

  Future<void> seek(int index) async {
    final value = lesson;
    if (value == null) return;
    current.value = index.clamp(0, value.sentences.length - 1);
    await player.seek(
      Duration(milliseconds: value.sentences[current.value].start),
    );
    await persist();
  }

  Future<void> persist() async {
    if (lesson != null) {
      await repository.savePosition(lesson!.id, player.position.inMilliseconds);
    }
  }

  void dispose() {
    unawaited(media?.subscription.cancel() ?? Future<void>.value());
    unawaited(persist());
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
    listening.stop();
    current.dispose();
    unawaited(player.dispose());
  }
}

class EnglishScreen extends ConsumerStatefulWidget {
  const EnglishScreen({super.key, this.occurrenceId});
  final String? occurrenceId;
  @override
  ConsumerState<EnglishScreen> createState() => _EnglishScreenState();
}

class _EnglishScreenState extends ConsumerState<EnglishScreen>
    with WidgetsBindingObserver {
  String subtitles = '双语', query = '';
  int goal = 0;
  bool ready = false, saving = false;
  String? error;
  String eventId = LocalRepository.uuid.v4();
  int baselineMs = 0;
  bool saved = false;
  late final audio = ref.read(audioProvider);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    baselineMs = audio.listening.elapsedMilliseconds;
    audio.played.clear();
    _load();
  }

  Future<void> _load() async {
    try {
      final lesson = await ref.read(lessonProvider.future);
      await audio.load(lesson);
      if (mounted) {
        setState(() {
          ready = true;
          error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => error = '音频暂时未能打开，文字和词卡仍可使用。');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) unawaited(audio.persist());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(audio.persist());
    super.dispose();
  }

  Future<void> toggle() async {
    try {
      if (!ready) await _load();
      if (!ready) return;
      if (audio.player.playing) {
        await audio.player.pause();
      } else {
        if (audio.player.processingState == ProcessingState.completed) {
          await audio.seek(0);
        }
        final lesson = audio.lesson!;
        final last =
            (audio.current.value +
                    (goal == 0
                        ? 0
                        : goal == 1
                        ? 2
                        : lesson.sentences.length))
                .clamp(0, lesson.sentences.length - 1);
        audio.stopAtMs = lesson.sentences[last].end;
        unawaited(
          audio.player.play().catchError((Object _) {
            if (mounted) setState(() => error = '播放失败，请重试。');
          }),
        );
      }
    } catch (_) {
      if (mounted) setState(() => error = '播放失败，请重试。');
    }
  }

  Future<void> wordPanel(String word, Sentence sentence) async {
    final playing = audio.player.playing;
    await audio.player.pause();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => WordSheet(word: word, sentence: sentence),
    );
    if (playing && mounted) await toggle();
  }

  Future<void> complete(Lesson lesson) async {
    if (saving || saved) return;
    await audio.player.pause();
    if (!mounted) return;
    setState(() => saving = true);
    await guarded(context, () async {
      final repo = ref.read(repositoryProvider);
      final task = widget.occurrenceId == null
          ? null
          : await repo.plan(widget.occurrenceId!);
      final full = audio.played.length == lesson.sentences.length;
      final completedGoal = goal == 0
          ? audio.played.isNotEmpty
          : goal == 1
          ? audio.played.length >= 3
          : full;
      final listenedMs = audio.listening.elapsedMilliseconds - baselineMs;
      if (listenedMs < 1000) {
        throw StateError('先听一句，再留下今天的记录。');
      }
      await repo.saveActivity(
        Activity(
          id: eventId,
          occurrenceId: task?.id,
          kind: TaskKind.english,
          title:
              'After the Show · ${full ? '完整短文' : '听了 ${audio.played.length} 句'}',
          occurredAt: repo.clock(),
          minutes: (listenedMs / 60000).ceil(),
          note: 'I didn’t expect to like it so much.',
        ),
        finish: completedGoal && (full || (task?.target ?? 0) <= 1),
      );
      await audio.persist();
      refresh(ref);
      saved = true;
      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('今天到这里'),
            content: const Text(
              'I didn’t expect to like it so much.\n\n没想到我会这么喜欢。\n下次聊起一部电影或一首歌，可以试着说说看。',
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  setState(() {
                    saved = false;
                    eventId = LocalRepository.uuid.v4();
                    baselineMs = audio.listening.elapsedMilliseconds;
                    audio.played.clear();
                  });
                },
                child: const Text('再听一句'),
              ),
              FilledButton(
                onPressed: () {
                  Navigator.pop(context);
                  this.context.pop();
                },
                child: const Text('完成'),
              ),
            ],
          ),
        );
      }
    });
    if (mounted) setState(() => saving = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('一点英语'),
      actions: [
        IconButton(
          tooltip: '单词本',
          onPressed: () => context.push('/words'),
          icon: const Icon(Icons.bookmark_border),
        ),
        PopupMenuButton<String>(
          tooltip: '字幕模式',
          initialValue: subtitles,
          onSelected: (v) => setState(() => subtitles = v),
          itemBuilder: (_) => [
            '双语',
            '仅英文',
            '隐藏',
          ].map((v) => PopupMenuItem(value: v, child: Text(v))).toList(),
          icon: const Icon(Icons.subtitles_outlined),
        ),
      ],
    ),
    body: WallpaperSurface(
      child: SafeArea(
        child: AsyncContent(
          value: ref.watch(lessonProvider),
          retry: () => ref.invalidate(lessonProvider),
          builder: (lesson) => Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                  children: [
                    const Eyebrow('A2  /  下班之后  /  随包离线'),
                    const SizedBox(height: 12),
                    Text(
                      lesson.title,
                      style: const TextStyle(
                        fontFamily: 'SourceSerif4',
                        fontSize: 38,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${lesson.translation} · ${(lesson.durationMs / 1000).round()} 秒',
                    ),
                    const SizedBox(height: 24),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: List.generate(
                        3,
                        (i) => ChoiceChip(
                          label: Text(['听一句', '带走一个词', '听完整篇'][i]),
                          selected: goal == i,
                          onSelected: (_) => setState(() => goal = i),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      decoration: const InputDecoration(
                        hintText: '搜索本课：剧院 / expect',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (v) =>
                          setState(() => query = v.trim().toLowerCase()),
                    ),
                    const SizedBox(height: 24),
                    if (query.isNotEmpty &&
                        !lesson.sentences.any(
                          (s) =>
                              '${s.en} ${s.zh}'.toLowerCase().contains(query),
                        ))
                      const Text('本课没有匹配句子，试试“expect”或“剧院”。'),
                    for (var i = 0; i < lesson.sentences.length; i++)
                      if (query.isEmpty ||
                          '${lesson.sentences[i].en} ${lesson.sentences[i].zh}'
                              .toLowerCase()
                              .contains(query))
                        SentenceView(
                          sentence: lesson.sentences[i],
                          index: i,
                          current: audio.current,
                          subtitles: subtitles,
                          onSeek: () => audio.seek(i),
                          onWord: (word) =>
                              wordPanel(word, lesson.sentences[i]),
                        ),
                    const SizedBox(height: 24),
                    OutlinedButton(
                      onPressed: saving ? null : () => complete(lesson),
                      child: Text(saving ? '正在保存…' : '今天到这里'),
                    ),
                  ],
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Row(
                    children: [
                      Expanded(child: Text(error!)),
                      TextButton(onPressed: _load, child: const Text('重试')),
                    ],
                  ),
                ),
              _PlayerBar(
                audio: audio,
                ready: ready,
                onToggle: toggle,
                durationMs: lesson.durationMs,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class SentenceView extends StatefulWidget {
  const SentenceView({
    super.key,
    required this.sentence,
    required this.index,
    required this.current,
    required this.subtitles,
    required this.onSeek,
    required this.onWord,
  });
  final Sentence sentence;
  final int index;
  final ValueNotifier<int> current;
  final String subtitles;
  final VoidCallback onSeek;
  final ValueChanged<String> onWord;
  @override
  State<SentenceView> createState() => _SentenceViewState();
}

class _SentenceViewState extends State<SentenceView> {
  bool translation = false;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.current,
    builder: (context, value, _) {
      final active = value == widget.index;
      return InkWell(
        onTap: () {
          widget.onSeek();
          if (widget.subtitles == '仅英文') {
            setState(() => translation = !translation);
          }
        },
        child: Container(
          margin: const EdgeInsets.only(bottom: 22),
          padding: const EdgeInsets.fromLTRB(16, 10, 0, 10),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                width: 2,
                color: active
                    ? Theme.of(context).colorScheme.primary
                    : Colors.transparent,
              ),
            ),
          ),
          child: widget.subtitles == '隐藏'
              ? Text('第 ${widget.index + 1} 句 · 点击定位')
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 5,
                      runSpacing: 2,
                      children: widget.sentence.en.split(' ').map((token) {
                        final key = token.toLowerCase().replaceAll(
                          RegExp('[^a-z]'),
                          '',
                        );
                        return InkWell(
                          onTap: glossary.containsKey(key)
                              ? () => widget.onWord(key)
                              : null,
                          child: Text(
                            token,
                            style: TextStyle(
                              fontFamily: 'SourceSerif4',
                              fontSize: 23,
                              height: 1.5,
                              decoration: glossary.containsKey(key)
                                  ? TextDecoration.underline
                                  : null,
                              decorationColor: Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: .4),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    if (widget.subtitles == '双语' || translation)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          widget.sentence.zh,
                          style: TextStyle(
                            fontSize: 16,
                            height: 1.6,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      );
    },
  );
}

class _PlayerBar extends StatefulWidget {
  const _PlayerBar({
    required this.audio,
    required this.ready,
    required this.onToggle,
    required this.durationMs,
  });
  final LessonAudio audio;
  final bool ready;
  final VoidCallback onToggle;
  final int durationMs;
  @override
  State<_PlayerBar> createState() => _PlayerBarState();
}

class _PlayerBarState extends State<_PlayerBar> {
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        StreamBuilder<Duration>(
          stream: widget.audio.player.positionStream,
          builder: (_, snapshot) => Slider(
            label: '${((snapshot.data?.inMilliseconds ?? 0) / 1000).round()} 秒',
            max: widget.durationMs.toDouble(),
            value: (snapshot.data?.inMilliseconds ?? 0)
                .clamp(0, widget.durationMs)
                .toDouble(),
            onChanged: !widget.ready
                ? null
                : (value) => widget.audio.player.seek(
                    Duration(milliseconds: value.round()),
                  ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            PopupMenuButton<double>(
              tooltip: '播放速度',
              onSelected: (value) async {
                await widget.audio.player.setSpeed(value);
                setState(() {});
              },
              itemBuilder: (_) => [.75, 1.0, 1.25, 1.5]
                  .map((v) => PopupMenuItem(value: v, child: Text('$v ×')))
                  .toList(),
              child: SizedBox(
                width: 56,
                height: 48,
                child: Center(child: Text('${widget.audio.player.speed}×')),
              ),
            ),
            IconButton(
              tooltip: '上一句',
              onPressed: widget.ready
                  ? () => widget.audio.seek(widget.audio.current.value - 1)
                  : null,
              icon: const Icon(Icons.skip_previous),
            ),
            StreamBuilder<bool>(
              stream: widget.audio.player.playingStream,
              builder: (_, snapshot) => IconButton.filled(
                tooltip: snapshot.data == true ? '暂停' : '播放',
                iconSize: 32,
                onPressed: widget.onToggle,
                icon: Icon(
                  snapshot.data == true ? Icons.pause : Icons.play_arrow,
                ),
              ),
            ),
            IconButton(
              tooltip: '下一句',
              onPressed: widget.ready
                  ? () => widget.audio.seek(widget.audio.current.value + 1)
                  : null,
              icon: const Icon(Icons.skip_next),
            ),
            IconButton(
              tooltip: widget.audio.loop ? '关闭单句循环' : '单句循环',
              isSelected: widget.audio.loop,
              onPressed: () =>
                  setState(() => widget.audio.loop = !widget.audio.loop),
              icon: const Icon(Icons.repeat_one),
            ),
          ],
        ),
      ],
    ),
  );
}

class WordSheet extends ConsumerStatefulWidget {
  const WordSheet({super.key, required this.word, required this.sentence});
  final String word;
  final Sentence sentence;
  @override
  ConsumerState<WordSheet> createState() => _WordSheetState();
}

class _WordSheetState extends ConsumerState<WordSheet> {
  final player = AudioPlayer();
  bool saved = false, busy = false;
  @override
  void dispose() {
    unawaited(player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SheetLayout(
    title: widget.word,
    children: [
      Row(
        children: [
          Expanded(child: Text(glossary[widget.word]!.$2)),
          IconButton(
            tooltip: '播放词音',
            onPressed: () async {
              await guarded(context, () async {
                await player.setAsset('assets/lesson/${widget.word}.wav');
                await player.play();
              });
            },
            icon: const Icon(Icons.volume_up_outlined),
          ),
        ],
      ),
      const SizedBox(height: 16),
      Text(
        glossary[widget.word]!.$1,
        style: Theme.of(context).textTheme.headlineSmall,
      ),
      const SizedBox(height: 24),
      Text(
        widget.sentence.en,
        style: const TextStyle(
          fontFamily: 'SourceSerif4',
          fontSize: 22,
          height: 1.5,
        ),
      ),
      const SizedBox(height: 12),
      Text(widget.sentence.zh),
      const SizedBox(height: 32),
      FilledButton(
        onPressed: saved || busy
            ? null
            : () async {
                setState(() => busy = true);
                await guarded(context, () async {
                  await ref
                      .read(repositoryProvider)
                      .saveWord(
                        widget.word,
                        glossary[widget.word]!.$1,
                        widget.sentence.id,
                      );
                  ref.invalidate(wordsProvider);
                  if (mounted) setState(() => saved = true);
                });
                if (mounted) setState(() => busy = false);
              },
        child: Text(saved ? '已加入' : '加入生词本'),
      ),
    ],
  );
}

class WordsScreen extends ConsumerStatefulWidget {
  const WordsScreen({super.key});
  @override
  ConsumerState<WordsScreen> createState() => _WordsScreenState();
}

class _WordsScreenState extends ConsumerState<WordsScreen> {
  List<WordCard>? queue;
  int index = 0;
  bool revealed = false, busy = false;
  String eventId = LocalRepository.uuid.v4();
  final player = AudioPlayer();
  @override
  void dispose() {
    unawaited(player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('单词本')),
    body: WallpaperSurface(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Eyebrow('A WORD TO TAKE WITH YOU'),
          const SizedBox(height: 24),
          if (queue != null && index < queue!.length) ...[
            Text('${index + 1} / ${queue!.length}'),
            const SizedBox(height: 32),
            Text(
              queue![index].word,
              style: Theme.of(context).textTheme.displayLarge,
            ),
            const SizedBox(height: 16),
            IconButton(
              tooltip: '播放词音',
              onPressed: () async {
                await player.setAsset(
                  'assets/lesson/${queue![index].word}.wav',
                );
                await player.play();
              },
              icon: const Icon(Icons.volume_up_outlined),
            ),
            ref
                .watch(lessonProvider)
                .when(
                  data: (lesson) {
                    final sentence = lesson.sentences.firstWhere(
                      (s) => s.id == queue![index].sentenceId,
                    );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          sentence.en,
                          style: const TextStyle(
                            fontFamily: 'SourceSerif4',
                            fontSize: 22,
                            height: 1.5,
                          ),
                        ),
                        if (revealed) ...[
                          const SizedBox(height: 24),
                          Text(
                            queue![index].meaning,
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 12),
                          Text(sentence.zh),
                        ],
                      ],
                    );
                  },
                  loading: () => const SizedBox.shrink(),
                  error: (_, _) => const SizedBox.shrink(),
                ),
            const SizedBox(height: 32),
            if (!revealed)
              FilledButton(
                onPressed: () => setState(() => revealed = true),
                child: const Text('查看释义'),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: List.generate(
                  4,
                  (rating) => OutlinedButton(
                    onPressed: busy
                        ? null
                        : () async {
                            setState(() => busy = true);
                            await guarded(context, () async {
                              final due = await ref
                                  .read(repositoryProvider)
                                  .review(eventId, queue![index], rating);
                              ref.invalidate(wordsProvider);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      '下次复习：${shortDate(due)} ${due.hour}:${due.minute.toString().padLeft(2, '0')}',
                                    ),
                                  ),
                                );
                                setState(() {
                                  index++;
                                  revealed = false;
                                  eventId = LocalRepository.uuid.v4();
                                });
                              }
                            });
                            if (mounted) setState(() => busy = false);
                          },
                    child: Text(['忘了', '有点难', '记住了', '很轻松'][rating]),
                  ),
                ),
              ),
          ] else if (queue != null)
            EmptyState(
              title: '今天到这里',
              body: '带走一点，就很好。',
              action: FilledButton(
                onPressed: () => setState(() => queue = null),
                child: const Text('回到单词本'),
              ),
            )
          else
            AsyncContent(
              value: ref.watch(wordsProvider),
              retry: () => ref.invalidate(wordsProvider),
              builder: (words) {
                final due = words
                    .where(
                      (w) =>
                          !w.due.isAfter(ref.read(repositoryProvider).clock()),
                    )
                    .take(3)
                    .toList();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton(
                      onPressed: due.isEmpty
                          ? null
                          : () => setState(() {
                              queue = due;
                              index = 0;
                            }),
                      child: Text('复习到期的 ${due.length} 个词'),
                    ),
                    const SizedBox(height: 24),
                    if (words.isEmpty)
                      const EmptyState(
                        title: '还没有想带走的词',
                        body: '听读时点击 expect、seat 或 song，保留当时那句话。',
                      ),
                    ...words.map(
                      (w) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          w.word,
                          style: const TextStyle(
                            fontSize: 24,
                            fontFamily: 'SourceSerif4',
                          ),
                        ),
                        subtitle: Text(
                          '${w.meaning}\n下次复习：${shortDate(w.due)}',
                        ),
                        isThreeLine: true,
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () async {
                          final lesson = await ref.read(lessonProvider.future);
                          await ref.read(audioProvider).load(lesson);
                          final i = lesson.sentences.indexWhere(
                            (s) => s.id == w.sentenceId,
                          );
                          await ref.read(audioProvider).seek(i);
                          if (context.mounted) context.push('/english');
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
        ],
      ),
    ),
  );
}
