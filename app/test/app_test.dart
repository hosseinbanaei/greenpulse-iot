import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:greenpulse/src/api.dart';
import 'package:greenpulse/src/app.dart';
import 'package:greenpulse/src/app_state.dart';
import 'package:greenpulse/src/models.dart';
import 'package:material_ui/material_ui.dart';

class FakeStore implements DeviceStore {
  FakeStore([this.token]);
  String? token;
  final values = <String, String>{};
  @override
  String? get(String key) => values[key];
  @override
  Future<void> set(String key, String? value) async => value == null ? values.remove(key) : values[key] = value;
  @override
  Future<String?> readToken() async => token;
  @override
  Future<void> writeToken(String? value) async => token = value;
}

Map<String, dynamic> device({bool online = true, bool fanOn = false, bool? pending, String? humidityFault}) => {
  'id': 'gh-1',
  'name': 'Tomato house',
  'simulated': true,
  'online': online,
  'lastSeen': DateTime.now().millisecondsSinceEpoch,
  'sampleMs': 5000,
  'openAlerts': 0,
  'readings': {
    'temperature': {'value': 24.5, 'ts': 0},
    'humidity': humidityFault == null ? {'value': 60, 'ts': 0} : {'fault': humidityFault, 'ts': 0},
  },
  'actuators': {
    'fan': {
      'on': fanOn,
      'reason': 'command',
      'pending': pending == null ? null : {'id': 'c1', 'on': pending},
    },
    'pump': {'on': false, 'reason': 'boot'},
  },
};

class FakeApi implements Api {
  Map<String, dynamic> current = device();
  bool unauthorized = false;
  final calls = <String>[];
  var stream = StreamController<ServerEvent>();

  @override
  String? token;

  @override
  Future<dynamic> call(String method, String path, [Map<String, dynamic>? body]) async {
    calls.add('$method $path ${body == null ? '' : jsonEncode(body)}'.trim());
    if (unauthorized) throw ApiException('Sign in required.', 401);
    if (path == '/auth/login') return {'token': 't'};
    if (path == '/devices') return [current];
    if (path == '/alerts') return <dynamic>[];
    if (path.endsWith('/rules')) return <dynamic>[];
    return <String, dynamic>{};
  }

  @override
  Stream<ServerEvent> events() => (stream = StreamController<ServerEvent>()).stream;

  void push(Map<String, dynamic> next) => stream.add(ServerEvent('device', next));
}

Future<AppState> launch(WidgetTester tester, FakeApi api, {String? token = 't'}) async {
  tester.view.physicalSize = const Size(400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = AppState(store: FakeStore(token), apiFactory: (_) => api);
  await state.restore();
  await tester.pumpWidget(GreenPulseApp(state: state));
  await tester.pumpAndSettle();
  addTearDown(state.dispose);
  return state;
}

Future<void> openControls(WidgetTester tester) async {
  await tester.tap(find.text('Tomato house'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Controls'));
  await tester.pumpAndSettle();
}

void main() {
  test('server-sent events are parsed and comments ignored', () async {
    final events = await parseEvents(Stream.value(utf8.encode(': ping\n\nevent: device\ndata: {"id":"a"}\n\n')))
        .toList();
    expect(events.single.name, 'device');
    expect(events.single.data['id'], 'a');
  });

  test('device JSON tolerates missing readings and actuators', () {
    final parsed = Device.fromJson({'id': 'x', 'name': 'x', 'simulated': false, 'online': false});
    expect(parsed.readings, isEmpty);
    expect(parsed.actuators[ActuatorKind.pump]!.on, isFalse);
  });

  testWidgets('signing in shows the greenhouse, labelled as simulated', (tester) async {
    final api = FakeApi();
    await launch(tester, api, token: null);
    await tester.enterText(find.byKey(const Key('email')), 'a@b.co');
    await tester.enterText(find.byKey(const Key('password')), 'long-password');
    await tester.enterText(find.byType(TextFormField).first, 'http://server');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Tomato house'), findsOneWidget);
    expect(find.text('Simulated'), findsOneWidget);
    expect(find.text('24.5 °C'), findsOneWidget);
  });

  testWidgets('a command shows waiting until the device confirms', (tester) async {
    final api = FakeApi();
    await launch(tester, api);
    await openControls(tester);
    await tester.tap(find.byKey(const Key('toggle-fan')));
    await tester.pump();
    expect(api.calls, contains('POST /devices/gh-1/commands {"actuator":"fan","on":true,"durationS":300}'));
    expect(find.textContaining('Off'), findsWidgets, reason: 'no optimistic state change');

    api.push(device(pending: true));
    await tester.pump();
    await tester.pump();
    expect(find.text('Waiting for the device to confirm on'), findsOneWidget);
    expect(find.byKey(const Key('toggle-fan')), findsNothing);

    api.push(device(fanOn: true));
    await tester.pumpAndSettle();
    expect(find.textContaining('Running'), findsOneWidget);
  });

  testWidgets('controls are disabled and state unknown while the device is offline', (tester) async {
    final api = FakeApi()..current = device(online: false, fanOn: true);
    await launch(tester, api);
    await openControls(tester);
    expect(find.text('Unknown while offline'), findsNWidgets(2));
    expect(tester.widget<FilledButton>(find.byKey(const Key('toggle-fan'))).onPressed, isNull);
  });

  testWidgets('a faulty sensor is reported instead of a number', (tester) async {
    await launch(tester, FakeApi()..current = device(humidityFault: 'no_response'));
    expect(find.text('Fault'), findsOneWidget);
  });

  testWidgets('a dropped stream warns about stale data, then reconnects', (tester) async {
    final api = FakeApi();
    final state = await launch(tester, api);
    unawaited(api.stream.close());
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Reconnecting'), findsOneWidget);
    expect(state.live, isFalse);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.textContaining('Reconnecting'), findsNothing);
  });

  testWidgets('an expired session returns to sign-in', (tester) async {
    final api = FakeApi();
    final state = await launch(tester, api);
    api.unauthorized = true;
    await state.refresh();
    await tester.pumpAndSettle();
    expect(find.text('Sign in'), findsOneWidget);
    expect(state.signedIn, isFalse);
  });

  testWidgets('the main screens meet the contrast, label and tap-target guidelines', (tester) async {
    final semantics = tester.ensureSemantics();
    Future<void> check(String screen) async {
      for (final guideline in [textContrastGuideline, labeledTapTargetGuideline, androidTapTargetGuideline]) {
        await expectLater(tester, meetsGuideline(guideline), reason: screen);
      }
    }

    await launch(tester, FakeApi());
    await check('greenhouses');
    await openControls(tester);
    await check('controls');
    semantics.dispose();
  });

  testWidgets('the sign-in screen meets the same guidelines', (tester) async {
    final semantics = tester.ensureSemantics();
    await launch(tester, FakeApi(), token: null);
    for (final guideline in [textContrastGuideline, labeledTapTargetGuideline, androidTapTargetGuideline]) {
      await expectLater(tester, meetsGuideline(guideline));
    }
    semantics.dispose();
  });
}
