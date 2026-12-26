#include "gp_core.h"

#include <algorithm>
#include <cmath>
#include <cstring>

namespace gp {
namespace {

// Safe across the 49-day millisecond counter rollover.
bool reached(uint32_t now, uint32_t deadline) { return static_cast<int32_t>(now - deadline) >= 0; }

std::string dump(const JsonDocument& doc) {
  std::string out;
  serializeJson(doc, out);
  return out;
}

}  // namespace

Device::Device(std::vector<SensorSpec> sensors, std::vector<ActuatorSpec> actuators, Publish publish,
               std::string firmware, bool simulated)
    : publish_(std::move(publish)), firmware_(std::move(firmware)), simulated_(simulated) {
  for (auto& s : sensors) sensors_.push_back(Sensor{std::move(s)});
  for (auto& a : actuators) {
    a.write(false);
    actuators_.push_back(Actuator{std::move(a)});
  }
}

std::string Device::statusPayload(bool online) const {
  JsonDocument doc;
  doc["online"] = online;
  doc["simulated"] = simulated_;
  doc["fw"] = firmware_;
  return dump(doc);
}

void Device::onConnected(uint32_t now) {
  connected_ = true;
  nextSample_ = now;
  publish_("status", statusPayload(true), true);
  publishState(now);
}

void Device::onDisconnected() { connected_ = false; }

void Device::onMessage(const std::string& topic, const std::string& payload, uint32_t now) {
  JsonDocument doc;
  if (payload.size() > 512 || deserializeJson(doc, payload) || !doc.is<JsonObject>()) return;
  if (topic == "cmd") {
    command(doc, now);
  } else if (topic == "config" && doc["sampleMs"].is<uint32_t>()) {
    sampleMs_ = std::min(kMaxSampleMs, std::max(kMinSampleMs, doc["sampleMs"].as<uint32_t>()));
    nextSample_ = now;
  }
}

void Device::command(JsonDocument& doc, uint32_t now) {
  const char* id = doc["id"] | "";
  if (!*id || std::strlen(id) > 64) return;
  if (std::find(seen_.begin(), seen_.end(), id) != seen_.end()) return;
  seen_.push_back(id);
  if (seen_.size() > 16) seen_.erase(seen_.begin());

  Actuator* a = actuator(doc["actuator"] | "");
  const char* error = nullptr;
  if (!a || !doc["on"].is<bool>()) {
    error = "unknown_command";
  } else if (doc["on"].as<bool>()) {
    error = refuse(*a, now);
    if (!error) {
      const uint32_t seconds = doc["durationS"] | 0u;
      const uint32_t wanted = seconds && seconds < a->spec.maxOnMs / 1000 ? seconds * 1000 : a->spec.maxOnMs;
      if (!a->on) set(*a, true, "command", now);
      a->until = a->since + a->spec.maxOnMs;
      if (!reached(now + wanted, a->until)) a->until = now + wanted;
    }
  } else if (a->on) {
    set(*a, false, "command", now);
  }

  JsonDocument ack;
  ack["id"] = id;
  ack["ok"] = error == nullptr;
  if (error) ack["reason"] = error;
  if (a) ack["on"] = a->on;
  publish_("ack", dump(ack), false);
  publishState(now);
}

const char* Device::refuse(const Actuator& a, uint32_t now) const {
  if (a.on) return nullptr;
  if (a.ran && !reached(now, a.offAt + a.spec.minOffMs)) return "resting";
  if (std::strcmp(a.spec.id, "pump") == 0) {
    for (const auto& s : sensors_) {
      if (std::strcmp(s.spec.id, "soil") == 0 && s.valid && !s.fault && s.value >= kWaterloggedPct) {
        return "soil_saturated";
      }
    }
  }
  return nullptr;
}

void Device::set(Actuator& a, bool on, const char* reason, uint32_t now) {
  a.on = on;
  a.reason = reason;
  if (on) {
    a.since = now;
    a.until = now + a.spec.maxOnMs;
  } else {
    a.offAt = now;
    a.ran = true;
  }
  a.spec.write(on);
}

void Device::tick(uint32_t now) {
  bool changed = false;
  for (auto& a : actuators_) {
    if (a.on && reached(now, a.until)) {
      set(a, false, reached(now, a.since + a.spec.maxOnMs) ? "safety_limit" : "timer", now);
      changed = true;
    }
  }

  if (reached(now, nextSample_)) {
    nextSample_ = now + sampleMs_;
    sample();

    // Without a server, keep the crop from overheating on local judgement alone.
    Sensor* temp = sensor("temperature");
    Actuator* fan = actuator("fan");
    if (!connected_ && temp && fan && temp->valid && !temp->fault) {
      if (!fan->on && temp->value >= kFailsafeHotC && !refuse(*fan, now)) {
        set(*fan, true, "failsafe", now);
      } else if (fan->on && std::strcmp(fan->reason, "failsafe") == 0 && temp->value <= kFailsafeCoolC) {
        set(*fan, false, "failsafe", now);
      }
    }

    if (connected_) {
      JsonDocument doc;
      doc["seq"] = ++seq_;
      JsonObject readings = doc["readings"].to<JsonObject>();
      for (const auto& s : sensors_) {
        JsonObject r = readings[s.spec.id].to<JsonObject>();
        if (s.fault) {
          r["fault"] = s.fault;
        } else if (s.valid && s.bad == 0) {
          r["v"] = std::round(s.value * 10) / 10.0;
        }
      }
      publish_("telemetry", dump(doc), false);
    }
  }

  if (changed) publishState(now);
}

void Device::sample() {
  for (auto& s : sensors_) {
    float v = 0;
    const char* problem = nullptr;
    if (!s.spec.read(v) || std::isnan(v)) {
      problem = "no_response";
    } else if (v < s.spec.min || v > s.spec.max) {
      problem = "out_of_range";
    } else if (s.spec.maxStep > 0 && s.valid && std::fabs(v - s.value) > s.spec.maxStep &&
               !(s.bad > 0 && std::fabs(v - s.candidate) <= s.spec.maxStep)) {
      problem = "implausible_jump";
      s.candidate = v;
    }

    if (problem) {
      if (++s.bad >= kFaultAfter) {
        s.fault = problem;
        s.valid = false;  // whatever comes back next is judged on its own
      }
    } else {
      s.value = v;
      s.valid = true;
      s.bad = 0;
      s.fault = nullptr;
    }
  }
}

void Device::publishState(uint32_t now) {
  if (!connected_) return;
  JsonDocument doc;
  JsonObject all = doc["actuators"].to<JsonObject>();
  for (const auto& a : actuators_) {
    JsonObject o = all[a.spec.id].to<JsonObject>();
    o["on"] = a.on;
    o["reason"] = a.reason;
    if (a.on) o["remainingS"] = reached(now, a.until) ? 0 : (a.until - now + 999) / 1000;
  }
  doc["sampleMs"] = sampleMs_;
  publish_("state", dump(doc), true);
}

bool Device::isOn(const std::string& id) const {
  for (const auto& a : actuators_) {
    if (id == a.spec.id) return a.on;
  }
  return false;
}

Device::Sensor* Device::sensor(const char* id) {
  for (auto& s : sensors_) {
    if (std::strcmp(s.spec.id, id) == 0) return &s;
  }
  return nullptr;
}

Device::Actuator* Device::actuator(const std::string& id) {
  for (auto& a : actuators_) {
    if (id == a.spec.id) return &a;
  }
  return nullptr;
}

}  // namespace gp
