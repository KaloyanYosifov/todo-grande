import 'package:flutter/widgets.dart';

import 'config.dart';

/// Holds the services of the app. They live as long as the app, so this never
/// notifies.
class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.config, required super.child});

  final AppConfig config;

  static AppScope of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'No AppScope above this context');
    return scope!;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) => false;
}
