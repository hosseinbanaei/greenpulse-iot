# Hardware and Wokwi

## Wiring

| Part                                  | ESP32 pin | Note                                      |
| ------------------------------------- | --------- | ----------------------------------------- |
| DHT22 data                            | GPIO 15   | 10 kΩ pull-up unless the module has one   |
| Capacitive soil moisture probe        | GPIO 34   | analog                                    |
| Light sensor module (analog out)      | GPIO 35   | analog                                    |
| Fan relay input                       | GPIO 26   | active high                               |
| Pump relay input                      | GPIO 27   | active high                               |

- Power the fan and pump from their own supply through the relays, never from the ESP32.
- Use relay boards that stay off while the ESP32 boots. For active-low boards, invert
  the two `digitalWrite` calls in `firmware/src/esp32/main.cpp`.
- Fit a flyback diode or a relay module that includes one for DC motors.
- Mains-voltage equipment must be wired by a qualified electrician.
- Keep a mechanical cut-off (float switch, fuse) for the pump. Software limits are not
  a substitute.

## Calibrate

Set `kSoilDryRaw` and `kSoilWetRaw` to the probe's readings in air and in water. The
light value is relative (0 to 100 %), not lux.

## Flash a device

1. `cd backend && npm run provision -- gh-01` (note the password and claim code).
2. `docker compose kill -s HUP broker`
3. Copy `firmware/include/secrets.example.h` to `secrets.h` and fill it in. Set
   `MQTT_HOST` to the server's address and, for a local server, `MQTT_BIND=0.0.0.0`
   in `.env` so the broker accepts LAN connections.
4. `cd firmware && pio run -e esp32 -t upload && pio device monitor`
5. In the app choose **Add device** and enter the device ID and claim code.

## Wokwi

`firmware/diagram.json` and `wokwi.toml` describe the circuit: DHT22, a potentiometer
as soil probe, a light sensor, and two LEDs as relays.

1. Provision `wokwi-01` with `npm run provision -- wokwi-01 --simulated` and put its
   password in `secrets.h` (`WIFI_SSID "Wokwi-GUEST"`, `MQTT_HOST "host.wokwi.internal"`,
   `MQTT_PORT 18830`).
2. `pio run -e wokwi`
3. Open `firmware/` with the Wokwi extension for VS Code. It needs a Wokwi account and
   licence, and its private gateway to reach a broker on your machine.

The Simulation lab in the app controls only the host simulator. In Wokwi, change the
sensor parts directly.
