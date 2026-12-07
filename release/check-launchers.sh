#!/usr/bin/env bash
# Runs the Mac launchers (Stage 5a) from the release's own zip, against an image, as a user would: Start, Stop (a
# backup), Start again on the same record, and Uninstall with its typed answers. On Linux, macOS's own commands are
# stood in for (open; xattr is absent and skipped); the rest is the real Docker. CI runs it after the image check
# (.github/workflows/image.yml):
#
#   IMAGE=provenance-pipeline:check bash release/check-launchers.sh
#
# It runs as the release itself runs (project provenance-pipeline, port 3300), and Uninstall removes every image that
# carries the release's label: on a machine without an install, so CI's, unless FORCE=1.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
image="${IMAGE:?name the image to run: IMAGE=... bash release/check-launchers.sh}"
if [ "${CI:-}" != true ] && [ "${FORCE:-}" != 1 ]; then
  echo "It runs as an install does, and removes the release's images: on CI only, or with FORCE=1."
  exit 1
fi

work="$(mktemp -d)"
trap 'docker compose -p provenance-pipeline -f "$work/Provenance Pipeline/compose.yaml" down -v >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
${PYTHON:-python3} "$here/package.py" --version 0.0.0-check --image "$image" --out "$work/dist" >/dev/null
unzip -q "$work/dist/Provenance-Pipeline-0.0.0-check-Mac.zip" -d "$work"
release="$work/Provenance Pipeline"
mkdir -p "$work/stubs"
printf '#!/bin/sh\nexit 0\n' >"$work/stubs/open"
chmod +x "$work/stubs/open"
backups="$work/backups"
# On a Linux host a folder mapped in keeps its owner and mode (Docker Desktop maps them for Mac and Windows): made
# here, writable by the container's user, before Start makes it as this user's alone.
mkdir -p "$backups"
chmod 777 "$backups"
# Under Git Bash on Windows, a path Docker reads from a file too (the .env Start writes): C:/Users/...
command -v cygpath >/dev/null 2>&1 && backups="$(cygpath -m "$backups")"
export PATH="$work/stubs:$PATH" PROVENANCE_PIPELINE_BACKUPS="$backups" PROVENANCE_PIPELINE_NO_BROWSER=1

fail() {
  echo "Failed: $*"
  exit 1
}
running() { [ "$(docker inspect --format '{{.State.Running}}' provenance-pipeline 2>/dev/null)" = true ]; }

# Run as unzipped: its executable bit survives the zip, or this fails.
"$release/Start Provenance Pipeline.command" >"$work/start.log" 2>&1 || { cat "$work/start.log"; fail "Start"; }
curl -fsS -o /dev/null http://127.0.0.1:3300/up || fail "Start left nothing answering on 3300"
grep -q "Provenance Pipeline is running" "$work/start.log" || fail "Start didn't say it was running"
echo "Start: running on 3300"

"$release/Stop Provenance Pipeline.command" >"$work/stop.log" 2>&1 || { cat "$work/stop.log"; fail "Stop"; }
running && fail "Stop left it running"
ls "$work/backups"/*.dump >/dev/null 2>&1 || fail "Stop kept no backup"
echo "Stop: stopped, the record backed up"

# The guide's restore, typed in the release's folder: the backups folder known from the .env Start wrote alone.
grep -q "^PROVENANCE_PIPELINE_BACKUPS=" "$release/.env" || fail "Start didn't keep the backups folder in .env"
(cd "$release" && env -u PROVENANCE_PIPELINE_BACKUPS docker compose run --rm -T app bin/rails release:restore) \
  >"$work/restore.log" 2>&1 || { cat "$work/restore.log"; fail "the guide's restore"; }
grep -q "^Restored " "$work/restore.log" || fail "the guide's restore didn't say it restored"
echo "Restore, as the guide has it: the newest backup restored"

"$release/Start Provenance Pipeline.command" >/dev/null 2>&1 || fail "Start, again"
running || fail "Start, again, left it stopped"
echo "Start again: running on the same record"

printf 'keep\n' | "$release/Uninstall Provenance Pipeline.command" >"$work/kept.log" 2>&1 || fail "Uninstall, not confirmed"
grep -q "Nothing was removed" "$work/kept.log" || fail "Uninstall went on without the typed word"
running || fail "Uninstall, not confirmed, stopped it"
echo "Uninstall, not confirmed: nothing removed"

printf 'remove\ndelete\n' | "$release/Uninstall Provenance Pipeline.command" >"$work/uninstall.log" 2>&1 ||
  { cat "$work/uninstall.log"; fail "Uninstall"; }
docker volume inspect provenance-pipeline_db >/dev/null 2>&1 && fail "Uninstall left the record"
[ -z "$(docker image ls --quiet "$image")" ] || fail "Uninstall left the image"
ls "$work/backups"/*.dump >/dev/null 2>&1 && fail "Uninstall kept the backups it was told to delete"
grep -q "Extensions (under Desktop app)" "$work/uninstall.log" || fail "Uninstall didn't say how to remove the extension"
echo "Uninstall: the app, the record, the image and the backups removed; what is left said"
