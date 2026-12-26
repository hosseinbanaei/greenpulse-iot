import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../models.dart';
import '../widgets/history_chart.dart';
import '../widgets/status.dart';

class SensorScreen extends StatefulWidget {
  const SensorScreen({super.key, required this.deviceId, required this.sensor, this.thresholds = const []});
  final String deviceId;
  final SensorKind sensor;
  final List<double> thresholds;
  @override
  State<SensorScreen> createState() => _SensorScreenState();
}

class _SensorScreenState extends State<SensorScreen> {
  static const _ranges = {1: '1 h', 24: '24 h', 168: '7 days'};
  int _hours = 24;
  Future<List<HistoryPoint>>? _history;

  Future<List<HistoryPoint>> _load() async {
    final list = await AppScope.of(
      context,
    ).api.call('GET', '/devices/${widget.deviceId}/history?sensor=${widget.sensor.name}&hours=$_hours') as List;
    return [for (final p in list) HistoryPoint.fromJson(p as Map<String, dynamic>)];
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final theme = Theme.of(context);
    final sensor = widget.sensor;
    final reading = state.device(widget.deviceId)?.readings[sensor];
    _history ??= _load();

    return Scaffold(
      appBar: AppBar(
        title: Text(sensor.label),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: () => setState(() => _history = _load()),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            reading?.value != null && reading?.fault == null
                ? state.format(sensor, reading!.value!)
                : 'No current reading',
            style: theme.textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          SegmentedButton<int>(
            segments: [for (final r in _ranges.entries) ButtonSegment(value: r.key, label: Text(r.value))],
            selected: {_hours},
            onSelectionChanged: (s) => setState(() {
              _hours = s.first;
              _history = _load();
            }),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: FutureBuilder<List<HistoryPoint>>(
                future: _history,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Message(title: '${snapshot.error}');
                  }
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const SizedBox(
                      height: 240,
                      child: Center(child: CircularProgressIndicator(semanticsLabel: 'Loading history')),
                    );
                  }
                  final points = snapshot.data!;
                  if (points.isEmpty) {
                    return const Message(title: 'No measurements in this period');
                  }
                  return HistoryChart(
                    points: points,
                    color: sensor.color(theme.brightness),
                    format: (v) => state.format(sensor, v),
                    window: Duration(hours: _hours),
                    thresholds: widget.thresholds,
                  );
                },
              ),
            ),
          ),
          if (widget.thresholds.isNotEmpty) const Text('Dashed lines mark your automation thresholds.'),
        ],
      ),
    );
  }
}
