#!/usr/bin/env bash
# Deploys the hosted demo as its VPS does (Stage 5b): release/demo's compose.yaml and demo.sh, in a folder of their own,
# beside a stand-in for the website's network, where the website's Caddy reaches it. Checked:
#   - the first deploy makes its passwords, seeds it and serves it, reached as Caddy reaches it;
#   - seeding again swaps in a whole new record, with the app stopped for the swap alone, and leaves nothing behind;
#   - a seed that fails leaves the demo served as it was.
# Then it removes all of it. The pull and the cron line are left out (the image is the one just built).
#
# CI runs it on the image it builds for Intel and AMD, as the VPS runs (.github/workflows/image.yml):
#
#   IMAGE=provenance-pipeline:local bash release/check-demo-deploy.sh
set -euo pipefail

image="${IMAGE:?name the image to check: IMAGE=... bash release/check-demo-deploy.sh}"
here="$(cd "$(dirname "$0")" && pwd)"
folder="$(mktemp -d)/provenance-demo"
website=provenance-demo-check-website
export PROVENANCE_DEMO_IMAGE="$image" PROVENANCE_DEMO_WEBSITE_NETWORK="$website"
export PROVENANCE_DEMO_PULL=0 PROVENANCE_DEMO_CRON=0
export PROVENANCE_DEMO_ROOM_GB=1 # a runner has less room than the VPS

mkdir -p "$folder"
cp "$here/demo/compose.yaml" "$here/demo/demo.sh" "$folder/"

compose() { docker compose -f "$folder/compose.yaml" "$@"; }
# Before the first deploy makes its passwords, compose reads none: stand-ins, to take down whatever started.
anyway() { PROVENANCE_DEMO_OWNER_PASSWORD=x PROVENANCE_DEMO_READER_PASSWORD=x compose "$@"; }

cleanup() {
  anyway down -v --remove-orphans >/dev/null 2>&1 || true
  docker network rm "$website" >/dev/null 2>&1 || true
  rm -rf "$(dirname "$folder")"
}
trap cleanup EXIT

fail() {
  echo "Failed: $*"
  anyway logs --tail 60 app 2>&1 || true
  exit 1
}

# As the website's Caddy reaches it: by name, on the website's network, under the demo's address.
through_caddy() {
  docker run --rm --network "$website" --entrypoint curl "$image" -s -o /dev/null -w '%{http_code}' \
    -H "Host: provenance.pzlabs.tech" "http://provenance-demo:3000$1"
}
sql() { compose exec -T db psql -U provenance_pipeline -d "$1" -Atq -c "$2"; }
seeded_at() { sql provenance_pipeline_demo "SELECT value FROM ar_internal_metadata WHERE key = 'provenance_pipeline_demo'"; }
# The demo's databases: the one served, and any a swap left (the image's own provenance_pipeline, made empty for its
# user, isn't one).
databases() { sql postgres "SELECT string_agg(datname, ' ' ORDER BY datname) FROM pg_database WHERE datname LIKE 'provenance_pipeline_demo%'"; }

docker network create "$website" >/dev/null

started=$SECONDS
bash "$folder/demo.sh" deploy >"$folder/deploy.log" 2>&1 || { cat "$folder/deploy.log"; fail "the first deploy didn't serve it"; }
grep -q "Its passwords made" "$folder/deploy.log" || fail "the first deploy made no passwords"
[ "$(stat -c %a "$folder/.env")" = 600 ] || fail "its passwords can be read by others"
[ "$(through_caddy /applications)" = 200 ] || fail "it doesn't answer as the website's Caddy reaches it"
first=$(seeded_at)
echo "first deploy: seeded and served in $((SECONDS - started))s, reached as Caddy reaches it"

bash "$folder/demo.sh" reseed >"$folder/reseed.log" 2>&1 || { cat "$folder/reseed.log"; fail "seeding again failed"; }
[ "$(seeded_at)" != "$first" ] || fail "seeding again left the record as it was"
[ "$(databases)" = provenance_pipeline_demo ] || fail "seeding again left databases behind: $(databases)"
[ "$(through_caddy /)" = 200 ] || fail "it isn't served after seeding again"
echo "seeded again: $(grep -o 'served again after [0-9]*s' "$folder/reseed.log"), nothing left behind"

# A seed that fails: where the next record goes, a database holding something the seed didn't make, which it refuses.
second=$(seeded_at)
sql postgres "CREATE DATABASE provenance_pipeline_demo_next" >/dev/null
sql provenance_pipeline_demo_next "CREATE TABLE audit_events (id integer); INSERT INTO audit_events VALUES (1)" >/dev/null
if bash "$folder/demo.sh" reseed >"$folder/failed.log" 2>&1; then fail "a seed that should fail didn't"; fi
grep -q "served as it was" "$folder/failed.log" || fail "a failed seed didn't say the demo is served as it was"
[ "$(seeded_at)" = "$second" ] || fail "a failed seed changed the demo served"
[ "$(through_caddy /)" = 200 ] || fail "a failed seed left the demo unserved"
echo "a seed that fails: the demo served as it was"

echo "The demo deploys as its VPS runs it."
