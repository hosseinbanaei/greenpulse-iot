#!/bin/sh
# One-time local setup: secrets, dependencies, simulator build and demo data.
set -eu
cd "$(dirname "$0")/.."
PIO=${PIO:-$(command -v pio || echo "$HOME/.local/share/greenpulse-pio/bin/pio")}

if [ ! -f .env ]; then
  cp .env.example .env
  chmod 600 .env
  secret=$(node -e 'console.log(require("crypto").randomBytes(24).toString("base64url"))')
  sed -i "s/^MQTT_BACKEND_PASSWORD=.*/MQTT_BACKEND_PASSWORD=$secret/" .env
fi
(cd backend && npm install --no-fund --no-audit)
(cd firmware && "$PIO" run -e sim)
(cd app && flutter pub get && flutter build web --release --no-web-resources-cdn)
(cd backend && npm run seed)
echo "Setup done. Start the demo with scripts/demo.sh"
