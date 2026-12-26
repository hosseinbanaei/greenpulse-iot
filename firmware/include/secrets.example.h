#pragma once
// Copy to secrets.h (ignored by Git) and fill in the values printed by
// `npm run provision` in ../backend.
#define WIFI_SSID "your-network"
#define WIFI_PASSWORD "your-password"
#define DEVICE_ID "gh-01"
#define MQTT_HOST "192.168.1.10"
#define MQTT_PORT 1883
#define MQTT_PASSWORD "device-password"

// Define to use TLS (normally port 8883) with the broker's CA certificate.
// #define MQTT_CA_CERT R"(-----BEGIN CERTIFICATE-----
// ...
// -----END CERTIFICATE-----)"
