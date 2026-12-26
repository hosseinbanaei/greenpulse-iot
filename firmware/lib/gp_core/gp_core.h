#pragma once
// Portable device logic shared by the ESP32 firmware and the host simulator.
// It knows nothing about pins, Wi-Fi or MQTT libraries.
#include <ArduinoJson.h>

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace gp {

struct SensorSpec {
  const char* id;
  float min, max;     // physically plausible range
  float maxStep;      // largest believable change between samples, 0 disables
  std::function<bool(float&)> read;  // false when the sensor does not respond
};

struct ActuatorSpec {
  const char* id;
  uint32_t maxOnMs;   // hard cap for one activation
  uint32_t minOffMs;  // rest time before it may start again
  std::function<void(bool)> write;
};

// Exponential reconnect delay with a ceiling.
class Backoff {
 public:
  Backoff(uint32_t baseMs, uint32_t capMs) : base_(baseMs), cap_(capMs), next_(baseMs) {}
  uint32_t next() {
    const uint32_t delay = next_;
    next_ = next_ >= cap_ / 2 ? cap_ : next_ * 2;
    return delay;
  }
  void reset() { next_ = base_; }

 private:
  uint32_t base_, cap_, next_;
};

class Device {
 public:
  // topic is the last segment only: telemetry, state, status, ack.
  using Publish = std::function<void(const char* topic, const std::string& payload, bool retain)>;

  static constexpr uint32_t kMinSampleMs = 500;
  static constexpr uint32_t kMaxSampleMs = 600000;
  static constexpr int kFaultAfter = 3;
  static constexpr float kFailsafeHotC = 38.0f;
  static constexpr float kFailsafeCoolC = 32.0f;
  static constexpr float kWaterloggedPct = 85.0f;

  Device(std::vector<SensorSpec> sensors, std::vector<ActuatorSpec> actuators, Publish publish,
         std::string firmware, bool simulated);

  std::string statusPayload(bool online) const;
  void onConnected(uint32_t now);
  void onDisconnected();
  void onMessage(const std::string& topic, const std::string& payload, uint32_t now);
  void tick(uint32_t now);

  bool isOn(const std::string& actuator) const;
  uint32_t sampleMs() const { return sampleMs_; }

 private:
  struct Sensor {
    SensorSpec spec;
    float value = 0;
    bool valid = false;    // value holds a trusted reading
    int bad = 0;           // consecutive bad samples
    const char* fault = nullptr;
    float candidate = 0;   // last rejected spike, accepted if it persists
  };
  struct Actuator {
    ActuatorSpec spec;
    bool on = false;
    bool ran = false;
    uint32_t since = 0, until = 0, offAt = 0;
    const char* reason = "boot";
  };

  void sample();
  void command(JsonDocument& doc, uint32_t now);
  const char* refuse(const Actuator& a, uint32_t now) const;
  void set(Actuator& a, bool on, const char* reason, uint32_t now);
  void publishState(uint32_t now);
  Sensor* sensor(const char* id);
  Actuator* actuator(const std::string& id);

  std::vector<Sensor> sensors_;
  std::vector<Actuator> actuators_;
  Publish publish_;
  std::string firmware_;
  bool simulated_;
  bool connected_ = false;
  uint32_t sampleMs_ = 5000;
  uint32_t nextSample_ = 0;
  uint32_t seq_ = 0;
  std::vector<std::string> seen_;  // recent command ids, for QoS 1 redelivery
};

}  // namespace gp
