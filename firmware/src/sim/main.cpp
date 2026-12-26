// Simulated greenhouse node: the real firmware core against a small physics
// model. The MQTT connection is provided by backend/scripts/simulator.mts over
// stdio, so no broker library is needed on the host.
//
// stdin:  C | D | M <topic> <json> | X <json>
// stdout: P <retain 0|1> <topic> <json>
#include <gp_core.h>
#include <poll.h>
#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <set>
#include <string>

namespace {

struct Greenhouse {
  float temperature = 27, humidity = 55, soil = 45, light = 60;
  bool fan = false, pump = false;
  float elapsed = 0;

  // dt in simulated seconds. The sun cycle is compressed to 20 minutes.
  void step(float dt) {
    elapsed += dt;
    const float sun = 0.5f + 0.5f * std::sin(elapsed * 2 * 3.14159265f / 1200);
    light = 15 + 75 * sun;
    const float target = fan ? 22 + 3 * sun : 24 + 12 * sun;
    temperature += (target - temperature) * (fan ? 0.025f : 0.006f) * dt + noise(0.05f);
    humidity += ((fan ? 45 : 68) - humidity + (pump ? 12 : 0)) * 0.01f * dt + noise(0.2f);
    soil += (pump ? 0.9f : -(0.03f + 0.001f * std::max(0.0f, temperature - 25))) * dt;
    humidity = std::clamp(humidity, 5.0f, 99.0f);
    soil = std::clamp(soil, 0.0f, 100.0f);
  }
  static float noise(float scale) { return scale * (std::rand() % 2001 - 1000) / 1000.0f; }
};

uint32_t millisNow() {
  using namespace std::chrono;
  static const auto start = steady_clock::now();
  return static_cast<uint32_t>(duration_cast<milliseconds>(steady_clock::now() - start).count());
}

}  // namespace

int main() {
  Greenhouse world;
  std::set<std::string> broken;
  std::srand(static_cast<unsigned>(std::chrono::system_clock::now().time_since_epoch().count()));
  const char* speedEnv = std::getenv("SIM_SPEED");
  const float speed = speedEnv ? std::max(0.1, std::atof(speedEnv)) : 1.0;

  const auto probe = [&broken](const char* id, float* value) {
    return [&broken, id, value](float& out) {
      out = *value;
      return broken.count(id) == 0;
    };
  };
  gp::Device device(
      {{"temperature", -20, 60, 8, probe("temperature", &world.temperature)},
       {"humidity", 0, 100, 25, probe("humidity", &world.humidity)},
       {"soil", 0, 100, 0, probe("soil", &world.soil)},
       {"light", 0, 100, 0, probe("light", &world.light)}},
      {{"fan", 30 * 60000, 3000, [&world](bool on) { world.fan = on; }},
       {"pump", 60000, 10000, [&world](bool on) { world.pump = on; }}},
      [](const char* topic, const std::string& payload, bool retain) {
        std::printf("P %d %s %s\n", retain ? 1 : 0, topic, payload.c_str());
        std::fflush(stdout);
      },
      "1.0.0-sim", true);

  std::string buffer;
  uint32_t last = millisNow();
  for (;;) {
    pollfd in{STDIN_FILENO, POLLIN, 0};
    if (poll(&in, 1, 100) > 0) {
      char chunk[1024];
      const ssize_t n = read(STDIN_FILENO, chunk, sizeof chunk);
      if (n <= 0) return 0;  // bridge is gone
      buffer.append(chunk, static_cast<size_t>(n));
    }
    const uint32_t now = millisNow();
    for (size_t end; (end = buffer.find('\n')) != std::string::npos; buffer.erase(0, end + 1)) {
      const std::string line = buffer.substr(0, end);
      if (line == "C") {
        device.onConnected(now);
      } else if (line == "D") {
        device.onDisconnected();
      } else if (line.rfind("M ", 0) == 0) {
        const size_t space = line.find(' ', 2);
        if (space != std::string::npos) {
          device.onMessage(line.substr(2, space - 2), line.substr(space + 1), now);
        }
      } else if (line.rfind("X ", 0) == 0) {
        JsonDocument doc;
        if (deserializeJson(doc, line.substr(2))) continue;
        if (const char* id = doc["sensor"]) {
          if (doc["broken"] | false) broken.insert(id);
          else broken.erase(id);
        }
        // Environment overrides for demonstrations and tests.
        world.temperature = doc["temperature"] | world.temperature;
        world.soil = doc["soil"] | world.soil;
      }
    }
    world.step((now - last) / 1000.0f * speed);
    last = now;
    device.tick(now);
  }
}
