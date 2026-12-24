import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../data/api/apple_api.dart';
import '../data/api/google_api.dart';
import '../data/api/lists_api.dart';
import '../data/api/notes_api.dart';
import '../data/auth/auth_client.dart';
import '../data/repos/calendar_repo.dart';
import '../data/repos/lists_repo.dart';
import '../data/repos/notes_repo.dart';
import '../data/repos/repeats_repo.dart';
import '../data/repos/settings_repo.dart';
import '../data/repos/tasks_repo.dart';
import '../data/sync/sync_state.dart';
import '../data/sync/upload_problems.dart';
import '../data/voice_input.dart';
import 'config.dart';

/// The services of the app. Tests build it with fakes.
class AppServices {
  AppServices({
    required this.config,
    required this.auth,
    required this.tasks,
    required this.lists,
    required this.notes,
    required this.repeats,
    required this.calendar,
    required this.settings,
    required this.syncState,
    required this.google,
    required this.apple,
    required this.notesApi,
    required this.listsApi,
    required this.problems,
    required this.voice,
    required this.openUrl,
    required this.userId,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;

  final AppConfig config;
  final AuthClient auth;
  final TasksRepo tasks;
  final ListsRepo lists;
  final NotesRepo notes;
  final RepeatsRepo repeats;
  final CalendarRepo calendar;
  final SettingsRepo settings;
  final ValueListenable<SyncState> syncState;
  final GoogleApi google;
  final AppleApi apple;
  final NotesApi notesApi;
  final ListsApi listsApi;
  final ProblemStore problems;
  final VoiceInput voice;

  /// Opens a URL: a new app on native, the same tab on the web.
  final Future<void> Function(Uri url) openUrl;
  final String? Function() userId;
  final DateTime Function() now;
}

/// Holds the services of the app. They live as long as the app, so this never
/// notifies.
class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.services, required super.child});

  final AppServices services;

  static AppServices of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'No AppScope above this context');
    return scope!.services;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) => false;
}
