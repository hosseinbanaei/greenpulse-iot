// ESP32 board support: pins, Wi-Fi, MQTT and watchdog around the portable core.
#include <Arduino.h>
#include <DHTesp.h>
#include <MQTT.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <esp_task_wdt.h>
#include <gp_core.h>

#include <memory>
#include <vector>

#if __has_include("secrets.h")
#include "secrets.h"
#elif defined(GP_WOKWI)
#define WIFI_SSID "Wokwi-GUEST"
#define WIFI_PASSWORD ""
#define DEVICE_ID "wokwi-01"
#define MQTT_HOST "host.wokwi.internal"
#define MQTT_PORT 18830
#define MQTT_PASSWORD "change-me"
#else
#error "Copy include/secrets.example.h to include/secrets.h"
#endif

#ifndef GP_SIMULATED
#define GP_SIMULATED 0
#endif

namespace {

constexpr int kDhtPin = 15, kSoilPin = 34, kLightPin = 35, kFanPin = 26, kPumpPin = 27;
// Capacitive probe readings in air and in water. Calibrate for the probe in use.
constexpr int kSoilDryRaw = 3200, kSoilWetRaw = 1300;
constexpr uint32_t kWatchdogSeconds = 15;

DHTesp dht;
#ifdef MQTT_CA_CERT
WiFiClientSecure net;
#else
WiFiClient net;
#endif
MQTTClient mqtt(768);
std::unique_ptr<gp::Device> device;
gp::Backoff backoff(1000, 30000);
uint32_t retryAt = 0;
bool wasConnected = false;
std::vector<std::pair<String, String>> inbox;  // handled outside the MQTT callback

String topic(const char* leaf) { return String("gp/v1/") + DEVICE_ID + "/" + leaf; }

bool readDht(float& out, bool humidity) {
  const TempAndHumidity v = dht.getTempAndHumidity();
  if (dht.getStatus() != DHTesp::ERROR_NONE) return false;
  out = humidity ? v.humidity : v.temperature;
  return true;
}

bool readPercent(int pin, int zeroRaw, int fullRaw, float& out) {
  const int raw = analogRead(pin);
  if (raw <= 5) return false;  // open or shorted input
  out = constrain(100.0f * (raw - zeroRaw) / (fullRaw - zeroRaw), 0.0f, 100.0f);
  return true;
}

void connectMqtt() {
  const String will = String(device->statusPayload(false).c_str());
  mqtt.setWill(topic("status").c_str(), will.c_str(), true, 1);
  if (!mqtt.connect(DEVICE_ID, DEVICE_ID, MQTT_PASSWORD)) {
    retryAt = millis() + backoff.next();
    return;
  }
  backoff.reset();
  mqtt.subscribe(topic("cmd"), 1);
  mqtt.subscribe(topic("config"), 1);
  wasConnected = true;
  device->onConnected(millis());
}

}  // namespace

void setup() {
  Serial.begin(115200);
  pinMode(kFanPin, OUTPUT);
  pinMode(kPumpPin, OUTPUT);
  dht.setup(kDhtPin, DHTesp::DHT22);

  device = std::make_unique<gp::Device>(
      std::vector<gp::SensorSpec>{
          {"temperature", -20, 60, 8, [](float& v) { return readDht(v, false); }},
          {"humidity", 0, 100, 25, [](float& v) { return readDht(v, true); }},
          {"soil", 0, 100, 0, [](float& v) { return readPercent(kSoilPin, kSoilDryRaw, kSoilWetRaw, v); }},
          {"light", 0, 100, 0, [](float& v) { return readPercent(kLightPin, 4095, 0, v); }}},
      std::vector<gp::ActuatorSpec>{
          {"fan", 30 * 60000, 10000, [](bool on) { digitalWrite(kFanPin, on); }},
          {"pump", 60000, 60000, [](bool on) { digitalWrite(kPumpPin, on); }}},
      [](const char* leaf, const std::string& payload, bool retain) {
        mqtt.publish(topic(leaf).c_str(), payload.c_str(), retain, 1);
      },
      "1.0.0", GP_SIMULATED);

#ifdef MQTT_CA_CERT
  net.setCACert(MQTT_CA_CERT);
#endif
  WiFi.mode(WIFI_STA);
  WiFi.setAutoReconnect(true);
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  mqtt.begin(MQTT_HOST, MQTT_PORT, net);
  mqtt.setOptions(10, true, 3000);  // keep-alive s, clean session, timeout ms
  mqtt.onMessage(+[](String& t, String& payload) {
    if (inbox.size() < 8) inbox.emplace_back(t.substring(t.lastIndexOf('/') + 1), payload);
  });

  // A hung loop reboots the board, which drops both relays.
  esp_task_wdt_init(kWatchdogSeconds, true);
  esp_task_wdt_add(nullptr);
}

void loop() {
  esp_task_wdt_reset();
  mqtt.loop();

  if (wasConnected && !mqtt.connected()) {
    wasConnected = false;
    device->onDisconnected();
    retryAt = millis() + backoff.next();
  }
  if (!mqtt.connected() && WiFi.status() == WL_CONNECTED && static_cast<int32_t>(millis() - retryAt) >= 0) {
    connectMqtt();
  }

  for (const auto& message : inbox) {
    device->onMessage(message.first.c_str(), message.second.c_str(), millis());
  }
  inbox.clear();
  device->tick(millis());
  delay(20);
}
