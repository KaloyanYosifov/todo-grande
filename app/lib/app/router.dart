import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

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

/// A screen that a later task replaces.
class _Pending extends StatelessWidget {
  const _Pending(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Center(child: Text(title));
}

GoRouter buildRouter() => GoRouter(
  initialLocation: Routes.today,
  routes: [
    GoRoute(path: Routes.login, builder: (_, _) => const _Pending('Log in')),
    GoRoute(path: Routes.invite, builder: (_, _) => const _Pending('Invite')),
    ShellRoute(
      builder: (_, _, child) => child,
      routes: [
        GoRoute(path: Routes.today, builder: (_, _) => const _Pending('Today')),
        // ?view=day|week|month&date=YYYY-MM-DD
        GoRoute(path: Routes.calendar, builder: (_, _) => const _Pending('Calendar')),
        GoRoute(
          path: Routes.notes,
          builder: (_, _) => const _Pending('Notes'),
          routes: [GoRoute(path: ':id', builder: (_, s) => _Pending('Note ${s.pathParameters['id']}'))],
        ),
        GoRoute(path: Routes.lists, builder: (_, _) => const _Pending('Lists')),
        GoRoute(path: Routes.settings, builder: (_, _) => const _Pending('Settings')),
        GoRoute(path: Routes.syncProblems, builder: (_, _) => const _Pending('Sync problems')),
        // The task sheet opens over the shell.
        GoRoute(path: '/task/:id', builder: (_, s) => _Pending('Task ${s.pathParameters['id']}')),
      ],
    ),
  ],
);
