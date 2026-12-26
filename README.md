# GreenPulse

[![CI](https://github.com/hosseinbanaei/greenpulse-iot/actions/workflows/ci.yml/badge.svg)](https://github.com/hosseinbanaei/greenpulse-iot/actions/workflows/ci.yml)

Smart greenhouse monitoring and automation: ESP32 firmware, an MQTT broker, a small
backend and a Flutter app (Android and web). The whole system runs without hardware.
Simulated devices are labelled "Simulated" in the app.

**[Live demo](https://greenpulse.banaei.dev)**: sign in with one click
(`demo@greenpulse.local` / `greenpulse-demo`). The backend and the greenhouses are
simulated in your browser; a reload resets them. To try adding a device, use ID
`sim-cactus` and claim code `CACTUS-DEMO`.

| Greenhouses | History | Automation |
| --- | --- | --- |
| ![Greenhouse list](docs/screenshots/greenhouses.png) | ![Temperature history](docs/screenshots/history.png) | ![Automation rules](docs/screenshots/automation.png) |

| Directory   | Contents                                                             |
| ----------- | -------------------------------------------------------------------- |
| `firmware/` | Portable C++ device core, ESP32 board support, host simulator, Wokwi |
| `backend/`  | Node.js service: ingestion, commands, automation, alerts, HTTP API   |
| `broker/`   | Mosquitto configuration and per-device access rules                  |
| `app/`      | Flutter application                                                  |
| `docs/`     | Technical specification, hardware and deployment guides              |

## Requirements

- Node.js 24 or later, Docker, Flutter 3.50 or later
- PlatformIO (`pip install platformio`); a C++ compiler for the simulator and tests

## Run the demo

```sh
scripts/setup.sh   # secrets, dependencies, simulator, web build, demo data
scripts/demo.sh    # broker, backend and two simulated greenhouses
```

Open http://127.0.0.1:8787 and sign in with `DEMO_EMAIL` and `DEMO_PASSWORD` from `.env`.
Stop with Ctrl+C, then `docker compose down`.

To see the system react, open a greenhouse, then its settings, and use the
**Simulation lab**:

| Action                | Expected result                                                      |
| --------------------- | -------------------------------------------------------------------- |
| Heat wave             | The fan starts by rule, temperature falls, an unusual-swing alert    |
| Dry the soil          | The pump irrigates in short pulses with rest periods                 |
| Break a sensor        | A critical alert; rules using that sensor stop their actuator        |
| Drop network 20 s     | The device shows offline, controls are disabled, then it reconnects  |

To start over, delete `data/`, `.env` and `broker/passwd`, then run the setup again.

## Run the app on Android

```sh
cd app && flutter run
```

The sign-in screen takes the server address. The Android emulator reaches this machine
at `http://10.0.2.2:8787`. A physical phone needs the server on a reachable address
with HTTPS (release builds refuse plain HTTP). See [deployment](docs/DEPLOYMENT.md).

## Browser demo

`scripts/build-demo.sh` builds it into `app/build/web`; serve that folder with any static
server. CI publishes it from `main`.

## Tests

```sh
(cd firmware && pio test -e test)   # device logic
(cd firmware && pio run -e sim)     # needed by the pipeline tests
(cd backend && npm test && npm run typecheck)   # needs Docker
(cd app && flutter analyze && flutter test)
```

## Documentation

- [Hardware and Wokwi](docs/HARDWARE.md)
- [Deployment and mobile distribution](docs/DEPLOYMENT.md)
