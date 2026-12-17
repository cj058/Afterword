import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'app.dart';
import 'cloud_controls.dart';
import 'personal_sync.dart';
import 'database.dart';
import 'domain.dart';
import 'preferences.dart';

Future<void> openTask(
  BuildContext context,
  WidgetRef ref,
  PlanItem task,
) async {
  if (!task.pending) return;
  if (task.kind == TaskKind.english) {
    context.push('/english?task=${Uri.encodeComponent(task.id)}');
    return;
  }
  if (task.kind == TaskKind.general) {
    await guarded(context, () async {
      await ref
          .read(repositoryProvider)
          .saveActivity(
            Activity(
              id: 'complete:${task.id}',
              occurrenceId: task.id,
              kind: task.kind,
              title: task.title,
              occurredAt: ref.read(repositoryProvider).clock(),
              minutes: 0,
            ),
          );
      refresh(ref);
    });
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => LogSheet(task: task),
  );
}

Future<void> createPlan(
  BuildContext context, {
  DateTime? date,
  DateTime? week,
  TaskKind? kind,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => CreatePlanSheet(
    date: date,
    week: week ?? monday(DateTime.now()),
    initialKind: kind,
  ),
);

class TodayScreen extends ConsumerWidget {
  const TodayScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(repositoryProvider).clock(),
        key = dateKey(monday(ref.watch(repositoryProvider).clock()));
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(weekProvider);
        await ref.read(weekProvider(key).future);
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
        children: [
          Row(
            children: [
              const Expanded(child: Eyebrow('AFTERWORD  /  日常的后记')),
              IconButton(
                tooltip: '偏好与外观',
                onPressed: () => context.push('/settings'),
                icon: const Icon(Icons.tune),
              ),
            ],
          ),
          const SizedBox(height: 28),
          Text('${shortDate(now)}，星期${weekdays[now.weekday - 1]}'),
          const SizedBox(height: 8),
          Text(
            '把时间留给\n想做的小事。',
            style: Theme.of(context).textTheme.headlineLarge,
          ),
          const SizedBox(height: 32),
          AsyncContent(
            value: ref.watch(weekProvider(key)),
            retry: () => ref.invalidate(weekProvider),
            builder: (snapshot) {
              final today = snapshot.plans
                  .where(
                    (p) => p.date != null && dateKey(p.date!) == dateKey(now),
                  )
                  .toList();
              final pending = today.where((p) => p.pending).toList(),
                  done = today.where((p) => !p.pending).toList();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (pending.isEmpty)
                    EmptyState(
                      title: today.isEmpty ? '今晚，从一件事开始' : '今天到这里，也很好',
                      body: today.isEmpty
                          ? '读两页书，或出门走走。按自己的节奏安排。'
                          : '已经留下的每一点，都在本周回顾里。',
                      action: FilledButton(
                        onPressed: () => createPlan(context, date: now),
                        child: const Text('安排一件事'),
                      ),
                    )
                  else ...[
                    FocusCard(task: pending.first),
                    const SectionTitle('接下来'),
                    if (pending.length == 1)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 20),
                        child: Text('留一点空白，也是一种安排。'),
                      ),
                    ...pending.skip(1).map((t) => TaskRow(task: t)),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => createPlan(context, date: now),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('再安排一件事'),
                      ),
                    ),
                  ],
                  if (done.isNotEmpty)
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text('已经留下的 · ${done.length}'),
                      children: done.map((t) => TaskRow(task: t)).toList(),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 28),
          const Divider(),
          const SizedBox(height: 20),
          InkWell(
            onTap: () => context.push('/english'),
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Row(
                children: [
                  Icon(Icons.headphones_outlined),
                  SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Eyebrow('A LITTLE ENGLISH'),
                        SizedBox(height: 6),
                        Text('听一句 · 约 1 分钟'),
                      ],
                    ),
                  ),
                  Icon(Icons.arrow_forward, size: 20),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class FocusCard extends ConsumerWidget {
  const FocusCard({super.key, required this.task});
  final PlanItem task;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
    padding: const EdgeInsets.all(24),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.primary.withValues(alpha: .055),
      border: Border.all(color: Theme.of(context).dividerColor),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Eyebrow('此刻这一件  /  ${task.kind.label}')),
            TaskMenu(task: task),
          ],
        ),
        const SizedBox(height: 24),
        Text(task.title, style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 12),
        Text('${task.time ?? '按自己的节奏'}  ·  ${task.target} 分钟'),
        if (task.kind == TaskKind.reading && task.book.isNotEmpty)
          FutureBuilder(
            future: ref.read(repositoryProvider).lastPage(task.book),
            builder: (_, data) => data.data == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text('上次读到第 ${data.data} 页'),
                  ),
          ),
        const SizedBox(height: 32),
        FilledButton.icon(
          onPressed: () => openTask(context, ref, task),
          icon: Icon(kindIcon(task.kind), size: 20),
          label: Text(switch (task.kind) {
            TaskKind.reading => '继续阅读',
            TaskKind.exercise => '开始运动',
            TaskKind.english => '开始听读',
            TaskKind.general => '完成这件事',
          }),
        ),
      ],
    ),
  );
}

