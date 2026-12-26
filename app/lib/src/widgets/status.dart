import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../models.dart';

/// Connectivity and provenance, always in words as well as colour.
class DeviceTags extends StatelessWidget {
  const DeviceTags(this.device, {super.key});
  final Device device;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        _Tag(
          icon: device.online ? Icons.sensors : Icons.sensors_off,
          text: device.online
              ? 'Online'
              : 'Offline${device.lastSeen == null ? '' : ', last seen ${ago(device.lastSeen!)}'}',
          color: device.online ? scheme.primary : scheme.error,
        ),
        if (device.simulated)
          _Tag(icon: Icons.science_outlined, text: 'Simulated', color: scheme.onSurfaceVariant, outlined: true),
      ],
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.icon, required this.text, required this.color, this.outlined = false});
  final IconData icon;
  final String text;
  final Color color;
  final bool outlined;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(6),
      color: outlined ? null : color.withValues(alpha: 0.12),
      border: outlined ? Border.all(color: color.withValues(alpha: 0.6)) : null,
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(text, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color)),
        ),
      ],
    ),
  );
}

/// Shown when the live stream is down, so old numbers are not mistaken for current ones.
class StaleBanner extends StatelessWidget {
  const StaleBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.live || !state.loaded) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.errorContainer,
      child: ListTile(
        dense: true,
        leading: Icon(Icons.cloud_off, color: scheme.onErrorContainer),
        title: Text('Reconnecting. Showing the last received data.', style: TextStyle(color: scheme.onErrorContainer)),
      ),
    );
  }
}

class Message extends StatelessWidget {
  const Message({super.key, required this.title, this.detail, this.action});
  final String title;
  final String? detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
          if (detail != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(detail!, textAlign: TextAlign.center),
            ),
          if (action != null) Padding(padding: const EdgeInsets.only(top: 16), child: action),
        ],
      ),
    ),
  );
}

String ago(DateTime at) {
  final d = DateTime.now().difference(at);
  if (d.inSeconds < 60) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

/// Runs a server action and reports failure where the user is looking.
Future<bool> guard(BuildContext context, Future<void> Function() action) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
    return true;
  } on Exception catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('$e')));
    return false;
  }
}
