import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../data/auth/auth_client.dart';
import '../ui/screens/calendar_screen.dart';
import '../ui/screens/invite_screen.dart';
import '../ui/screens/lists_screen.dart';
import '../ui/screens/login_screen.dart';
import '../ui/screens/note_screen.dart';
import '../ui/screens/notes_screen.dart';
import '../ui/screens/settings_screen.dart';
import '../ui/screens/sync_problems_screen.dart';
import '../ui/screens/today_screen.dart';
import '../ui/shell.dart';
import 'app_scope.dart';

/// The paths of the app. The web build uses hash URLs (the Flutter default),
/// so `/#/today` opens Today.
abstract final class Routes {
  static const login = '/login';
  static const invite = '/invite';
  static const today = '/today';
  static const calendar = '/calendar';
  static const notes = '/notes';
  static const lists = '/lists';
  static const settings = '/settings';
  static const syncProblems = '/sync-problems';
  static String note(String id) => '/notes/$id';
  static String task(String id) => '/task/$id';
}

GoRouter buildRouter(AppServices s, {String initialLocation = Routes.today}) =>
    GoRouter(
      initialLocation: initialLocation,
      refreshListenable: s.auth.status,
      redirect: (context, state) {
        final open =
            state.matchedLocation == Routes.login ||
            state.matchedLocation == Routes.invite;
        final loggedOut = s.auth.status.value == AuthStatus.loggedOut;
        if (loggedOut && !open) return Routes.login;
        if (!loggedOut && state.matchedLocation == Routes.login)
          return Routes.today;
        return null;
      },
      routes: [
        GoRoute(
          path: Routes.login,
          builder: (context, _) => LoginScreen(
            auth: s.auth,
            onLoggedIn: () => context.go(Routes.today),
          ),
        ),
        GoRoute(
          path: Routes.invite,
          builder: (context, state) => InviteScreen(
            auth: s.auth,
            token: state.uri.queryParameters['token'] ?? '',
            onDone: () => context.go(Routes.today),
          ),
        ),
        ShellRoute(
          builder: (_, state, child) =>
              Shell(location: state.matchedLocation, child: child),
          routes: [
            // ?date=YYYY-MM-DD shows another day.
            GoRoute(
              path: Routes.today,
              builder: (_, state) => TodayScreen(
                key: ValueKey('today-${state.uri.query}'),
                date: state.uri.queryParameters['date'],
              ),
            ),
            // ?view=day|week|month&date=YYYY-MM-DD
            GoRoute(
              path: Routes.calendar,
              builder: (_, state) => CalendarScreen(
                view: state.uri.queryParameters['view'],
                date: state.uri.queryParameters['date'],
              ),
            ),
            GoRoute(
              path: Routes.notes,
              // ?tag=travel filters by a tag. ?new=1 makes a new note.
              builder: (_, state) => NotesScreen(
                key: ValueKey('notes-${state.uri.query}'),
                tag: state.uri.queryParameters['tag'],
                createNew: state.uri.queryParameters['new'] == '1',
              ),
              routes: [
                GoRoute(
                  path: ':id',
                  builder: (_, state) => NoteScreen(
                    noteId: state.pathParameters['id']!,
                    edit: state.uri.queryParameters['edit'] == '1',
                  ),
                ),
              ],
            ),
            GoRoute(path: Routes.lists, builder: (_, _) => const ListsScreen()),
            GoRoute(
              path: Routes.settings,
              // ?google=connected or ?google=error&reason=... after the Google consent page.
              builder: (_, state) => KeyedSubtree(
                key: ValueKey('page-settings-${state.uri.query}'),
                child: SettingsScreen(
                  googleResult: state.uri.queryParameters['google'],
                  googleReason: state.uri.queryParameters['reason'],
                ),
              ),
            ),
            GoRoute(
              path: Routes.syncProblems,
              builder: (_, _) => const SyncProblemsScreen(),
            ),
            // The task sheet opens over Today.
            GoRoute(
              path: '/task/:id',
              builder: (_, state) =>
                  TodayScreen(openTaskId: state.pathParameters['id']),
            ),
          ],
        ),
      ],
    );
