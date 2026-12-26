import 'package:material_ui/material_ui.dart';

import '../app.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Temperature unit'),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'C', label: Text('Celsius')),
            ButtonSegment(value: 'F', label: Text('Fahrenheit')),
          ],
          selected: {state.fahrenheit ? 'F' : 'C'},
          onSelectionChanged: (s) => state.setPreference('unit', s.first),
        ),
        const Padding(
          padding: EdgeInsets.only(top: 4, bottom: 20),
          child: Text('Rule thresholds are entered in Celsius.'),
        ),
        const Text('Appearance'),
        const SizedBox(height: 8),
        SegmentedButton<ThemeMode>(
          segments: const [
            ButtonSegment(value: ThemeMode.system, label: Text('System')),
            ButtonSegment(value: ThemeMode.light, label: Text('Light')),
            ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
          ],
          selected: {state.themeMode},
          onSelectionChanged: (s) => state.setPreference('theme', s.first.name),
        ),
        const SizedBox(height: 24),
        Card(
          child: ListTile(title: const Text('Server'), subtitle: Text(state.serverUrl)),
        ),
        OutlinedButton(onPressed: state.signOut, child: const Text('Sign out')),
      ],
    );
  }
}
