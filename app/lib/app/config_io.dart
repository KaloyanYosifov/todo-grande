import 'config.dart';

/// The native builds read the URLs from the `--dart-define` values.
Future<AppConfig> loadConfig() async => AppConfig.fromDefines();
