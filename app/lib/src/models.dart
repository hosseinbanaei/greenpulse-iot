import 'package:material_ui/material_ui.dart';

enum SensorKind {
  temperature('Air temperature', '°C', Icons.thermostat, -5, 45, Color(0xFFC4471C), Color(0xFFE0663C)),
  humidity('Air humidity', '%', Icons.water_drop_outlined, 0, 100, Color(0xFF1F74C0), Color(0xFF3D93DA)),
  soil('Soil moisture', '%', Icons.grass, 0, 100, Color(0xFF8C5E00), Color(0xFFB88710)),
  light('Light level', '%', Icons.wb_sunny_outlined, 0, 100, Color(0xFFB0487F), Color(0xFFD0639C));

  const SensorKind(this.label, this.unit, this.icon, this.scaleMin, this.scaleMax, this._light, this._dark);
  final String label, unit;
  final IconData icon;
  final double scaleMin, scaleMax;
  final Color _light, _dark;

  Color color(Brightness brightness) => brightness == Brightness.light ? _light : _dark;
}

enum ActuatorKind {
  fan('Ventilation fan', Icons.air, 1800),
  pump('Water pump', Icons.water, 60);

  const ActuatorKind(this.label, this.icon, this.maxSeconds);
  final String label;
  final IconData icon;
  final int maxSeconds;
}

DateTime? _time(Object? ms) => ms is num ? DateTime.fromMillisecondsSinceEpoch(ms.toInt()) : null;

class Reading {
  const Reading({this.value, this.fault, this.at});
  factory Reading.fromJson(Map<String, dynamic> j) =>
      Reading(value: (j['value'] as num?)?.toDouble(), fault: j['fault'] as String?, at: _time(j['ts']));
  final double? value;
  final String? fault;
  final DateTime? at;
}

class Actuator {
  const Actuator({this.on = false, this.reason = 'unknown', this.remainingS, this.overrideUntil, this.pendingOn});
  factory Actuator.fromJson(Map<String, dynamic> j) => Actuator(
    on: j['on'] == true,
    reason: j['reason'] as String? ?? 'unknown',
    remainingS: (j['remainingS'] as num?)?.toInt(),
    overrideUntil: _time(j['overrideUntil']),
    pendingOn: (j['pending'] as Map<String, dynamic>?)?['on'] as bool?,
  );
  final bool on;
  final String reason;
  final int? remainingS;
  final DateTime? overrideUntil;

  /// Set while a command awaits the device's confirmation.
  final bool? pendingOn;
}

class Device {
  const Device({
    required this.id,
    required this.name,
    required this.simulated,
    required this.online,
    required this.readings,
    required this.actuators,
    this.lastSeen,
    this.firmware,
    this.sampleMs = 5000,
    this.openAlerts = 0,
    this.thresholds = const {},
  });

  factory Device.fromJson(Map<String, dynamic> j) {
    final readings = j['readings'] as Map<String, dynamic>? ?? {};
    final actuators = j['actuators'] as Map<String, dynamic>? ?? {};
    final thresholds = j['thresholds'] as Map<String, dynamic>? ?? {};
    return Device(
      thresholds: {
        for (final s in SensorKind.values)
          s: [for (final t in thresholds[s.name] as List? ?? []) (t as num).toDouble()],
      },
      id: j['id'] as String,
      name: j['name'] as String,
      simulated: j['simulated'] == true,
      online: j['online'] == true,
      lastSeen: _time(j['lastSeen']),
      firmware: j['firmware'] as String?,
      sampleMs: (j['sampleMs'] as num?)?.toInt() ?? 5000,
      openAlerts: (j['openAlerts'] as num?)?.toInt() ?? 0,
      readings: {
        for (final s in SensorKind.values)
          if (readings[s.name] != null) s: Reading.fromJson(readings[s.name] as Map<String, dynamic>),
      },
      actuators: {
        for (final a in ActuatorKind.values) a: Actuator.fromJson(actuators[a.name] as Map<String, dynamic>? ?? {}),
      },
    );
  }

  final String id, name;
  final bool simulated, online;
  final DateTime? lastSeen;
  final String? firmware;
  final int sampleMs, openAlerts;
  final Map<SensorKind, Reading> readings;
  final Map<ActuatorKind, Actuator> actuators;
  final Map<SensorKind, List<double>> thresholds;
}

class Rule {
  const Rule({
    this.id,
    required this.name,
    required this.sensor,
    required this.above,
    required this.threshold,
    required this.hysteresis,
    this.actuator,
    this.runSeconds = 0,
    this.enabled = true,
  });

  factory Rule.fromJson(Map<String, dynamic> j) => Rule(
    id: j['id'] as int,
    name: j['name'] as String,
    sensor: SensorKind.values.byName(j['sensor'] as String),
    above: j['op'] == 'above',
    threshold: (j['threshold'] as num).toDouble(),
    hysteresis: (j['hysteresis'] as num).toDouble(),
    actuator: j['actuator'] == null ? null : ActuatorKind.values.byName(j['actuator'] as String),
    runSeconds: (j['runSeconds'] as num).toInt(),
    enabled: j['enabled'] == 1 || j['enabled'] == true,
  );

  final int? id;
  final String name;
  final SensorKind sensor;
  final bool above, enabled;
  final double threshold, hysteresis;
  final ActuatorKind? actuator;
  final int runSeconds;

  Map<String, dynamic> toJson() => {
    'name': name,
    'sensor': sensor.name,
    'op': above ? 'above' : 'below',
    'threshold': threshold,
    'hysteresis': hysteresis,
    'actuator': actuator?.name,
    'runSeconds': runSeconds,
    'enabled': enabled,
  };
}

class HistoryPoint {
  const HistoryPoint(this.at, this.avg, this.min, this.max);
  factory HistoryPoint.fromJson(Map<String, dynamic> j) => HistoryPoint(
    _time(j['ts'])!,
    (j['avg'] as num).toDouble(),
    (j['min'] as num).toDouble(),
    (j['max'] as num).toDouble(),
  );
  final DateTime at;
  final double avg, min, max;
}

class Alert {
  const Alert({
    required this.id,
    required this.deviceName,
    required this.severity,
    required this.message,
    required this.openedAt,
    this.resolvedAt,
    this.readAt,
  });
  factory Alert.fromJson(Map<String, dynamic> j) => Alert(
    id: j['id'] as int,
    deviceName: j['deviceName'] as String,
    severity: j['severity'] as String,
    message: j['message'] as String,
    openedAt: _time(j['openedAt'])!,
    resolvedAt: _time(j['resolvedAt']),
    readAt: _time(j['readAt']),
  );
  final int id;
  final String deviceName, severity, message;
  final DateTime openedAt;
  final DateTime? resolvedAt, readAt;
}
