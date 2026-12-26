import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../models.dart';
import '../widgets/status.dart';

class RuleEditor extends StatefulWidget {
  const RuleEditor({super.key, required this.deviceId, this.rule});
  final String deviceId;
  final Rule? rule;
  @override
  State<RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<RuleEditor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.rule?.name ?? '');
  late final _threshold = TextEditingController(text: '${widget.rule?.threshold ?? 30}');
  late final _band = TextEditingController(text: '${widget.rule?.hysteresis ?? 3}');
  late final _run = TextEditingController(text: '${widget.rule?.actuator != null ? widget.rule!.runSeconds : 30}');
  late SensorKind _sensor = widget.rule?.sensor ?? SensorKind.temperature;
  late bool _above = widget.rule?.above ?? true;
  late ActuatorKind? _actuator = widget.rule == null ? ActuatorKind.fan : widget.rule!.actuator;

  String get _path => '/devices/${widget.deviceId}/rules${widget.rule == null ? '' : '/${widget.rule!.id}'}';

  String? Function(String?) _number(double min, double max) => (text) {
    final v = double.tryParse(text ?? '');
    return v != null && v >= min && v <= max ? null : 'Enter ${min.toInt()} to ${max.toInt()}';
  };

  Future<void> _send(String method, [Map<String, dynamic>? body]) async {
    final ok = await guard(context, () async => await AppScope.of(context).api.call(method, _path, body));
    if (ok && mounted) Navigator.pop(context);
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    _send(
      widget.rule == null ? 'POST' : 'PUT',
      Rule(
        name: _name.text.trim(),
        sensor: _sensor,
        above: _above,
        threshold: double.parse(_threshold.text),
        hysteresis: double.parse(_band.text),
        actuator: _actuator,
        runSeconds: _actuator == null ? 0 : double.parse(_run.text).round(),
        enabled: widget.rule?.enabled ?? true,
      ).toJson(),
    );
  }

  @override
  void dispose() {
    for (final c in [_name, _threshold, _band, _run]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 16);
    const numeric = TextInputType.numberWithOptions(decimal: true, signed: true);
    final unit = _sensor.unit;
    return Scaffold(
      appBar: AppBar(title: Text(widget.rule == null ? 'New rule' : 'Edit rule')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _name,
              maxLength: 80,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (v) => v?.trim().isNotEmpty == true ? null : 'Name the rule',
            ),
            gap,
            DropdownButtonFormField<SensorKind>(
              initialValue: _sensor,
              decoration: const InputDecoration(labelText: 'Sensor'),
              items: [for (final s in SensorKind.values) DropdownMenuItem(value: s, child: Text(s.label))],
              onChanged: (s) => setState(() => _sensor = s!),
            ),
            gap,
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('Above')),
                ButtonSegment(value: false, label: Text('Below')),
              ],
              selected: {_above},
              onSelectionChanged: (s) => setState(() => _above = s.first),
            ),
            gap,
            TextFormField(
              controller: _threshold,
              keyboardType: numeric,
              decoration: InputDecoration(labelText: 'Threshold ($unit)'),
              validator: _number(-20, 100),
            ),
            gap,
            TextFormField(
              controller: _band,
              keyboardType: numeric,
              decoration: InputDecoration(
                labelText: 'Recovery margin ($unit)',
                helperText: 'The reading must return this far before the rule ends.',
              ),
              validator: _number(0, 50),
            ),
            gap,
            DropdownButtonFormField<ActuatorKind?>(
              initialValue: _actuator,
              decoration: const InputDecoration(labelText: 'Action'),
              items: [
                const DropdownMenuItem(value: null, child: Text('Alert only')),
                for (final a in ActuatorKind.values)
                  DropdownMenuItem(value: a, child: Text('Run the ${a.label.toLowerCase()}')),
              ],
              onChanged: (a) => setState(() => _actuator = a),
            ),
            if (_actuator != null) ...[
              gap,
              TextFormField(
                controller: _run,
                keyboardType: numeric,
                decoration: InputDecoration(
                  labelText: 'Longest run (seconds)',
                  helperText: 'Safety maximum: ${_actuator!.maxSeconds}',
                ),
                validator: _number(1, _actuator!.maxSeconds.toDouble()),
              ),
            ],
            gap,
            FilledButton(onPressed: _save, child: const Text('Save rule')),
            if (widget.rule != null) TextButton(onPressed: () => _send('DELETE'), child: const Text('Delete rule')),
          ],
        ),
      ),
    );
  }
}
