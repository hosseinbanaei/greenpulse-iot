import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'demo.dart';
import 'screens/home_screen.dart';
import 'screens/sign_in_screen.dart';
import 'theme.dart';

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);
  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

class GreenPulseApp extends StatelessWidget {
  const GreenPulseApp({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => AppScope(
      state: state,
      child: MaterialApp(
        title: 'GreenPulse',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: state.themeMode,
        // Pushed screens are dropped with the session.
        key: ValueKey(state.signedIn),
        home: state.signedIn ? const HomeScreen() : const SignInScreen(),
        builder: (context, child) => ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: isDemo ? _DemoFrame(child: child!) : child,
            ),
          ),
        ),
      ),
    ),
  );
}

/// Says plainly that nothing here is real, and offers a fresh start.
class _DemoFrame extends StatelessWidget {
  const _DemoFrame({required this.child});
  final Widget child;

  @override
  // Laid out upwards so that the banner is painted after the app: a route hides the
  // semantics of everything painted before it.
  Widget build(BuildContext context) => Column(
    verticalDirection: VerticalDirection.up,
    children: [
      Expanded(child: child),
      Material(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: const SafeArea(
          bottom: false,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Browser demo: the backend and the greenhouses are simulated on your device.',
                    style: TextStyle(fontSize: 12.5),
                  ),
                ),
                TextButton(onPressed: resetDemo, child: Text('Reset demo')),
              ],
            ),
          ),
        ),
      ),
    ],
  );
}