class TaskRow extends ConsumerWidget {
  const TaskRow({super.key, required this.task});
  final PlanItem task;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor)),
    ),
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 6),
      leading: Icon(
        task.status == 'completed'
            ? Icons.check_circle_outline
            : task.status == 'skipped'
            ? Icons.remove_circle_outline
            : kindIcon(task.kind),
      ),
      title: Text(
        task.title,
        style: TextStyle(
          decoration: task.status == 'skipped'
              ? TextDecoration.lineThrough
              : null,
        ),
      ),
      subtitle: Text(
        '${task.time ?? task.kind.label} · ${task.status == 'completed'
            ? '已完成'
            : task.status == 'skipped'
            ? '这次跳过'
            : '${task.target} 分钟'}',
      ),
      onTap: task.pending ? () => openTask(context, ref, task) : null,
      trailing: TaskMenu(task: task),
    ),
  );
}

class TaskMenu extends ConsumerWidget {
  const TaskMenu({super.key, required this.task});
  final PlanItem task;
  @override
  Widget build(BuildContext context, WidgetRef ref) => PopupMenuButton<String>(
    tooltip: '任务选项',
    onSelected: (action) async {
      final repo = ref.read(repositoryProvider);
      await guarded(context, () async {
        if (action == 'focus') await repo.focus(task.id);
        if (action == 'skip') await repo.setStatus(task.id, 'skipped');
        if (action == 'restore') await repo.setStatus(task.id, 'pending');
        if (action == 'move') {
          if (!context.mounted) return;
          final date = await showDatePicker(
            context: context,
            initialDate: task.date ?? DateTime.now(),
            firstDate: DateTime(2020),
            lastDate: DateTime(2100),
          );
          if (date != null) await repo.reschedule(task.id, date);
        }
        if (action == 'edit' && context.mounted) {
          await showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (_) => EditTaskSheet(task: task),
          );
        }
        refresh(ref);
      });
    },
    itemBuilder: (_) => task.pending
        ? const [
            PopupMenuItem(value: 'focus', child: Text('设为此刻这一件')),
            PopupMenuItem(value: 'edit', child: Text('编辑本次安排')),
            PopupMenuItem(value: 'move', child: Text('改期这一次')),
            PopupMenuItem(value: 'skip', child: Text('跳过这一次')),
          ]
        : const [PopupMenuItem(value: 'restore', child: Text('重新继续'))],
  );
}

