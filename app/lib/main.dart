import 'package:material_ui/material_ui.dart';

import 'src/api.dart';
import 'src/app_state.dart';
import 'src/app.dart';
import 'src/demo.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState(store: await DeviceStore.open(), apiFactory: isDemo ? createDemoApi : HttpApi.new);
  await state.restore();
  runApp(GreenPulseApp(state: state));
}
