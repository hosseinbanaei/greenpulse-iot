/// The browser demo: built with `--dart-define=DEMO=true`, it talks to a backend that runs in
/// the page (backend/demo) instead of a server.
library;

export 'demo_api_stub.dart' if (dart.library.js_interop) 'demo_api_web.dart';

const isDemo = bool.fromEnvironment('DEMO');
const demoEmail = 'demo@greenpulse.local';
const demoPassword = 'greenpulse-demo';
