#include <gp_core.h>
#include <unity.h>

#include <map>
#include <memory>

namespace {

struct Rig {
  float temp = 22, soil = 50;
  bool tempResponds = true;
  std::map<std::string, std::string> last;
  int telemetry = 0;
  std::unique_ptr<gp::Device> device;

  Rig() {
    device = std::make_unique<gp::Device>(
        std::vector<gp::SensorSpec>{
            {"temperature", -20, 60, 8, [this](float& v) { v = temp; return tempResponds; }},
            {"soil", 0, 100, 0, [this](float& v) { v = soil; return true; }}},
        std::vector<gp::ActuatorSpec>{{"fan", 600000, 10000, [](bool) {}},
                                      {"pump", 60000, 30000, [](bool) {}}},
        [this](const char* topic, const std::string& payload, bool) {
          last[topic] = payload;
          if (std::string(topic) == "telemetry") telemetry++;
        },
        "test", true);
  }
  JsonDocument read(const char* topic) {
    JsonDocument doc;
    deserializeJson(doc, last[topic]);
    return doc;
  }
  void command(const char* id, const char* actuator, bool on, uint32_t now, int durationS = 0) {
    device->onMessage("cmd", std::string("{\"id\":\"") + id + "\",\"actuator\":\"" + actuator +
                                 "\",\"on\":" + (on ? "true" : "false") +
                                 ",\"durationS\":" + std::to_string(durationS) + "}", now);
  }
};

void test_backoff_doubles_to_cap_and_resets() {
  gp::Backoff b(1000, 8000);
  TEST_ASSERT_EQUAL(1000, b.next());
  TEST_ASSERT_EQUAL(2000, b.next());
  TEST_ASSERT_EQUAL(4000, b.next());
  TEST_ASSERT_EQUAL(8000, b.next());
  TEST_ASSERT_EQUAL(8000, b.next());
  b.reset();
  TEST_ASSERT_EQUAL(1000, b.next());
}

void test_command_is_acknowledged_and_runs_for_duration() {
  Rig r;
  r.device->onConnected(0);
  r.command("a", "fan", true, 1000, 5);
  TEST_ASSERT_TRUE(r.read("ack")["ok"].as<bool>());
  TEST_ASSERT_TRUE(r.device->isOn("fan"));
  r.device->tick(5999);
  TEST_ASSERT_TRUE(r.device->isOn("fan"));
  r.device->tick(6000);
  TEST_ASSERT_FALSE(r.device->isOn("fan"));
  TEST_ASSERT_EQUAL_STRING("timer", r.read("state")["actuators"]["fan"]["reason"]);
}

void test_pump_is_capped_and_must_rest() {
  Rig r;
  r.device->onConnected(0);
  r.command("a", "pump", true, 0, 3600);
  r.device->tick(59999);
  TEST_ASSERT_TRUE(r.device->isOn("pump"));
  r.device->tick(60000);
  TEST_ASSERT_FALSE(r.device->isOn("pump"));
  r.command("b", "pump", true, 61000);
  TEST_ASSERT_EQUAL_STRING("resting", r.read("ack")["reason"]);
  r.command("c", "pump", true, 90000);
  TEST_ASSERT_TRUE(r.device->isOn("pump"));
}

void test_repeated_on_cannot_extend_past_cap() {
  Rig r;
  r.device->onConnected(0);
  r.command("a", "pump", true, 0);
  r.command("b", "pump", true, 50000);
  r.device->tick(60000);
  TEST_ASSERT_FALSE(r.device->isOn("pump"));
}

void test_pump_refused_when_soil_saturated() {
  Rig r;
  r.soil = 90;
  r.device->onConnected(0);
  r.device->tick(0);
  r.command("a", "pump", true, 100);
  TEST_ASSERT_EQUAL_STRING("soil_saturated", r.read("ack")["reason"]);
  TEST_ASSERT_FALSE(r.device->isOn("pump"));
}

void test_redelivered_command_is_ignored() {
  Rig r;
  r.device->onConnected(0);
  r.command("a", "fan", true, 0, 1);
  r.device->tick(1000);
  r.command("a", "fan", true, 20000);
  TEST_ASSERT_FALSE(r.device->isOn("fan"));
}

void test_malformed_messages_change_nothing() {
  Rig r;
  r.device->onConnected(0);
  r.device->onMessage("cmd", "not json", 0);
  r.device->onMessage("cmd", "[1]", 0);
  r.command("a", "heater", true, 0);
  TEST_ASSERT_EQUAL_STRING("unknown_command", r.read("ack")["reason"]);
  r.device->onMessage("config", "{\"sampleMs\":1}", 0);
  TEST_ASSERT_EQUAL(gp::Device::kMinSampleMs, r.device->sampleMs());
}

void test_sensor_fault_after_three_failures_then_recovers() {
  Rig r;
  r.device->onConnected(0);
  r.device->tick(0);
  r.tempResponds = false;
  r.device->tick(5000);
  r.device->tick(10000);
  TEST_ASSERT_TRUE(r.read("telemetry")["readings"]["temperature"]["fault"].isNull());
  r.device->tick(15000);
  TEST_ASSERT_EQUAL_STRING("no_response", r.read("telemetry")["readings"]["temperature"]["fault"]);
  r.tempResponds = true;
  r.device->tick(20000);
  TEST_ASSERT_EQUAL_FLOAT(22, r.read("telemetry")["readings"]["temperature"]["v"]);
}

void test_spike_is_withheld_but_persistent_change_accepted() {
  Rig r;
  r.device->onConnected(0);
  r.device->tick(0);
  r.temp = 55;
  r.device->tick(5000);
  TEST_ASSERT_TRUE(r.read("telemetry")["readings"]["temperature"]["v"].isNull());
  r.device->tick(10000);
  TEST_ASSERT_EQUAL_FLOAT(55, r.read("telemetry")["readings"]["temperature"]["v"]);
}

void test_offline_failsafe_ventilates_and_sends_nothing() {
  Rig r;
  r.temp = 41;
  r.device->tick(0);
  TEST_ASSERT_TRUE(r.device->isOn("fan"));
  TEST_ASSERT_EQUAL(0, r.telemetry);
  r.temp = 34;
  r.device->tick(5000);
  r.temp = 31;
  r.device->tick(10000);
  TEST_ASSERT_FALSE(r.device->isOn("fan"));
}

void test_timers_survive_millisecond_rollover() {
  Rig r;
  const uint32_t start = 0xFFFFFF00u;
  r.device->onConnected(start);
  r.command("a", "fan", true, start, 2);
  r.device->tick(start + 1999);
  TEST_ASSERT_TRUE(r.device->isOn("fan"));
  r.device->tick(start + 2000);
  TEST_ASSERT_FALSE(r.device->isOn("fan"));
}

}  // namespace

void setUp() {}
void tearDown() {}

int main() {
  UNITY_BEGIN();
  RUN_TEST(test_backoff_doubles_to_cap_and_resets);
  RUN_TEST(test_command_is_acknowledged_and_runs_for_duration);
  RUN_TEST(test_pump_is_capped_and_must_rest);
  RUN_TEST(test_repeated_on_cannot_extend_past_cap);
  RUN_TEST(test_pump_refused_when_soil_saturated);
  RUN_TEST(test_redelivered_command_is_ignored);
  RUN_TEST(test_malformed_messages_change_nothing);
  RUN_TEST(test_sensor_fault_after_three_failures_then_recovers);
  RUN_TEST(test_spike_is_withheld_but_persistent_change_accepted);
  RUN_TEST(test_offline_failsafe_ventilates_and_sends_nothing);
  RUN_TEST(test_timers_survive_millisecond_rollover);
  return UNITY_END();
}
