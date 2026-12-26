import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../demo.dart';
import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/logo.dart';
import '../widgets/scale_strip.dart';
import '../widgets/status.dart';
import 'alerts_screen.dart';
import 'device_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tab = 0;
  StreamSubscription<String>? _notices;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final messenger = ScaffoldMessenger.of(context);
    _notices ??= AppScope.of(context).newAlerts
        .listen((message) => messenger.showSnackBar(SnackBar(content: Text(message))));
  }

  @override
  void dispose() {
    _notices?.cancel();
    super.dispose();
  }

  Future<void> _addDevice(AppState state) async {
    final fields = [for (var i = 0; i < 3; i++) TextEditingController()];
    const labels = ['Device ID', 'Claim code', 'Name'];
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Add device'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                isDemo
                    ? 'Demo spare device: ID sim-cactus, claim code CACTUS-DEMO.'
                    : 'Provisioning the device prints its ID and claim code.',
              ),
              for (var i = 0; i < 3; i++)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: TextField(
                    controller: fields[i],
                    decoration: InputDecoration(labelText: labels[i]),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              final added = await guard(context, () async {
                await state.api.call('POST', '/devices/claim', {
                  'deviceId': fields[0].text.trim(),
                  'code': fields[1].text.trim(),
                  'name': fields[2].text.trim(),
                });
                await state.refresh();
              });
              if (added && dialog.mounted) Navigator.pop(dialog);
            },
            child: const Text('Add device'),
          ),
        ],
      ),
    );
  }

  Widget _overview(AppState state) {
    if (!state.loaded) {
      return state.error == null
          ? const Center(child: CircularProgressIndicator(semanticsLabel: 'Loading'))
          : Message(
              title: state.error!,
              action: FilledButton(onPressed: state.refresh, child: const Text('Try again')),
            );
    }
    if (state.devices.isEmpty) {
      return Message(
        title: 'No devices yet',
        detail: 'Add a greenhouse controller with its ID and claim code.',
        action: FilledButton(onPressed: () => _addDevice(state), child: const Text('Add device')),
      );
    }
    return RefreshIndicator(
      onRefresh: state.refresh,
      child: ListView(padding: const EdgeInsets.all(16), children: [for (final d in state.devices) _GreenhouseCard(d)]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    const titles = ['Greenhouses', 'Alerts', 'Settings'];
    return Scaffold(
      appBar: AppBar(
        leading: const Center(child: LogoMark(size: 28)),
        title: Text(titles[_tab], style: const TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          if (_tab == 0)
            IconButton(tooltip: 'Add device', icon: const Icon(Icons.add), onPressed: () => _addDevice(state)),
          if (_tab == 1 && state.unreadAlerts > 0)
            TextButton(onPressed: () => guard(context, state.markAlertsRead), child: const Text('Mark all read')),
        ],
      ),
      body: Column(
        children: [
          const StaleBanner(),
          Expanded(child: [_overview(state), const AlertsScreen(), const SettingsScreen()][_tab]),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          const NavigationDestination(icon: Icon(Icons.roofing), label: 'Greenhouses'),
          NavigationDestination(
            icon: Badge.count(
              count: state.unreadAlerts,
              isLabelVisible: state.unreadAlerts > 0,
              child: const Icon(Icons.notifications_outlined),
            ),
            label: 'Alerts',
          ),
          const NavigationDestination(icon: Icon(Icons.tune), label: 'Settings'),
        ],
      ),
    );
  }
}

class _GreenhouseCard extends StatelessWidget {
  const _GreenhouseCard(this.device);
  final Device device;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final running = [
      for (final a in device.actuators.entries)
        if (a.value.on && device.online) a.key.label,
    ];
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () =>
            Navigator.push(context, MaterialPageRoute<void>(builder: (_) => DeviceScreen(deviceId: device.id))),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(device.name, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              DeviceTags(device),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (context, box) => Wrap(
                  spacing: 16,
                  runSpacing: 14,
                  children: [
                    for (final sensor in SensorKind.values)
                      SizedBox(width: (box.maxWidth - 16) / 2, child: _Gauge(device, sensor)),
                  ],
                ),
              ),
              if (running.isNotEmpty || device.openAlerts > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    [
                      if (running.isNotEmpty) 'Running: ${running.join(', ')}.',
                      if (device.openAlerts > 0) '${device.openAlerts} open alert${device.openAlerts == 1 ? '' : 's'}.',
                    ].join(' '),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Gauge extends StatelessWidget {
  const _Gauge(this.device, this.sensor);
  final Device device;
  final SensorKind sensor;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final reading = device.readings[sensor];
    final value = reading?.fault == null ? reading?.value : null;
    return Semantics(
      label: sensor.label,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(sensor.icon, size: 16, color: sensor.color(theme.brightness)),
              const SizedBox(width: 4),
              Text(
                reading?.fault != null ? 'Fault' : (value == null ? 'No data' : state.format(sensor, value)),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontFeatures: tabular,
                  color: reading?.fault != null
                      ? theme.colorScheme.error
                      : (device.online ? null : theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ScaleStrip(sensor: sensor, value: value, thresholds: device.thresholds[sensor] ?? const []),
        ],
      ),
    );
  }
}
