import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../models.dart';
import '../widgets/status.dart';

class DeviceSettingsScreen extends StatelessWidget {
  const DeviceSettingsScreen({super.key, required this.deviceId});
  final String deviceId;

  static const _intervals = {1000: '1 s', 5000: '5 s', 30000: '30 s', 300000: '5 min'};

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final device = state.device(deviceId);
    if (device == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Message(title: 'Device removed.'),
      );
    }
    final path = '/devices/$deviceId';

    Future<void> rename() async {
      final name = TextEditingController(text: device.name);
      final result = await showDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Rename device'),
          content: TextField(controller: name, maxLength: 80, autofocus: true),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialog, name.text.trim()), child: const Text('Rename')),
          ],
        ),
      );
      if (result != null && result.isNotEmpty && context.mounted) {
        await guard(context, () async => await state.api.call('PATCH', path, {'name': result}));
      }
    }

    Future<void> remove() async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text('Remove ${device.name}?'),
          content: const Text('Its history, rules and alerts are deleted permanently.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Remove device')),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      final navigator = Navigator.of(context);
      if (await guard(context, () async => await state.api.call('DELETE', path))) {
        navigator.popUntil((r) => r.isFirst);
        await state.refresh();
      }
    }

    void simulate(Map<String, dynamic> body) =>
        guard(context, () async => await state.api.call('POST', '$path/simulate', body));

    return Scaffold(
      appBar: AppBar(title: const Text('Device settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DeviceTags(device),
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                ListTile(
                  title: const Text('Name'),
                  subtitle: Text(device.name),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: rename,
                ),
                ListTile(title: const Text('Device ID'), subtitle: Text(device.id)),
                ListTile(title: const Text('Firmware'), subtitle: Text(device.firmware ?? 'Not reported')),
                ListTile(
                  title: const Text('Sampling interval'),
                  trailing: DropdownButton<int>(
                    value: _intervals.containsKey(device.sampleMs) ? device.sampleMs : null,
                    hint: Text('${device.sampleMs / 1000} s'),
                    items: [for (final i in _intervals.entries) DropdownMenuItem(value: i.key, child: Text(i.value))],
                    onChanged: (ms) =>
                        guard(context, () async => await state.api.call('PATCH', path, {'sampleMs': ms})),
                  ),
                ),
              ],
            ),
          ),
          if (device.simulated) ...[
            Text('Simulation lab', style: Theme.of(context).textTheme.titleMedium),
            const Text('Change the simulated greenhouse to see how the system reacts.'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(onPressed: () => simulate({'temperature': 36}), child: const Text('Heat wave')),
                OutlinedButton(onPressed: () => simulate({'soil': 22}), child: const Text('Dry the soil')),
                OutlinedButton(
                  onPressed: () => simulate({'offlineSeconds': 20}),
                  child: const Text('Drop network 20 s'),
                ),
                for (final sensor in SensorKind.values)
                  FilterChip(
                    label: Text('Break ${sensor.name} sensor'),
                    selected: device.readings[sensor]?.fault != null,
                    onSelected: (broken) => simulate({'sensor': sensor.name, 'broken': broken}),
                  ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          TextButton(
            onPressed: remove,
            child: Text('Remove device', style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        ],
      ),
    );
  }
}
