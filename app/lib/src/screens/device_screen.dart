import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/actuator_card.dart';
import '../widgets/scale_strip.dart';
import '../widgets/status.dart';
import 'device_settings_screen.dart';
import 'rule_editor.dart';
import 'sensor_screen.dart';

class DeviceScreen extends StatefulWidget {
  const DeviceScreen({super.key, required this.deviceId});
  final String deviceId;
  @override
  State<DeviceScreen> createState() => _DeviceScreenState();
}

class _DeviceScreenState extends State<DeviceScreen> {
  List<Rule>? _rules;
  int _seen = -1;

  Future<void> _loadRules() async {
    final state = AppScope.of(context);
    await guard(context, () async {
      final list = await state.api.call('GET', '/devices/${widget.deviceId}/rules') as List;
      if (mounted) {
        setState(() => _rules = [for (final r in list) Rule.fromJson(r as Map<String, dynamic>)]);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final revision = AppScope.of(context).revision;
    if (revision != _seen) {
      _seen = revision;
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _loadRules() : null);
    }
  }

  Future<void> _edit(Rule? rule) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => RuleEditor(deviceId: widget.deviceId, rule: rule),
      ),
    );
    if (mounted) await _loadRules();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final device = state.device(widget.deviceId);
    if (device == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Message(title: 'This device is no longer on your account.'),
      );
    }
    final rules = _rules ?? [];

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(device.name),
          actions: [
            IconButton(
              tooltip: 'Device settings',
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => DeviceSettingsScreen(deviceId: device.id)),
              ),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Live'),
              Tab(text: 'Controls'),
              Tab(text: 'Automation'),
            ],
          ),
        ),
        floatingActionButton: _AddRuleButton(onPressed: () => _edit(null)),
        body: Column(
          children: [
            const StaleBanner(),
            Expanded(
              child: TabBarView(
                children: [
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Padding(padding: const EdgeInsets.only(bottom: 12), child: DeviceTags(device)),
                      for (final sensor in SensorKind.values) _SensorTile(device: device, sensor: sensor, state: state),
                    ],
                  ),
                  ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Padding(padding: const EdgeInsets.only(bottom: 12), child: DeviceTags(device)),
                      for (final kind in ActuatorKind.values) ActuatorCard(device: device, kind: kind),
                      const Text(
                        'The device enforces its own run-time limits and rest periods, even without a connection.',
                      ),
                    ],
                  ),
                  ListView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
                    children: [
                      if (_rules == null)
                        const Center(child: CircularProgressIndicator(semanticsLabel: 'Loading rules')),
                      if (_rules != null && rules.isEmpty)
                        const Message(title: 'No rules', detail: 'Add a rule to automate equipment or raise alerts.'),
                      for (final rule in rules)
                        Card(
                          child: SwitchListTile(
                            value: rule.enabled,
                            onChanged: (on) async {
                              await guard(context, () async {
                                await state.api.call('PUT', '/devices/${device.id}/rules/${rule.id}', {
                                  ...rule.toJson(),
                                  'enabled': on,
                                });
                              });
                              await _loadRules();
                            },
                            title: Text(rule.name),
                            subtitle: Text(describeRule(state, rule)),
                            secondary: IconButton(
                              tooltip: 'Edit ${rule.name}',
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () => _edit(rule),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String describeRule(AppState state, Rule rule) {
  final when = '${rule.sensor.label} ${rule.above ? 'above' : 'below'} ${state.format(rule.sensor, rule.threshold)}';
  final then = rule.actuator == null ? 'raise an alert' : 'run the ${rule.actuator!.name} (up to ${rule.runSeconds} s)';
  return 'When ${when.toLowerCase()}, $then.';
}

/// The add button belongs to the Automation tab only.
class _AddRuleButton extends StatelessWidget {
  const _AddRuleButton({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tabs = DefaultTabController.of(context);
    return ListenableBuilder(
      listenable: tabs,
      builder: (context, _) => tabs.index == 2
          ? FloatingActionButton.extended(
              onPressed: onPressed,
              icon: const Icon(Icons.add),
              label: const Text('Add rule'),
            )
          : const SizedBox.shrink(),
    );
  }
}

class _SensorTile extends StatelessWidget {
  const _SensorTile({required this.device, required this.sensor, required this.state});
  final Device device;
  final SensorKind sensor;
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reading = device.readings[sensor];
    final thresholds = device.thresholds[sensor] ?? const <double>[];
    final stale = !device.online || reading?.fault != null;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => SensorScreen(deviceId: device.id, sensor: sensor, thresholds: thresholds),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(sensor.icon, size: 18, color: sensor.color(theme.brightness)),
                  const SizedBox(width: 6),
                  Expanded(child: Text(sensor.label)),
                  const Icon(Icons.show_chart, size: 18),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                reading?.fault != null
                    ? 'Sensor fault'
                    : reading?.value == null
                    ? 'No data yet'
                    : state.format(sensor, reading!.value!),
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: tabular,
                  color: reading?.fault != null
                      ? theme.colorScheme.error
                      : (stale ? theme.colorScheme.onSurfaceVariant : null),
                ),
              ),
              const SizedBox(height: 8),
              ScaleStrip(sensor: sensor, value: reading?.fault != null ? null : reading?.value, thresholds: thresholds),
              if (stale && reading?.at != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    reading!.fault != null ? reading.fault!.replaceAll('_', ' ') : 'Last reading ${ago(reading.at!)}',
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
