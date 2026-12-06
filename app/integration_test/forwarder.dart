import 'dart:async';
import 'dart:io';

/// Forwards HTTP requests from 127.0.0.1 to a server of the e2e stack. [stop]
/// makes the server unreachable for the app, and [start] brings it back on
/// the same port. The sandboxed macOS app cannot run docker, so the test
/// goes offline this way. Copied from my-player.
class GatewayForwarder {
  GatewayForwarder._(this._target, this._port);

  final Uri _target;
  int _port;
  HttpServer? _server;
  HttpClient? _client;

  // The server listens on IPv4 only, and localhost can resolve to ::1 first.
  String get url => 'http://127.0.0.1:$_port';

  static Future<GatewayForwarder> open(Uri target) async {
    final f = GatewayForwarder._(target, 0);
    await f.start();
    return f;
  }

  Future<void> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, _port);
    _port = server.port;
    _server = server;
    final client = HttpClient()..autoUncompress = false;
    _client = client;
    server.listen((request) => _forward(request, client));
  }

  Future<void> _forward(HttpRequest request, HttpClient client) async {
    final response = request.response;
    try {
      final out = await client.openUrl(
        request.method,
        _target.replace(
          path: request.uri.path,
          query: request.uri.hasQuery ? request.uri.query : null,
        ),
      );
      out.followRedirects = false;
      request.headers.forEach((name, values) {
        if (name == HttpHeaders.hostHeader) return;
        for (final v in values) {
          out.headers.add(name, v, preserveHeaderCase: true);
        }
      });
      await out.addStream(request);
      final back = await out.close();
      response.statusCode = back.statusCode;
      response.headers.clear();
      back.headers.forEach((name, values) {
        if (name == HttpHeaders.transferEncodingHeader) return;
        for (final v in values) {
          response.headers.add(name, v);
        }
      });
      // clear() also removes the chunked flag, and a body with no length then never ends.
      response.headers.chunkedTransferEncoding = back.contentLength < 0;
      // PowerSync streams the sync lines, so each chunk goes on at once.
      response.bufferOutput = false;
      await response.addStream(back);
    } catch (_) {
      response.statusCode = HttpStatus.badGateway;
    }
    await response.close().catchError((_) {});
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _client?.close(force: true);
    _server = null;
    _client = null;
  }
}
