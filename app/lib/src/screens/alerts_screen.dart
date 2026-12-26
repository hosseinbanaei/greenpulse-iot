import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../widgets/status.dart';

class AlertsScreen extends StatelessWidget {
  const AlertsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    if (state.alerts.isEmpty) {
      return const Message(title: 'No alerts', detail: 'Problems and unusual readings will appear here.');
    }
    return RefreshIndicator(
      onRefresh: state.refresh,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final alert in state.alerts)
            Card(
              child: ListTile(
                leading: Icon(
                  switch (alert.severity) {
                    'critical' => Icons.error_outline,
                    'warning' => Icons.warning_amber,
                    _ => Icons.info_outline,
                  },
                  color: alert.severity == 'critical' ? scheme.error : scheme.primary,
                  semanticLabel: alert.severity,
                ),
                title: Text(
                  alert.message,
                  style: TextStyle(fontWeight: alert.readAt == null ? FontWeight.w700 : FontWeight.w400),
                ),
                subtitle: Text(
                  '${alert.deviceName}, ${ago(alert.openedAt)}. ${alert.resolvedAt == null ? 'Still active.' : 'Ended.'}',
                ),
              ),
            ),
        ],
      ),
    );
  }
}
