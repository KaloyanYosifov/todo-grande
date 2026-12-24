import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app/app_scope.dart';
import 'app/config.dart';
import 'app/router.dart';
import 'data/api/apple_api.dart';
import 'data/api/google_api.dart';
import 'data/api/lists_api.dart';
import 'data/api/notes_api.dart';
import 'data/auth/auth_client.dart';
import 'data/auth/oidc.dart';
import 'data/auth/platform_store.dart';
import 'data/auth/session.dart';
import 'data/db/app_database.dart';
import 'data/repos/calendar_repo.dart';
import 'data/repos/lists_repo.dart';
import 'data/repos/notes_repo.dart';
import 'data/repos/repeats_repo.dart';
import 'data/repos/settings_repo.dart';
import 'data/repos/tasks_repo.dart';
import 'data/sync/connector.dart';
import 'data/sync/database.dart';
import 'data/sync/sync_state.dart';
import 'data/sync/upload_problems.dart';
import 'data/voice_input.dart';
import 'ui/kit/paper/paper_kit.dart';
import 'ui/kit/paper/paper_theme.dart';
import 'ui/kit/tg_kit_scope.dart';
import 'ui/screens/settings_screen.dart' show applyDeviceTimeZone;

Future<void> main() => startApp(platformStore());

/// Builds the services and runs the app. The integration test passes a
/// memory store, because a new debug build of the macOS app has a new
/// signature and the keychain then asks for a password.
///
/// The test also passes [config] with the URLs of its forwarders, and a
/// fresh [dbPath].
Future<void> startApp(
  SecureStore store, {
  AppConfig? config,
  String? dbPath,
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  config ??= await loadConfig();
  final session = Session(store);
  await session.load();
  final auth = AuthClient(
    client: platformHttpClient(),
    config: config,
    session: session,
    oidc: platformOidcFlow(config),
    isWeb: kIsWeb,
  );
  final ps = await openDatabase(path: dbPath);
  final db = AppDatabase(ps);
  final problems = UploadProblems(ps);
  final updateRequired = ValueNotifier(false);
  final connector = ApiConnector(
    auth: auth,
    config: config,
    problems: problems,
    updateRequired: updateRequired,
  );
  final sync = SyncStateService(
    db: ps,
    problems: problems,
    auth: auth,
    updateRequired: updateRequired,
  );

  // The sync runs while a user is logged in. A logout or a revoked session
  // deletes the local data.
  Future<void> follow(AuthStatus status) async {
    // The connector caches the PowerSync token. A token of the last user
    // downloads that user's data again.
    connector.invalidateCredentials();
    switch (status) {
      case AuthStatus.loggedIn:
        await connectSync(ps, connector);
      case AuthStatus.loggedOut:
        await disconnectSync(ps);
      case AuthStatus.failed:
        await ps.disconnect();
    }
  }

  // The steps run one after another, so that the clear of a logout ends
  // before the connect of the next login starts.
  var steps = Future<void>.value();
  void queueFollow() {
    final status = auth.status.value;
    steps = steps.then((_) => follow(status)).catchError((Object _) {});
  }

  auth.clearLocalData = () {
    steps = steps.then((_) => disconnectSync(ps)).catchError((Object _) {});
    return steps;
  };

  if (kIsWeb) await _webStart(auth, session);
  auth.status.addListener(queueFollow);
  if (session.hasUser) {
    // Offline the refresh fails and the app opens with the local data.
    if (!kIsWeb) unawaited(auth.refresh().then((_) {}, onError: (_) {}));
    queueFollow();
  }

  String? userId() => session.userId;
  final services = AppServices(
    config: config,
    auth: auth,
    tasks: TasksRepo(db, userId: userId),
    lists: ListsRepo(db, userId: userId),
    notes: NotesRepo(db),
    repeats: RepeatsRepo(db, userId: userId),
    calendar: CalendarRepo(db),
    settings: SettingsRepo(db, userId: userId),
    syncState: sync.state,
    google: GoogleApi(auth),
    apple: AppleApi(auth),
    notesApi: NotesApi(auth),
    listsApi: ListsApi(auth),
    problems: problems,
    voice: DeviceVoiceInput(),
    // The web app opens Google in the same tab. The callback comes back to it.
    openUrl: (url) => launchUrl(url, webOnlyWindowName: '_self'),
    userId: userId,
  );
  // The device time zone goes to user_settings when the row of the user
  // first syncs after the start or a login, and each time the app resumes.
  Future<void> applyTimeZone() => applyDeviceTimeZone(
    services.settings,
    () async => (await FlutterTimezone.getLocalTimezone()).identifier,
  );
  StreamSubscription<UserSettingsRow?>? timeZoneSub;
  void followTimeZone() {
    unawaited(timeZoneSub?.cancel());
    timeZoneSub = null;
    if (auth.status.value != AuthStatus.loggedIn) return;
    timeZoneSub = services.settings
        .watchSettings()
        .where((row) => row != null)
        .take(1)
        .listen((_) => unawaited(applyTimeZone()));
  }

  auth.status.addListener(followTimeZone);
  followTimeZone();
  AppLifecycleListener(
    onResume: () {
      if (auth.status.value == AuthStatus.loggedIn) {
        unawaited(applyTimeZone());
      }
    },
  );
  runApp(appRoot(services, buildRouter(services)));
}

/// The web build keeps no tokens over a reload. It finishes a login that
/// comes back to `/auth/callback`, or it asks the auth service again with
/// `prompt=none`, which leaves the page.
Future<void> _webStart(AuthClient auth, Session session) async {
  switch (takeCallback()) {
    case final OidcResult result:
      try {
        await auth.completeWebCallback(result);
      } on Object {
        // No tokens: the login screen opens, and the local data stays.
        if (session.hasUser) auth.status.value = AuthStatus.failed;
      }
    case OidcLoginRequired() || OidcCallbackFailed():
      // The local data stays, and the login screen shows the reason. No
      // new silent login starts, so the page does not loop.
      if (session.hasUser) auth.status.value = AuthStatus.failed;
    case null:
      // Offline the app opens with the local data.
      if (session.hasUser && browserOnline()) {
        unawaited(auth.login(silent: true));
      }
  }
}

/// The root widget: the services, the theme kit and the router.
Widget appRoot(AppServices services, GoRouter router) => AppScope(
  services: services,
  child: TgKitScope(
    kit: const PaperKit(),
    child: TodoGrandeApp(router: router),
  ),
);

class TodoGrandeApp extends StatelessWidget {
  const TodoGrandeApp({super.key, required this.router});

  final GoRouter router;

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    title: 'Todo Grande',
    theme: paperLightTheme(),
    darkTheme: paperDarkTheme(),
    routerConfig: router,
    debugShowCheckedModeBanner: false,
  );
}