class PlanScreen extends ConsumerStatefulWidget {
  const PlanScreen({super.key});
  @override
  ConsumerState<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends ConsumerState<PlanScreen> {
  late DateTime selected = day(ref.read(repositoryProvider).clock());
  @override
  Widget build(BuildContext context) {
    final start = monday(selected);
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
      children: [
        const Eyebrow('A WEEK, AT YOUR PACE'),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Text(
                '一周，慢慢来',
                style: Theme.of(context).textTheme.headlineLarge,
              ),
            ),
            IconButton(
              tooltip: '新增计划',
              onPressed: () => createPlan(context, date: selected, week: start),
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        const SizedBox(height: 20),
        WeekPicker(
          week: start,
          onChange: (date) => setState(() => selected = date),
        ),
        const SizedBox(height: 16),
        Row(
          children: List.generate(7, (i) {
            final date = start.add(Duration(days: i)),
                active =
                    dateKey(start.add(Duration(days: i))) == dateKey(selected);
            return Expanded(
              child: Semantics(
                selected: active,
                label: '${shortDate(date)}星期${weekdays[i]}',
                child: InkWell(
                  onTap: () => setState(() => selected = date),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 76),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: active
                          ? Theme.of(context).colorScheme.primary
                          : null,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      children: [
                        Text(
                          weekdays[i],
                          style: TextStyle(
                            fontSize: 12,
                            color: active
                                ? Theme.of(context).colorScheme.onPrimary
                                : null,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${date.day}',
                          style: TextStyle(
                            fontSize: 20,
                            color: active
                                ? Theme.of(context).colorScheme.onPrimary
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
        const SizedBox(height: 20),
        AsyncContent(
          value: ref.watch(weekProvider(dateKey(start))),
          retry: () => ref.invalidate(weekProvider),
          builder: (snapshot) {
            final plans = snapshot.plans.where(
              (p) => p.date != null && dateKey(p.date!) == dateKey(selected),
            );
            final unscheduled = snapshot.plans.where((p) => p.date == null);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SectionTitle('${shortDate(selected)}的安排'),
                if (plans.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Text('这一天还留着空白。'),
                  ),
                ...plans.map((p) => TaskRow(task: p)),
                const SizedBox(height: 20),
                OutlinedButton.icon(
                  onPressed: () =>
                      createPlan(context, date: selected, week: start),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('安排一件事'),
                ),
                SectionTitle(
                  '本周，未定日期',
                  trailing: IconButton(
                    tooltip: '添加未定日期任务',
                    onPressed: () => createPlan(context, week: start),
                    icon: const Icon(Icons.add, size: 20),
                  ),
                ),
                if (unscheduled.isEmpty) const Text('先记下想做的，哪天开始都可以。'),
                ...unscheduled.map((p) => TaskRow(task: p)),
              ],
            );
          },
        ),
        const SizedBox(height: 36),
        const Divider(),
        const SectionTitle('随时开始'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () =>
                  createPlan(context, date: selected, kind: TaskKind.reading),
              icon: const Icon(Icons.menu_book_outlined),
              label: const Text('阅读'),
            ),
            OutlinedButton.icon(
              onPressed: () =>
                  createPlan(context, date: selected, kind: TaskKind.exercise),
              icon: const Icon(Icons.directions_walk),
              label: const Text('运动'),
            ),
            OutlinedButton.icon(
              onPressed: () => context.push('/english'),
              icon: const Icon(Icons.headphones_outlined),
              label: const Text('英语'),
            ),
          ],
        ),
      ],
    );
  }
}

class WeekPicker extends StatelessWidget {
  const WeekPicker({super.key, required this.week, required this.onChange});
  final DateTime week;
  final ValueChanged<DateTime> onChange;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconButton(
        tooltip: '上一周',
        onPressed: () => onChange(week.subtract(const Duration(days: 7))),
        icon: const Icon(Icons.chevron_left),
      ),
      Expanded(
        child: Center(
          child: Text(
            '${shortDate(week)} — ${shortDate(week.add(const Duration(days: 6)))}',
          ),
        ),
      ),
      IconButton(
        tooltip: '下一周',
        onPressed: () => onChange(week.add(const Duration(days: 7))),
        icon: const Icon(Icons.chevron_right),
      ),
    ],
  );
}

class RecordsScreen extends ConsumerStatefulWidget {
  const RecordsScreen({super.key});
  @override
  ConsumerState<RecordsScreen> createState() => _RecordsScreenState();
}

class _RecordsScreenState extends ConsumerState<RecordsScreen> {
  late DateTime week = monday(ref.read(repositoryProvider).clock());
  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
    children: [
      const Eyebrow('THE THINGS YOU DID'),
      const SizedBox(height: 10),
      Text('每一点，都算数。', style: Theme.of(context).textTheme.headlineLarge),
      const SizedBox(height: 20),
      WeekPicker(week: week, onChange: (value) => setState(() => week = value)),
      const SizedBox(height: 24),
      AsyncContent(
        value: ref.watch(weekProvider(dateKey(week))),
        retry: () => ref.invalidate(weekProvider),
        builder: (snapshot) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Eyebrow('这一周的后记'),
            const SizedBox(height: 20),
            Wrap(
              spacing: 32,
              runSpacing: 20,
              children: [
                for (final kind in [
                  TaskKind.reading,
                  TaskKind.exercise,
                  TaskKind.english,
                ])
                  SizedBox(
                    width: 82,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${snapshot.minutes(kind)}',
                          style: Theme.of(context).textTheme.displayLarge,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${kind.label} / 分钟',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 28),
            const Divider(),
            if (snapshot.activities.isEmpty)
              const EmptyState(title: '从一个小小的开始', body: '记录会按实际发生的日期，留在这里。'),
            for (var i = 0; i < snapshot.activities.length; i++) ...[
              if (i == 0 ||
                  dateKey(snapshot.activities[i].occurredAt) !=
                      dateKey(snapshot.activities[i - 1].occurredAt))
                SectionTitle(shortDate(snapshot.activities[i].occurredAt)),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(kindIcon(snapshot.activities[i].kind)),
                title: Text(snapshot.activities[i].title),
                subtitle: Text(snapshot.activities[i].detail),
                trailing: IconButton(
                  tooltip: '更正记录',
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (_) => LogSheet(activity: snapshot.activities[i]),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    ],
  );
}

class SheetLayout extends StatelessWidget {
  const SheetLayout({super.key, required this.title, required this.children});
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .92,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              IconButton(
                tooltip: '关闭',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 20),
          ...children,
        ],
      ),
    ),
  );
}

class CreatePlanSheet extends ConsumerStatefulWidget {
  const CreatePlanSheet({
    super.key,
    this.date,
    required this.week,
    this.initialKind,
  });
  final DateTime? date;
  final DateTime week;
  final TaskKind? initialKind;
  @override
  ConsumerState<CreatePlanSheet> createState() => _CreatePlanSheetState();
}

class _CreatePlanSheetState extends ConsumerState<CreatePlanSheet> {
  final form = GlobalKey<FormState>();
  final title = TextEditingController(),
      book = TextEditingController(),
      target = TextEditingController(text: '10');
  late TaskKind kind = widget.initialKind ?? TaskKind.reading;
  late DateTime? date = widget.date;
  TimeOfDay? time;
  String exercise = '散步';
  final repeat = <int>{};
  bool busy = false;
  @override
  void dispose() {
    title.dispose();
    book.dispose();
    target.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SheetLayout(
    title: '给自己安排一件事',
    children: [
      Form(
        key: form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              children: TaskKind.values
                  .map(
                    (k) => ChoiceChip(
                      label: Text(k.label),
                      selected: kind == k,
                      onSelected: (_) => setState(() {
                        kind = k;
                        target.text = k == TaskKind.english ? '1' : '10';
                      }),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 20),
            TextFormField(
              controller: title,
              decoration: InputDecoration(
                labelText: '想做什么',
                hintText: kind == TaskKind.reading
                    ? '读《自卑与超越》'
                    : kind == TaskKind.english
                    ? '听一句 · 约 1 分钟'
                    : '下班后走一走',
              ),
              validator: (v) => (v ?? '').trim().isEmpty ? '写下你想做的事' : null,
            ),
            const SizedBox(height: 16),
            if (kind == TaskKind.reading) ...[
              TextFormField(
                controller: book,
                decoration: const InputDecoration(
                  labelText: '书名',
                  hintText: '纸书、电子书都可以',
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (kind == TaskKind.exercise) ...[
              DropdownButtonFormField<String>(
                initialValue: exercise,
                decoration: const InputDecoration(labelText: '运动类型'),
                items: ['散步', '跑步', '骑行', '力量训练', '其他']
                    .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                    .toList(),
                onChanged: (v) => setState(() => exercise = v!),
              ),
              const SizedBox(height: 16),
            ],
            if (kind != TaskKind.general)
              TextFormField(
                controller: target,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: '目标分钟',
                  helperText: '目标可以很小，实际做了多少另记。',
                ),
                validator: (v) =>
                    (int.tryParse(v ?? '') ?? 0) <= 0 ? '请输入正整数' : null,
              ),
            const SizedBox(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.calendar_today_outlined),
              title: Text(date == null ? '本周，日期待定' : shortDate(date!)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: date ?? widget.week,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2100),
                );
                if (picked != null) setState(() => date = picked);
              },
            ),
            if (date != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() {
                    date = null;
                    repeat.clear();
                  }),
                  child: const Text('先不定日期'),
                ),
              ),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('时间与重复'),
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(time == null ? '不指定时间' : time!.format(context)),
                  trailing: const Icon(Icons.schedule),
                  onTap: () async {
                    final picked = await showTimePicker(
                      context: context,
                      initialTime: time ?? const TimeOfDay(hour: 20, minute: 0),
                    );
                    if (picked != null) setState(() => time = picked);
                  },
                ),
                const Text('每周重复（改期某次，不影响下周）'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: List.generate(
                    7,
                    (i) => FilterChip(
                      label: Text(weekdays[i]),
                      selected: repeat.contains(i + 1),
                      onSelected: date == null
                          ? null
                          : (v) => setState(() {
                              if (v) {
                                repeat.add(i + 1);
                              } else {
                                repeat.remove(i + 1);
                              }
                            }),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      if (!form.currentState!.validate()) return;
                      setState(() => busy = true);
                      await guarded(context, () async {
                        await ref
                            .read(repositoryProvider)
                            .createPlan(
                              title: title.text,
                              kind: kind,
                              week: date ?? widget.week,
                              date: date,
                              target: int.tryParse(target.text) ?? 1,
                              book:
                                  book.text.trim().isEmpty &&
                                      kind == TaskKind.reading
                                  ? title.text.trim()
                                  : book.text,
                              exercise: exercise,
                              time: time == null
                                  ? null
                                  : '${time!.hour.toString().padLeft(2, '0')}:${time!.minute.toString().padLeft(2, '0')}',
                              repeatDays: repeat.toList()..sort(),
                            );
                        refresh(ref);
                        if (context.mounted) Navigator.pop(context);
                      });
                      if (mounted) setState(() => busy = false);
                    },
              child: Text(busy ? '正在保存…' : '放进我的计划'),
            ),
          ],
        ),
      ),
    ],
  );
}

class LogSheet extends ConsumerStatefulWidget {
  const LogSheet({super.key, this.task, this.activity});
  final PlanItem? task;
  final Activity? activity;
  @override
  ConsumerState<LogSheet> createState() => _LogSheetState();
}

class _LogSheetState extends ConsumerState<LogSheet> {
  final form = GlobalKey<FormState>();
  late final minutes = TextEditingController(
    text: '${widget.activity?.minutes ?? widget.task?.target ?? 10}',
  );
  late final startPage = TextEditingController(
    text: widget.activity?.startPage?.toString() ?? '',
  );
  late final endPage = TextEditingController(
    text: widget.activity?.endPage?.toString() ?? '',
  );
  late final distance = TextEditingController(
    text: widget.activity?.distance?.toString() ?? '',
  );
  late final note = TextEditingController(text: widget.activity?.note ?? '');
  late DateTime occurredAt =
      widget.activity?.occurredAt ?? ref.read(repositoryProvider).clock();
  late final eventId = widget.activity?.id ?? LocalRepository.uuid.v4();
  final stopwatch = Stopwatch();
  Timer? timer;
  bool finish = true, busy = false;
  TaskKind get kind => widget.task?.kind ?? widget.activity!.kind;
  @override
  void dispose() {
    timer?.cancel();
    stopwatch.stop();
    for (final c in [minutes, startPage, endPage, distance, note]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SheetLayout(
    title: widget.activity == null ? '留下一点进度' : '更正这条记录',
    children: [
      Text(
        widget.task?.title ?? widget.activity!.title,
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const SizedBox(height: 20),
      if (widget.activity == null && kind == TaskKind.exercise) ...[
        Text(
          '${stopwatch.elapsed.inMinutes.toString().padLeft(2, '0')}:${(stopwatch.elapsed.inSeconds % 60).toString().padLeft(2, '0')}',
          style: Theme.of(context).textTheme.displayLarge,
        ),
        TextButton.icon(
          icon: Icon(stopwatch.isRunning ? Icons.pause : Icons.play_arrow),
          label: Text(stopwatch.isRunning ? '暂停计时' : '开始计时'),
          onPressed: () => setState(() {
            if (stopwatch.isRunning) {
              stopwatch.stop();
              minutes.text = (stopwatch.elapsedMilliseconds / 60000)
                  .ceil()
                  .toString();
            } else {
              stopwatch.start();
              timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
                if (mounted) setState(() {});
              });
            }
          }),
        ),
        const Text('也可以直接补记分钟。计时在本次窗口内运行。'),
        const SizedBox(height: 16),
      ],
      Form(
        key: form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (kind == TaskKind.reading) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: startPage,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '起始页（选填）'),
                      validator: (v) =>
                          v!.isNotEmpty &&
                              (int.tryParse(v) == null || int.parse(v) < 0)
                          ? '请输入有效页码'
                          : null,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: endPage,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '读到第几页'),
                      validator: (v) =>
                          v!.isNotEmpty &&
                              (int.tryParse(v) == null ||
                                  int.parse(v) <
                                      (int.tryParse(startPage.text) ?? 0))
                          ? '页码有误'
                          : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
            ],
            if (kind != TaskKind.general) ...[
              TextFormField(
                controller: minutes,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '实际分钟'),
                validator: (v) =>
                    (int.tryParse(v ?? '') ?? -1) < 0 ? '请输入有效分钟' : null,
              ),
              const SizedBox(height: 16),
            ],
            if (kind == TaskKind.exercise) ...[
              TextFormField(
                controller: distance,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: '公里（选填）'),
                validator: (v) =>
                    v!.isNotEmpty &&
                        (double.tryParse(v) == null ||
                            !double.parse(v).isFinite ||
                            double.parse(v) < 0)
                    ? '请输入有效距离'
                    : null,
              ),
              const SizedBox(height: 16),
            ],
            TextFormField(
              controller: note,
              maxLines: 2,
              decoration: const InputDecoration(labelText: '留一句话（选填）'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('实际日期：${shortDate(occurredAt)}'),
              trailing: const Icon(Icons.calendar_today_outlined),
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: occurredAt,
                  firstDate: DateTime(2020),
                  lastDate: DateTime.now(),
                );
                if (picked != null) setState(() => occurredAt = picked);
              },
            ),
            if (widget.activity == null)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('结束本次任务'),
                subtitle: const Text('不勾选可保留进度，稍后继续。'),
                value: finish,
                onChanged: (v) => setState(() => finish = v!),
              ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      if (!form.currentState!.validate()) return;
                      setState(() => busy = true);
                      if (stopwatch.isRunning) {
                        stopwatch.stop();
                        minutes.text = (stopwatch.elapsedMilliseconds / 60000)
                            .ceil()
                            .toString();
                      }
                      await guarded(context, () async {
                        await ref
                            .read(repositoryProvider)
                            .saveActivity(
                              Activity(
                                id: eventId,
                                occurrenceId:
                                    widget.task?.id ??
                                    widget.activity?.occurrenceId,
                                kind: kind,
                                title:
                                    widget.task?.title ??
                                    widget.activity!.title,
                                occurredAt: occurredAt,
                                minutes: int.tryParse(minutes.text) ?? 0,
                                startPage: int.tryParse(startPage.text),
                                endPage: int.tryParse(endPage.text),
                                distance: double.tryParse(distance.text),
                                note: note.text.trim(),
                              ),
                              finish: widget.activity == null && finish,
                              correction: widget.activity != null,
                            );
                        refresh(ref);
                        if (context.mounted) Navigator.pop(context);
                      });
                      if (mounted) setState(() => busy = false);
                    },
              child: Text(busy ? '正在保存…' : '保存这次记录'),
            ),
          ],
        ),
      ),
    ],
  );
}

