#!/usr/bin/env bash
# Starts a new, empty Immich in Docker (server, PostgreSQL and Valkey; no machine learning, which
# the app does not need) and fills it with the library of scripts/immich-fixtures.py. For the live
# tests of the Immich client, on a machine of no other use: containers of earlier runs with the same
# names (immich-test-*) are removed, with what they held.
#
#   scripts/start-immich.sh <server image> <work folder>
#
# Writes the server's API key to <work folder>/key. PYTHON: an interpreter with pillow, pillow-heif,
# numpy and tifffile. Uses the host's ports 2283, 5432 and 6379.
set -euo pipefail
image="$1"; work="$2"
here="$(cd "$(dirname "$0")" && pwd)"
database="tensorchord/vchord-postgres:pg18-v1.0.0"
valkey="valkey/valkey:9"
mkdir -p "$work"
docker rm -f -v immich-test-server immich-test-db immich-test-valkey > /dev/null 2>&1 || true
docker pull -q "$image" & docker pull -q "$database" & docker pull -q "$valkey" & wait
docker run -d --name immich-test-valkey --network host "$valkey" > /dev/null
docker run -d --name immich-test-db --network host --shm-size 128m \
  -e POSTGRES_USER=postgres -e POSTGRES_PASSWORD=insecure-test-only -e POSTGRES_DB=immich "$database" > /dev/null
# Over TCP: the server that only prepares the new database listens on its socket alone.
for _ in $(seq 60); do docker exec immich-test-db pg_isready -q -h 127.0.0.1 -U postgres -d immich && break; sleep 1; done
docker run -d --name immich-test-server --network host -e DB_HOSTNAME=127.0.0.1 -e DB_USERNAME=postgres \
  -e DB_PASSWORD=insecure-test-only -e DB_DATABASE_NAME=immich -e REDIS_HOSTNAME=127.0.0.1 "$image" > /dev/null
for _ in $(seq 120); do curl -sf http://127.0.0.1:2283/api/server/ping > /dev/null && break; sleep 1; done
"${PYTHON:-python3}" "$here/immich-fixtures.py" http://127.0.0.1:2283 "$work/files" > "$work/fixtures.log" || { cat "$work/fixtures.log"; exit 1; }
tail -1 "$work/fixtures.log" > "$work/key"
sed '$d' "$work/fixtures.log"
