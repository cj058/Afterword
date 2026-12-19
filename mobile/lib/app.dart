import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'database.dart';
import 'personal_sync.dart';
import 'domain.dart';
import 'screens.dart';
import 'english.dart';
import 'services.dart';
import 'preferences.dart';

final repositoryProvider = Provider<LocalRepository>(
  (ref) => throw UnimplementedError(),
);
final weekProvider = FutureProvider.family<WeekSnapshot, String>(
  (ref, week) => ref.watch(repositoryProvider).week(DateTime.parse(week)),
);
final wordsProvider = FutureProvider(
  (ref) => ref.watch(repositoryProvider).words(),
);
final remindersProvider = Provider(
  (ref) => ReminderService(ref.read(repositoryProvider)),
);
void refresh(WidgetRef ref) {
  ref.invalidate(weekProvider);
  ref.invalidate(wordsProvider);
  unawaited(ref.read(remindersProvider).reconcile().catchError((Object _) {}));
}

final themeCallbackProvider = Provider<void Function(String)>((ref) => (_) {});

class AfterwordApp extends ConsumerStatefulWidget {
  const AfterwordApp({super.key, this.initialTheme = 'paper'});
  final String initialTheme;
  @override
  ConsumerState<AfterwordApp> createState() => _AfterwordAppState();
}

class _AfterwordAppState extends ConsumerState<AfterwordApp>
    with WidgetsBindingObserver {
  late final ReminderService reminders;
  Timer? dateTimer;
  late String lastDay;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    reminders = ref.read(remindersProvider);
    lastDay = dateKey(ref.read(repositoryProvider).clock());
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
    dateTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      _sync();
      final currentDay = dateKey(ref.read(repositoryProvider).clock());
      if (currentDay != lastDay) {
        lastDay = currentDay;
        refresh(ref);
      }
    });
    reminders.route.addListener(_notification);
    WidgetsBinding.instance.addPostFrameCallback((_) => _notification());
  }

  void _sync() {
    if (mounted) unawaited(ref.read(personalProvider.notifier).run());
  }

  Future<void> _notification() async {
    final service = ref.read(remindersProvider);
    final path = service.route.value;
    if (path == null || !mounted) return;
    service.route.value = null;
    final uri = Uri.parse(path);
    final task = uri.queryParameters['task'];
    if (task != null && uri.path == '/') {
      await ref.read(repositoryProvider).focus(task);
    }
    if (mounted) {
      refresh(ref);
      router.go(path);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      refresh(ref);
      _sync();
    }
  }

  late String theme = widget.initialTheme;
  late final router = GoRouter(
    routes: [
      ShellRoute(
        builder: (context, state, child) =>
            AppShell(path: state.uri.path, child: child),
        routes: [
          GoRoute(path: '/', builder: (_, _) => const TodayScreen()),
          GoRoute(path: '/plan', builder: (_, _) => const PlanScreen()),
          GoRoute(path: '/records', builder: (_, _) => const RecordsScreen()),
        ],
      ),
      GoRoute(
        path: '/settings',
        builder: (_, _) => SettingsScreen(theme: theme),
      ),
      GoRoute(
        path: '/english',
        builder: (_, state) =>
            EnglishScreen(occurrenceId: state.uri.queryParameters['task']),
      ),
      GoRoute(path: '/words', builder: (_, _) => const WordsScreen()),
    ],
  );
  @override
  void dispose() {
    dateTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    reminders.route.removeListener(_notification);
    router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = theme == 'night';
    final background = dark
        ? const Color(0xff1d2521)
        : theme == 'forest'
        ? const Color(0xffe8ede5)
        : const Color(0xfffcfaf5);
    final ink = dark ? const Color(0xffeeeae1) : const Color(0xff20231f);
    final accent = dark ? const Color(0xffb7cebb) : const Color(0xff176451);
    final scheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: dark ? Brightness.dark : Brightness.light,
      surface: background,
      onSurface: ink,
      primary: accent,
      onPrimary: dark ? const Color(0xff1d2521) : Colors.white,
    );
    return ProviderScope(
      overrides: [
        themeCallbackProvider.overrideWithValue(
          (value) => setState(() => theme = value),
        ),
      ],
      child: MaterialApp.router(
        title: 'Afterword',
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: scheme,
          scaffoldBackgroundColor: background,
          dividerColor: ink.withValues(alpha: .13),
          appBarTheme: AppBarTheme(
            backgroundColor: background,
            foregroundColor: ink,
            centerTitle: false,
          ),
          textTheme: TextTheme(
            displayLarge: TextStyle(
              fontSize: 48,
              height: 1.15,
              letterSpacing: -2,
              fontFamily: 'SourceSerif4',
              color: ink,
            ),
            headlineLarge: TextStyle(
              fontSize: 30,
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: ink,
            ),
            headlineSmall: TextStyle(fontSize: 23, height: 1.4, color: ink),
            bodyLarge: TextStyle(fontSize: 17, height: 1.6, color: ink),
            bodyMedium: TextStyle(fontSize: 15, height: 1.5, color: ink),
          ),
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              minimumSize: const Size(48, 52),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(48, 50),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: ink.withValues(alpha: .035),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide.none,
            ),
          ),
          navigationBarTheme: NavigationBarThemeData(
            backgroundColor: background,
            indicatorColor: accent.withValues(alpha: .12),
            height: 68,
            elevation: 0,
            labelTextStyle: WidgetStateProperty.resolveWith((states) {
              final active = states.contains(WidgetState.selected);
              return TextStyle(
                fontSize: 13,
                fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                color: active ? accent : scheme.onSurfaceVariant,
              );
            }),
            iconTheme: WidgetStateProperty.resolveWith(
              (states) => IconThemeData(
                color: states.contains(WidgetState.selected)
                    ? accent
                    : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        routerConfig: router,
      ),
    );
  }
}

