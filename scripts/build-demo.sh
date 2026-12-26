#!/bin/sh
# The static browser demo in app/build/web: the web app plus its in-page backend.
set -eu
cd "$(dirname "$0")/.."
(cd app && flutter pub get --enforce-lockfile && flutter build web --release --no-web-resources-cdn --no-wasm-dry-run --dart-define=DEMO=true)
(cd backend && npm run build:demo)
