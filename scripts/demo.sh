#!/bin/sh
# Broker, backend (serving the web app) and two simulated greenhouses.
set -eu
cd "$(dirname "$0")/.."
docker compose up -d broker
trap 'kill 0' INT TERM EXIT
(cd backend && exec npm start) &
(cd backend && exec npm run simulate) &
echo "Open http://127.0.0.1:8787 and sign in with DEMO_EMAIL / DEMO_PASSWORD from .env"
wait
