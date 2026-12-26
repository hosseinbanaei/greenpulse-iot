CREATE TABLE users (
  id INTEGER PRIMARY KEY,
  email TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE sessions (
  token_hash TEXT PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  expires_at INTEGER NOT NULL
);
CREATE TABLE devices (
  id TEXT PRIMARY KEY,
  claim_hash TEXT NOT NULL,
  owner_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
  name TEXT NOT NULL,
  simulated INTEGER NOT NULL DEFAULT 0,
  online INTEGER NOT NULL DEFAULT 0,
  last_seen INTEGER,
  firmware TEXT,
  sample_ms INTEGER NOT NULL DEFAULT 5000,
  actuators TEXT NOT NULL DEFAULT '{}',
  latest TEXT NOT NULL DEFAULT '{}',
  overrides TEXT NOT NULL DEFAULT '{}',
  pump_run TEXT
);
CREATE TABLE readings (
  device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  sensor TEXT NOT NULL,
  ts INTEGER NOT NULL,
  value REAL NOT NULL
);
CREATE INDEX readings_series ON readings (device_id, sensor, ts);
CREATE TABLE rules (
  id INTEGER PRIMARY KEY,
  device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  sensor TEXT NOT NULL,
  op TEXT NOT NULL CHECK (op IN ('above', 'below')),
  threshold REAL NOT NULL,
  hysteresis REAL NOT NULL,
  actuator TEXT CHECK (actuator IN ('fan', 'pump')),
  run_s INTEGER NOT NULL,
  enabled INTEGER NOT NULL DEFAULT 1,
  active INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE commands (
  id TEXT PRIMARY KEY,
  device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  actuator TEXT NOT NULL,
  turn_on INTEGER NOT NULL,
  duration_s INTEGER,
  source TEXT NOT NULL CHECK (source IN ('manual', 'rule')),
  status TEXT NOT NULL CHECK (status IN ('pending', 'acked', 'rejected', 'timeout')),
  reason TEXT,
  created_at INTEGER NOT NULL,
  resolved_at INTEGER
);
CREATE INDEX commands_device ON commands (device_id, created_at);
CREATE TABLE alerts (
  id INTEGER PRIMARY KEY,
  device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  key TEXT NOT NULL,
  severity TEXT NOT NULL CHECK (severity IN ('info', 'warning', 'critical')),
  message TEXT NOT NULL,
  opened_at INTEGER NOT NULL,
  resolved_at INTEGER,
  read_at INTEGER
);
CREATE UNIQUE INDEX alerts_open ON alerts (device_id, key) WHERE resolved_at IS NULL;
