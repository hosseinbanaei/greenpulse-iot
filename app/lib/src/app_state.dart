import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

/// Persistent settings. The session token goes to secure storage.
abstract class DeviceStore {
  static Future<DeviceStore> open() async => _PlatformStore(await SharedPreferences.getInstance());
  String? get(String key);
  Future<void> set(String key, String? value);
  Future<String?> readToken();
  Future<void> writeToken(String? token);
}

class _PlatformStore implements DeviceStore {
  _PlatformStore(this._prefs);
  final SharedPreferences _prefs;
  static const _secure = FlutterSecureStorage();

  @override
  String? get(String key) => _prefs.getString(key);
  @override
  Future<void> set(String key, String? value) async =>
      value == null ? await _prefs.remove(key) : await _prefs.setString(key, value);
  @override
  Future<String?> readToken() => _secure.read(key: 'token');
  @override
  Future<void> writeToken(String? token) =>
      token == null ? _secure.delete(key: 'token') : _secure.write(key: 'token', value: token);
}

class AppState extends ChangeNotifier {
  AppState({required this.store, required this.apiFactory});

  final DeviceStore store;
  final Api Function(String baseUrl) apiFactory;

  Api? _api;
  Api get api => _api!;
  bool get signedIn => _api?.token != null;

  List<Device> devices = [];
  List<Alert> alerts = [];
  bool loaded = false;

  /// Whether the live stream is connected. When false, shown data may be stale.
  bool live = false;
  String? error;

  /// Bumps when rules, commands or history may have changed.
  int revision = 0;

  final _newAlerts = StreamController<String>.broadcast();
  Stream<String> get newAlerts => _newAlerts.stream;

  StreamSubscription<ServerEvent>? _events;
  Timer? _retry;
  int _failures = 0;
  int _session = 0;

  String get serverUrl =>
      store.get('server') ?? (Uri.base.scheme.startsWith('http') ? Uri.base.origin : 'http://10.0.2.2:8787');
  bool get fahrenheit => store.get('unit') == 'F';
  ThemeMode get themeMode => ThemeMode.values.asNameMap()[store.get('theme')] ?? ThemeMode.system;
  int get unreadAlerts => alerts.where((a) => a.readAt == null).length;

  Device? device(String id) => devices.where((d) => d.id == id).firstOrNull;

  String format(SensorKind sensor, double value, {bool withUnit = true}) {
    final convert = sensor == SensorKind.temperature && fahrenheit;
    final shown = convert ? value * 9 / 5 + 32 : value;
    return '${shown.toStringAsFixed(1)}${withUnit ? (convert ? ' °F' : ' ${sensor.unit}') : ''}';
  }

  Future<void> setPreference(String key, String value) async {
    await store.set(key, value);
    notifyListeners();
  }

  Future<void> restore() async {
    final token = await store.readToken();
    if (token == null) return;
    _api = apiFactory(serverUrl)..token = token;
    _connect();
  }

  Future<void> signIn(String server, String email, String password, {bool register = false}) async {
    final url = server.trim().replaceFirst(RegExp(r'/+$'), '');
    final candidate = apiFactory(url);
    final result = await candidate.call('POST', '/auth/${register ? 'register' : 'login'}', {
      'email': email,
      'password': password,
    });
    candidate.token = (result as Map<String, dynamic>)['token'] as String;
    await store.set('server', url);
    await store.writeToken(candidate.token);
    _api = candidate;
    notifyListeners();
    _connect();
  }

  Future<void> signOut() async {
    try {
      await _api?.call('POST', '/auth/logout');
    } on ApiException {
      // The local session is dropped regardless.
    }
    await _clearSession();
  }

  Future<void> _clearSession() async {
    _session++;
    _retry?.cancel();
    // Not awaited: a stalled socket must not block reconnecting or signing out.
    unawaited(_events?.cancel());
    _api = null;
    devices = [];
    alerts = [];
    loaded = live = false;
    error = null;
    await store.writeToken(null);
    notifyListeners();
  }

  Future<void> refresh() async {
    final session = _session;
    try {
      final results = await Future.wait([api.call('GET', '/devices'), api.call('GET', '/alerts')]);
      if (session != _session) return;
      devices = [for (final d in results[0] as List) Device.fromJson(d as Map<String, dynamic>)];
      alerts = [for (final a in results[1] as List) Alert.fromJson(a as Map<String, dynamic>)];
      loaded = true;
      error = null;
      revision++;
    } on ApiException catch (e) {
      if (session != _session) return;
      if (e.status == 401) return _clearSession();
      error = e.message;
    }
    notifyListeners();
  }

  /// Opens the live stream, then loads a snapshot; reconnects with backoff.
  Future<void> _connect() async {
    final session = _session;
    _retry?.cancel();
    // Not awaited: a stalled socket must not block reconnecting or signing out.
    unawaited(_events?.cancel());
    if (session != _session || _api == null) return;

    void lost([Object? _]) {
      if (session != _session) return;
      live = false;
      notifyListeners();
      _retry?.cancel();
      _retry = Timer(Duration(seconds: (1 << _failures.clamp(0, 4))), _connect);
      _failures++;
    }

    _events = api.events().listen(_onEvent, onError: lost, onDone: lost, cancelOnError: true);
    await refresh();
    if (session != _session) return;
    live = error == null;
    if (live) _failures = 0;
    notifyListeners();
  }

  void _onEvent(ServerEvent event) {
    live = true;
    if (event.name == 'device') {
      final next = Device.fromJson(event.data);
      devices = [for (final d in devices) d.id == next.id ? next : d];
      notifyListeners();
      return;
    }
    if (event.name == 'alert' && event.data['message'] is String) {
      _newAlerts.add(event.data['message'] as String);
    }
    if (event.name == 'command' && event.data['status'] == 'rejected') {
      _newAlerts.add('The device refused the command: ${event.data['reason']}.');
    }
    if (event.name == 'command' && event.data['status'] == 'timeout') {
      _newAlerts.add('No confirmation from the device. Its actual state is unknown.');
    }
    refresh();
  }

  Future<void> markAlertsRead() async {
    await api.call('POST', '/alerts/read');
    await refresh();
  }

  @override
  void dispose() {
    _session++;
    _retry?.cancel();
    _events?.cancel();
    _newAlerts.close();
    super.dispose();
  }
}
