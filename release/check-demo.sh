#!/usr/bin/env bash
# Runs the image as the hosted demo runs it (Stage 5b), and checks that it is look only. Its record is made by its seed
# as the database's owner, then served as its reader alone, with the demo setting on, behind a proxy that ends HTTPS
# (ALLOWED_HOSTS, PROVENANCE_PIPELINE_ASSUME_SSL). Checked:
#   - served as a user that could write, it serves nothing;
#   - every page answers under the banner, kept out of search engines, and another name is refused;
#   - a change is refused with one line, sent back over HTTPS, and changes nothing;
#   - its reader can write nothing, even asked directly;
#   - no background jobs, nothing tried to write, and no MCP server.
# Then it removes all of it.
#
# Its own network, containers and port, so it never touches anything else on the machine. CI runs it on each image it
# builds (.github/workflows/image.yml):
#
#   IMAGE=provenance-pipeline:local bash release/check-demo.sh
set -euo pipefail

image="${IMAGE:?name the image to check: IMAGE=... bash release/check-demo.sh}"
name=provenance-demo-check
port="${PORT:-3398}"
url="http://127.0.0.1:$port"
host=demo.example # the name it is served under, as the hosted demo's is provenance.pzlabs.tech
reader=provenance_demo_reader
work="$(mktemp -d)"

