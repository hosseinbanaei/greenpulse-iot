import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class ApiException implements Exception {
  ApiException(this.message, [this.status]);
  final String message;
  final int? status;
  @override
  String toString() => message;
}

class ServerEvent {
  const ServerEvent(this.name, this.data);
  final String name;
  final Map<String, dynamic> data;
}

abstract class Api {
  String? get token;
  set token(String? value);
  Future<dynamic> call(String method, String path, [Map<String, dynamic>? body]);

  /// Live updates. Completes or errors when the connection drops.
  Stream<ServerEvent> events();
}

/// Parses a server-sent event stream. Built from transforms so that cancelling
/// takes effect at once, without waiting for the next line.
Stream<ServerEvent> parseEvents(Stream<List<int>> bytes) {
  var name = '';
  return bytes.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()).expand((line) {
    if (line.startsWith('event: ')) {
      name = line.substring(7);
    } else if (line.startsWith('data: ')) {
      final data = jsonDecode(line.substring(6));
      if (data is Map<String, dynamic>) return [ServerEvent(name, data)];
    }
    return const <ServerEvent>[];
  });
}

class HttpApi implements Api {
  HttpApi(this.baseUrl);
  final String baseUrl;
  final _client = http.Client();

  @override
  String? token;

  http.Request _request(String method, String path) {
    final request = http.Request(method, Uri.parse('$baseUrl/api$path'));
    if (token != null) request.headers['authorization'] = 'Bearer $token';
    return request;
  }

  @override
  Future<dynamic> call(String method, String path, [Map<String, dynamic>? body]) async {
    final request = _request(method, path);
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final http.Response response;
    final dynamic decoded;
    try {
      response = await http.Response.fromStream(await _client.send(request).timeout(const Duration(seconds: 10)));
      decoded = jsonDecode(response.body);
    } on Exception {
      throw ApiException('Cannot reach the server. Check the address and your connection.');
    }
    if (response.statusCode >= 400) {
      throw ApiException(
        (decoded is Map ? decoded['error'] as String? : null) ?? 'Request failed.',
        response.statusCode,
      );
    }
    return decoded;
  }

  @override
  Stream<ServerEvent> events() async* {
    final response = await _client.send(_request('GET', '/events'));
    if (response.statusCode != 200) {
      throw ApiException('Live updates unavailable.', response.statusCode);
    }
    // The server pings every 15 s; silence means the link is dead.
    yield* parseEvents(response.stream.timeout(const Duration(seconds: 40)));
  }
}