class EditTaskSheet extends ConsumerStatefulWidget {
  const EditTaskSheet({super.key, required this.task});
  final PlanItem task;
  @override
  ConsumerState<EditTaskSheet> createState() => _EditTaskSheetState();
}

class _EditTaskSheetState extends ConsumerState<EditTaskSheet> {
  late final title = TextEditingController(text: widget.task.title),
      target = TextEditingController(text: '${widget.task.target}');
  bool busy = false;
  @override
  void dispose() {
    title.dispose();
    target.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SheetLayout(
    title: '编辑本次安排',
    children: [
      TextField(
        controller: title,
        decoration: const InputDecoration(labelText: '名称'),
      ),
      const SizedBox(height: 16),
      TextField(
        controller: target,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: '目标分钟'),
      ),
      const SizedBox(height: 24),
      FilledButton(
        onPressed: busy
            ? null
            : () async {
                setState(() => busy = true);
                await guarded(context, () async {
                  await ref
                      .read(repositoryProvider)
                      .editOccurrence(
                        widget.task.id,
                        title.text,
                        int.tryParse(target.text) ?? 0,
                      );
                  refresh(ref);
                  if (context.mounted) Navigator.pop(context);
                });
                if (mounted) setState(() => busy = false);
              },
        child: const Text('保存'),
      ),
    ],
  );
}

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, required this.theme});
  final String theme;
  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late String theme = widget.theme;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('偏好')),
    body: WallpaperSurface(
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Eyebrow('MAKE YOURSELF AT HOME'),
          const SectionTitle('外观'),
          for (final item in [
            ('paper', '暖纸'),
            ('night', '夜读'),
            ('forest', '松林'),
          ])
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(item.$2),
              trailing: theme == item.$1 ? const Icon(Icons.check) : null,
              onTap: () async {
                await ref.read(repositoryProvider).setSetting('theme', item.$1);
                if (!mounted) return;
                setState(() => theme = item.$1);
                ref.read(themeCallbackProvider)(item.$1);
              },
            ),
          const Divider(),
          const WallpaperControls(),
          const Divider(),
          const ReminderControls(),
          const Divider(),
          const SectionTitle('关于 Afterword'),
          const Text('给下班后的自己，留一点时间。\n计划、活动与学习进度保存在本机。'),
          if (cloudOrigin.isNotEmpty) ...[
            const SizedBox(height: 16),
            if (accountsEnabled)
              const CloudControls()
            else
              const PersonalControls(),
          ],
        ],
      ),
    ),
  );
}
