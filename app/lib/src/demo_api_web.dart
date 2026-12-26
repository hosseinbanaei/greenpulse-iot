import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'api.dart';

@JS('greenpulseDemo.call')
external JSPromise<JSString> _call(String method, String path, String? token, String? body);

@JS('greenpulseDemo.events')
external JSPromise<JSFunction> _events(String? token, JSFunction onChunk, JSFunction onEnd);

@JS('location.reload')
external void _reload();
void resetDemo() => _reload();

Api createDemoApi(String baseUrl) => _DemoApi();

class _DemoApi implements Api {
  @override
  String? token;

  @override
  Future<dynamic> call(String method, String path, [Map<String, dynamic>? body]) async {
    final reply = (await _call(method, path, token, body == null ? null : jsonEncode(body)).toDart).toDart;
    final decoded = jsonDecode(reply) as Map<String, dynamic>;
    final status = decoded['status'] as int;
    final result = jsonDecode(decoded['body'] as String);
    if (status >= 400) {
      throw ApiException((result is Map ? result['error'] as String? : null) ?? 'Request failed.', status);
    }
    return result;
  }

  @override
  Stream<ServerEvent> events() {
    JSFunction? close;
    var cancelled = false;
    late final StreamController<List<int>> bytes;
    bytes = StreamController<List<int>>(
      onListen: () async {
        final opened = await _events(
          token,
          ((JSString chunk) => bytes.add(utf8.encode(chunk.toDart))).toJS,
          (() => bytes.addError(ApiException('Live updates unavailable.', 401))).toJS,
        ).toDart;
        if (cancelled) {
          opened.callAsFunction();
        } else {
          close = opened;
        }
      },
      onCancel: () {
        cancelled = true;
        close?.callAsFunction();
      },
    );
    return parseEvents(bytes.stream);
  }
}
