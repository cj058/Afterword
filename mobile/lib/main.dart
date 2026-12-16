import 'dart:io';

import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'database.dart';
import 'services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final directory = await getApplicationSupportDirectory();
  final db = AppDatabase(
    NativeDatabase.createInBackground(
      File(p.join(directory.path, 'afterword.sqlite')),
    ),
  );
  final repository = LocalRepository(db);
  final reminders = ReminderService(repository);
  try {
    await reminders.initialize();
    await reminders.reconcile();
  } catch (_) {
    /* A denied OS facility cannot block offline plans. */
  }
  final theme = await repository.setting('theme') ?? 'paper';
  runApp(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(repository),
        remindersProvider.overrideWithValue(reminders),
      ],
      child: AfterwordApp(initialTheme: theme),
    ),
  );
}
