import 'package:http/http.dart' as http;

import 'session.dart';

SecureStore platformStore() => const FlutterSecureStore();

/// The HTTP client of the native builds.
http.Client platformHttpClient() => http.Client();
