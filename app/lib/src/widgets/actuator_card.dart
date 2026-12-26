import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../models.dart';
import 'status.dart';

/// Shows the state the device reported. A request in flight is shown as waiting,
/// never as done.
class ActuatorCard extends StatelessWidget {
  const ActuatorCard({super.key, required this.device, required this.kind});
  final Device device;
  final ActuatorKind kind;

  static const _reasons = {
    'boot': 'since start-up',
    'command': 'by command',
    'timer': 'run time finished',
    'safety_limit': 'stopped at safety limit',
    'failsafe': 'local heat failsafe',
    'unknown': 'no report yet',
  };

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final actuator = device.actuators[kind]!;
    final waiting = actuator.pendingOn;

    final String status;
    if (!device.online) {
      status = 'Unknown while offline';
    } else if (waiting != null) {
      status = 'Waiting for the device to confirm ${waiting ? 'on' : 'off'}';
    } else {
      final left = actuator.on && actuator.remainingS != null ? ', up to ${actuator.remainingS} s left' : '';
      status = '${actuator.on ? 'Running' : 'Off'}, ${_reasons[actuator.reason] ?? actuator.reason}$left';
    }

    Future<void> send(bool on) => guard(context, () async {
      await state.api.call('POST', '/devices/${device.id}/commands', {
        'actuator': kind.name,
        'on': on,
        if (on) 'durationS': kind == ActuatorKind.pump ? 20 : 300,
      });
    });

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  kind.icon,
                  color: actuator.on && device.online ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(kind.label, style: theme.textTheme.titleMedium),
                      Text(status, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                if (waiting != null)
                  const SizedBox.square(
                    dimension: 24,
                    child: CircularProgressIndicator(strokeWidth: 3, semanticsLabel: 'Waiting'),
                  )
                else
                  FilledButton.tonal(
                    key: Key('toggle-${kind.name}'),
                    onPressed: device.online && state.live ? () => send(!actuator.on) : null,
                    child: Text(actuator.on ? 'Turn off' : (kind == ActuatorKind.pump ? 'Water 20 s' : 'Run 5 min')),
                  ),
              ],
            ),
            if (actuator.overrideUntil != null && actuator.overrideUntil!.isAfter(DateTime.now()))
              Row(
                children: [
                  const Expanded(child: Text('Manual control: automation is paused.')),
                  TextButton(
                    onPressed: () => guard(context, () async {
                      await state.api.call('DELETE', '/devices/${device.id}/override/${kind.name}');
                    }),
                    child: const Text('Resume automation'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
