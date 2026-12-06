import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'app/app_scope.dart';
import 'app/config.dart';
import 'app/router.dart';

Future<void> main() => startApp();

/// Builds the services and runs the app. The integration test calls it too.
Future<void> startApp() async {
  WidgetsFlutterBinding.ensureInitialized();
  final config = await loadConfig();
  runApp(AppScope(config: config, child: TodoGrandeApp(router: buildRouter())));
}

class TodoGrandeApp extends StatelessWidget {
  const TodoGrandeApp({super.key, required this.router});

  final GoRouter router;

  @override
  Widget build(BuildContext context) =>
      MaterialApp.router(title: 'Todo Grande', routerConfig: router, debugShowCheckedModeBanner: false);
}
