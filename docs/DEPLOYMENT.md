# Deployment

Target: one Linux host with Docker, serving `https://<subdomain>`. The full system has not
been deployed; only the browser demo is live.

## Server

1. Copy the project to the host. Create `.env` from `.env.example` with mode 600, a
   long random `MQTT_BACKEND_PASSWORD`, and `ALLOW_SIGNUP=true` only until the first
   account exists.
2. Build the web app where Flutter is installed and copy the result to
   `app/build/web`: `flutter build web --release --no-web-resources-cdn`.
3. Provision the first device. This also creates the broker's password file:

   ```sh
   docker compose --profile server build
   docker compose run --rm --no-deps -v ./broker:/broker \
     -e MQTT_PASSWD_FILE=/broker/passwd api node scripts/provision.mts gh-01
   ```

   The container runs as uid 1000, which must be able to write `broker/`. The broker
   must be able to read `broker/passwd`.
4. `docker compose --profile server up -d`
5. Put a TLS reverse proxy in front of `127.0.0.1:8787`. Disable response buffering
   for `/api/events` and allow reads of at least 60 s.
6. Create your account, set `ALLOW_SIGNUP=false`, and run
   `docker compose --profile server up -d` again.

Behind a proxy all sign-in attempts share the proxy's address, so the rate limit
applies per email. Add a per-client limit on the proxy.

## Remote devices: MQTT over TLS

Do not expose port 1883 or 18830 to the internet. Add to `broker/mosquitto.conf`:

```
listener 8883
cafile /mosquitto/config/certs/ca.crt
certfile /mosquitto/config/certs/server.crt
keyfile /mosquitto/config/certs/server.key
```

Publish 8883 in `docker-compose.yml`, define `MQTT_CA_CERT` and `MQTT_PORT 8883` in the
device's `secrets.h`, and plan certificate renewal. This path is untested.

## Backup

Back up the `api-data` volume (database), `broker/passwd` and `.env`. Stop the `api`
service first, or copy the database with SQLite's `.backup`.

## Mobile distribution

- The application id is `dev.banaei.greenpulse`.
- Release builds need your own signing key; the generated project signs release builds
  with the debug key until configured. Never commit the keystore.
- Google Play needs a developer account (paid), a privacy policy and store assets.
  A signed APK can be installed directly without it.
- iOS is not set up. It needs a Mac, `flutter create --platforms ios .` and a paid
  Apple developer account.