cleanup() {
  docker rm -f "$name" "$name-db" >/dev/null 2>&1 || true
  docker network rm "$name" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

fail() {
  echo "Failed: $*"
  docker logs --tail 80 "$name" 2>&1 || true
  exit 1
}

as_demo=(-e PROVENANCE_PIPELINE_DEMO=1 -e PROVENANCE_PIPELINE_DATABASE_HOST=db -e PROVENANCE_PIPELINE_DATABASE_NAME=provenance_pipeline_demo)
owner=(-e PROVENANCE_PIPELINE_DATABASE_USERNAME=provenance_pipeline -e PROVENANCE_PIPELINE_DATABASE_PASSWORD=check-owner)
reading=(-e PROVENANCE_PIPELINE_DATABASE_USERNAME="$reader" -e PROVENANCE_PIPELINE_DATABASE_PASSWORD=check-reader)

docker network create "$name" >/dev/null
docker run -d --name "$name-db" --network "$name" --network-alias db \
  -e POSTGRES_USER=provenance_pipeline -e POSTGRES_PASSWORD=check-owner postgres:16 >/dev/null
# Ready over TCP: a new database's first start runs a server on its socket alone, then stops it for the real one.
ready() { docker exec "$name-db" pg_isready -h 127.0.0.1 -U provenance_pipeline >/dev/null 2>&1; }
for _ in $(seq 1 90); do ready && break; sleep 1; done
ready || { docker logs --tail 40 "$name-db" 2>&1; fail "its database didn't start"; }

started=$SECONDS
docker run --rm --network "$name" "${as_demo[@]}" "${owner[@]}" \
  -e PROVENANCE_PIPELINE_DEMO_READER="$reader" -e PROVENANCE_PIPELINE_DEMO_READER_PASSWORD=check-reader \
  "$image" bin/rails demo:seed >"$work/seed.log" 2>&1 || { tail -40 "$work/seed.log"; fail "the seed didn't make the demo"; }
made=$(grep "The demo's record is made" "$work/seed.log") || fail "the seed didn't say what it made"
echo "seeded as the database's owner in $((SECONDS - started))s: ${made:0:110}..."

# The app, as the hosted demo serves it, connected as the user given.
serve() {
  docker rm -f "$name" >/dev/null 2>&1 || true
  docker run -d --name "$name" --network "$name" "${as_demo[@]}" "$@" -e ALLOWED_HOSTS="$host" \
    -e PROVENANCE_PIPELINE_ASSUME_SSL=1 -p "127.0.0.1:$port:3000" "$image" >/dev/null
  for _ in $(seq 1 120); do
    [ "$(curl -s -o /dev/null -w '%{http_code}' "$url/up")" = 200 ] && return 0
    sleep 1
  done
  fail "it didn't answer its health check"
}
page() { curl -s -o "$work/page.html" -D "$work/headers" -w '%{http_code}' -H "Host: ${2:-$host}" "$url$1"; }
companies() { docker exec "$name" bin/rails runner 'print Company.count' 2>/dev/null; }

serve "${owner[@]}"
code=$(page /)
[ "$code" = 503 ] || fail "served as the database's owner, it answered $code"
grep -q "could change its record" "$work/page.html" || fail "it didn't say why it serves nothing"
echo "served as a user that could write: nothing served"

serve "${reading[@]}"
for path in / /applications /roles /companies /review /audit "/audit?view=checks" /profile /agents /about; do
  code=$(page "$path")
  [ "$code" = 200 ] || fail "$path answered $code"
  grep -q "a made-up job search, not a real record" "$work/page.html" || fail "$path has no banner"
  grep -qi "^x-robots-tag: noindex, nofollow" "$work/headers" || fail "$path isn't kept out of search engines"
done
page /companies >/dev/null
grep -q "Fabrikam" "$work/page.html" || fail "the demo's companies aren't there"
for list in /applications /roles /companies; do # each list's records, as their own pages
  page "$list" >/dev/null
  for path in $(grep -oE 'href="/(applications|roles|companies)/[0-9a-f-]{36}"' "$work/page.html" | cut -d'"' -f2 | sort -u | head -5); do
    code=$(page "$path")
    [ "$code" = 200 ] || fail "$path answered $code"
  done
done
code=$(page / rebound.example)
[ "$code" = 403 ] || fail "a page answered another name ($code)"
echo "every page answers under its banner, kept out of search engines, as its reader; another name refused"

# A change, as a browser posts it: refused before anything runs (the token isn't even read), back over HTTPS.
before=$(companies)
code=$(curl -s -o /dev/null -D "$work/headers" -w '%{http_code}' -H "Host: $host" \
  --data-urlencode "link=https://contoso.example" "$url/companies")
[ "$code" = 303 ] || fail "a change answered $code"
location=$(grep -i '^location:' "$work/headers" | tr -d '\r' | cut -d' ' -f2)
[ "$location" = "https://$host/" ] || fail "a change was sent back to $location, not over HTTPS behind its proxy"
[ "$(companies)" = "$before" ] || fail "a change was made"
echo "a change refused, sent back over HTTPS, the record as it was"

if docker exec "$name" bin/rails runner 'Company.create!(name: "Northwind", domain: "northwind-check.example")' >"$work/write.log" 2>&1; then
  fail "its reader wrote to the record"
fi
grep -qE "ReadOnlySqlTransaction|InsufficientPrivilege|permission denied" "$work/write.log" ||
  { tail -5 "$work/write.log"; fail "its reader's write failed for another reason"; }
echo "its reader can write nothing, even asked directly"

if docker exec -i "$name" bin/mcp-server </dev/null >"$work/mcp.out" 2>"$work/mcp.err"; then fail "the MCP server started"; fi
grep -q "The demo has no MCP server" "$work/mcp.err" || fail "the MCP server didn't say why it doesn't start"
[ ! -s "$work/mcp.out" ] || fail "the MCP server wrote on its protocol's channel"

docker logs "$name" >"$work/app.log" 2>&1
grep -q "its record is made by its seed" "$work/app.log" || fail "its start didn't leave the record to the seed"
if docker top "$name" -eo args | grep -qi "solid.queue"; then fail "it started background jobs"; fi
if grep -qE "ReadOnlySqlTransaction|InsufficientPrivilege|permission denied" "$work/app.log"; then
  fail "something tried to write: $(grep -m1 -oE '(ReadOnlySqlTransaction|InsufficientPrivilege|permission denied).{0,120}' "$work/app.log")"
fi
echo "no background jobs, nothing tried to write, and no MCP server"

echo "The image serves the demo look only, as the hosted demo runs it."