class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.path, required this.child});
  final String path;
  final Widget child;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: WallpaperSurface(
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: child,
          ),
        ),
      ),
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: path == '/plan'
          ? 1
          : path == '/records'
          ? 2
          : 0,
      onDestinationSelected: (index) =>
          context.go(['/', '/plan', '/records'][index]),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.wb_sunny_outlined),
          selectedIcon: Icon(Icons.wb_sunny),
          label: '今日',
        ),
        NavigationDestination(
          icon: Icon(Icons.calendar_today_outlined),
          selectedIcon: Icon(Icons.calendar_month),
          label: '计划',
        ),
        NavigationDestination(
          icon: Icon(Icons.auto_stories_outlined),
          selectedIcon: Icon(Icons.auto_stories),
          label: '记录',
        ),
      ],
    ),
  );
}

class Eyebrow extends StatelessWidget {
  const Eyebrow(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      letterSpacing: 2,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        ?trailing,
      ],
    ),
  );
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.title,
    required this.body,
    this.action,
  });
  final String title, body;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 36),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.spa_outlined,
          size: 32,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(height: 20),
        Text(title, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        Text(
          body,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        if (action != null) ...[const SizedBox(height: 24), action!],
      ],
    ),
  );
}

class AsyncContent<T> extends StatelessWidget {
  const AsyncContent({
    super.key,
    required this.value,
    required this.builder,
    required this.retry,
  });
  final AsyncValue<T> value;
  final Widget Function(T) builder;
  final VoidCallback retry;
  @override
  Widget build(BuildContext context) => value.when(
    data: builder,
    loading: () => const Center(
      child: Padding(
        padding: EdgeInsets.all(48),
        child: CircularProgressIndicator(),
      ),
    ),
    error: (_, _) => EmptyState(
      title: '暂时没能读取',
      body: '你的记录仍保存在本机，可以重试。',
      action: OutlinedButton(onPressed: retry, child: const Text('重新读取')),
    ),
  );
}

IconData kindIcon(TaskKind kind) => switch (kind) {
  TaskKind.reading => Icons.menu_book_outlined,
  TaskKind.exercise => Icons.directions_walk,
  TaskKind.english => Icons.headphones_outlined,
  TaskKind.general => Icons.check_circle_outline,
};
Future<void> guarded(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('未能保存，请重试。$e')));
    }
  }
}
