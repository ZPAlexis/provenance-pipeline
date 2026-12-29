#!/usr/bin/env bash
# Starts the release from an image as a user's machine runs it (release/compose.yaml), and checks that it answers:
# the health check, every page, another name refused, a backup in the folder mapped in, the worker's Chromium, the MCP
# server through docker exec as Claude Desktop starts it, and a second start on the record the first made. Then it
# removes all of it, its record included.
#
# As a project of its own (provenance-pipeline-check: its own containers, volumes, port and backups folder), so it
# never touches an install on the same machine. CI runs it on each image it builds (.github/workflows/image.yml):
#
#   IMAGE=provenance-pipeline:local bash release/check-image.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
export PROVENANCE_PIPELINE_IMAGE="${IMAGE:?name the image to check: IMAGE=... bash release/check-image.sh}"
export PROVENANCE_PIPELINE_CONTAINER=provenance-pipeline-check
export PROVENANCE_PIPELINE_PORT="${PORT:-3399}"
backups="$(mktemp -d)"
# On a Linux host a folder mapped in keeps its owner and mode (Docker Desktop maps them for Mac and Windows): the
# container's user must be able to write to it.
chmod 777 "$backups"
export PROVENANCE_PIPELINE_BACKUPS="$backups"
compose=(docker compose -p provenance-pipeline-check -f "$here/compose.yaml")
container="$PROVENANCE_PIPELINE_CONTAINER"
url="http://127.0.0.1:$PROVENANCE_PIPELINE_PORT"
touch "$here/api-key.txt" # as the release holds it, empty: no key, every check free

cleanup() {
  "${compose[@]}" down -v --remove-orphans >/dev/null 2>&1 || true
  rm -rf "$backups"
}
trap cleanup EXIT

fail() {
  echo "Failed: $*"
  "${compose[@]}" logs --tail 80 app || true
  exit 1
}

page() { curl -s -o /dev/null -w '%{http_code}' -H "Host: $2" "$url$1"; }

started=$SECONDS
"${compose[@]}" up -d --wait --wait-timeout 300 >/dev/null 2>&1 || fail "it didn't become healthy"
echo "first start: healthy after $((SECONDS - started))s, on an empty record"

for path in / /applications /roles /companies /review /audit "/audit?view=checks" /profile /agents /about; do
  code=$(page "$path" "localhost:$PROVENANCE_PIPELINE_PORT")
  [ "$code" = 200 ] || fail "$path answered $code"
done
echo "every page answers"

code=$(page / rebound.example)
[ "$code" = 403 ] || fail "a page answered another name ($code): no DNS rebinding protection"
echo "another name refused"

"${compose[@]}" exec -T app bin/rails db:backup >/dev/null || fail "no backup"
ls "$backups"/*.dump >/dev/null 2>&1 || fail "the backup isn't in the folder mapped in"
echo "a backup, in the folder mapped in"

# The guide's restore, as a user runs it: something added after that backup, the app stopped, the backup restored
# (pg_restore 17, the image's, into PostgreSQL 16), and the something gone.
companies() { docker exec "$container" bin/rails runner 'print Company.count' 2>/dev/null; }
docker exec "$container" bin/rails runner 'Company.create!(name: "Acme", domain: "acme.example")' >/dev/null 2>&1 ||
  fail "couldn't add a company to restore over"
[ "$(companies)" = 1 ] || fail "the company added isn't there"
"${compose[@]}" stop app >/dev/null 2>&1
"${compose[@]}" run --rm -T app bin/rails release:restore >"$backups/restore.log" 2>&1 || {
  cat "$backups/restore.log"
  fail "the restore didn't run"
}
grep -q "^Restored " "$backups/restore.log" || fail "the restore didn't say it restored"
"${compose[@]}" up -d --wait --wait-timeout 300 >/dev/null 2>&1 || fail "it didn't start again after the restore"
[ "$(companies)" = 0 ] || fail "the restore left the record as it was"
echo "a backup restored, the record as it was backed up first"

rendered=$(docker exec "$container" bash -c 'cd workers/verifier && uv run --quiet python -c "
from playwright.sync_api import sync_playwright
with sync_playwright() as playwright:
    browser = playwright.chromium.launch()
    page = browser.new_page()
    page.set_content(\"<h1>Rendered</h1>\")
    print(page.inner_text(\"h1\"))
    browser.close()
"') || fail "the worker's Chromium didn't start"
[ "$rendered" = Rendered ] || fail "the worker's Chromium rendered: $rendered"
echo "the worker's Chromium renders a page"

# An MCP session, as a client holds one: started, its tools listed, the record read.
session() {
  printf '%s\n' \
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"check-image","version":"1"}}}' \
    '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
    '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
    '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_company_status","arguments":{"company":"no-such-company.example"}}}'
}
answered() {
  grep -q '"add_by_link"' <<<"$1" || fail "$2 lists no add_by_link"
  grep -q 'No company matches' <<<"$1" || fail "$2 didn't read the record"
}

answers=$(session | docker exec -i "$container" bin/mcp-server 2>/dev/null) || fail "the MCP server didn't run"
answered "$answers" "the MCP server"
echo "the MCP server answers through docker exec, and reads the record"

# Claude Desktop's extension, as Claude Desktop's built-in Node runs it (its stdin and stdout streams, not file
# handles), where Node is here: CI's runners have it.
if command -v node >/dev/null 2>&1; then
  PROVENANCE_PIPELINE_CONTAINER="$container" node "$here/check-extension.js" "$here/extension/server/index.js" 2>/dev/null ||
    fail "the extension didn't reach the MCP server"
fi

started=$SECONDS
"${compose[@]}" restart app >/dev/null 2>&1
"${compose[@]}" up -d --wait --wait-timeout 300 >/dev/null 2>&1 || fail "it didn't become healthy again"
# Read to the end, not with grep -q: that stops at the first match, and the log, cut off while still writing, then
# fails the pipe (pipefail) with the line there.
"${compose[@]}" logs app | grep "The newest backup:" >/dev/null || fail "the second start didn't keep a backup first"
echo "second start: healthy after $((SECONDS - started))s, the record backed up first"

echo "The image runs as the release runs it: $(docker image inspect "$PROVENANCE_PIPELINE_IMAGE" --format '{{.Size}}' |
  awk '{ printf "%.0f MB", $1 / 1e6 }')."
