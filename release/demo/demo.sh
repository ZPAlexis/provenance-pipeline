#!/usr/bin/env bash
# The hosted demo (Stage 5b) on its VPS, beside the website, from the folder holding it and compose.yaml
# (~/provenance-demo). The Demo workflow copies both there over SSH and runs `deploy`; cron runs `nightly`.
#
#   bash demo.sh deploy    the image pulled (PROVENANCE_DEMO_IMAGE, kept for the nights after), the demo seeded again,
#                          served; the nightly reseed set in cron
#   bash demo.sh reseed    the demo seeded again with today's dates, on the image it runs
#   bash demo.sh nightly   reseed, into reseed.log (kept short): cron's line
#
# Seeding again makes a whole new record beside the one served (provenance_pipeline_demo_next), and only a whole one
# replaces it: the app stops for the swap alone (seconds), and a seed that fails leaves the demo served as it was.
# PROVENANCE_DEMO_PULL=0 and PROVENANCE_DEMO_CRON=0 leave out the pull and the cron line, and PROVENANCE_DEMO_ROOM_GB
# lowers the room asked for (release/check-demo-deploy.sh, on a CI runner).
set -euo pipefail
cd "$(dirname "$0")"

compose=(docker compose)
database=provenance_pipeline_demo
next="${database}_next"

# One run at a time: a deploy and the night's reseed never meet.
exec 9>.demo.lock
flock -w 1200 9 || { echo "Another run of the demo is under way: nothing done."; exit 1; }

# Its passwords, made on the first deploy and kept beside this file (compose reads .env), never in the repository.
secrets() {
  [ -f .env ] && return
  (
    umask 077
    random() { head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n'; }
    printf 'PROVENANCE_DEMO_OWNER_PASSWORD=%s\nPROVENANCE_DEMO_READER_PASSWORD=%s\n' "$(random)" "$(random)" >.env
  )
  echo "Its passwords made, in $PWD/.env."
}

# The image it runs, kept in .env for the nights after.
image() {
  [ -n "${PROVENANCE_DEMO_IMAGE:-}" ] || return 0
  grep -v '^PROVENANCE_DEMO_IMAGE=' .env >.env.next || true
  echo "PROVENANCE_DEMO_IMAGE=$PROVENANCE_DEMO_IMAGE" >>.env.next
  chmod 600 .env.next
  mv .env.next .env
}

# Room for an image (about 2 GB) and its layers: 5 GB free (PROVENANCE_DEMO_ROOM_GB).
room() {
  local free needed="${PROVENANCE_DEMO_ROOM_GB:-5}"
  free=$(df -Pk . | awk 'NR == 2 { print $4 }')
  if [ "$free" -lt $((needed * 1024 * 1024)) ]; then
    echo "Not deployed: $((free / 1024 / 1024)) GB free here, $needed GB needed."
    exit 1
  fi
  echo "Room: $((free / 1024 / 1024)) GB free on disk; memory: $(free -m | awk '/^Mem:/ { print $7 " MB available of " $2 }')."
}

psql() { "${compose[@]}" exec -T db psql -U provenance_pipeline -d postgres -v ON_ERROR_STOP=1 -Atq "$@"; }
exists() { [ "$(psql -c "SELECT 1 FROM pg_database WHERE datname = '$1'")" = 1 ]; }

reseed() {
  local started=$SECONDS
  "${compose[@]}" up -d --wait --wait-timeout 120 db >/dev/null

  # A whole new record, beside the one served; the seed's guards hold for it as for any (its name says demo).
  if ! "${compose[@]}" run --rm -T -e PROVENANCE_PIPELINE_DATABASE_NAME="$next" seed >seed.log 2>&1; then
    tail -n 40 seed.log
    echo "$(date -u +%FT%TZ) The seed failed: the demo is served as it was."
    exit 1
  fi
  tail -n 1 seed.log

  # The swap, the app stopped for it alone, and started again whatever happens.
  local stopped=$SECONDS
  trap '"${compose[@]}" up -d app >/dev/null 2>&1 || true' EXIT
  "${compose[@]}" stop app >/dev/null 2>&1 || true
  if exists "$database"; then psql -c "ALTER DATABASE $database RENAME TO ${database}_old"; fi
  psql -c "ALTER DATABASE $next RENAME TO $database"
  psql -c "DROP DATABASE IF EXISTS ${database}_old"
  "${compose[@]}" up -d --wait --wait-timeout 300 app >/dev/null
  trap - EXIT
  echo "$(date -u +%FT%TZ) Seeded again in $((SECONDS - started))s, served again after $((SECONDS - stopped))s."
}

# Each night at 03:17 on the VPS's clock (UTC on most servers), so its "two days ago" stays two days ago.
nightly_in_cron() {
  if ! command -v crontab >/dev/null 2>&1; then
    echo "No cron here: the demo won't be seeded again each night."
    return
  fi
  local line="17 3 * * * bash $PWD/demo.sh nightly"
  { crontab -l 2>/dev/null | grep -vF "demo.sh nightly" || true; echo "$line"; } | crontab -
  echo "Seeded again each night: $line"
}

case "${1:-}" in
  deploy)
    room
    secrets
    image
    [ "${PROVENANCE_DEMO_PULL:-1}" = 0 ] || "${compose[@]}" pull --quiet app db
    reseed
    docker image prune -f >/dev/null
    [ "${PROVENANCE_DEMO_CRON:-1}" = 0 ] || nightly_in_cron
    ;;
  reseed)
    reseed
    ;;
  nightly)
    [ -f reseed.log ] && tail -n 400 reseed.log >reseed.log.kept && mv reseed.log.kept reseed.log
    exec >>reseed.log 2>&1
    reseed
    ;;
  *)
    echo "Usage: bash demo.sh deploy|reseed|nightly"
    exit 2
    ;;
esac
