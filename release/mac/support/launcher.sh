#!/bin/bash
# What the Mac launchers do (Stage 5a): each .command in the folder above runs one action of this, in Terminal.
#   start      Docker Desktop started if it isn't, the newest 1.x fetched when online, the app and its database
#              started, the browser opened.
#   stop       a backup of the record, then the app and its database stopped. Nothing is removed.
#   connect    started if it isn't, then Claude Desktop opens the extension, to install.
#   uninstall  after a typed word: a last backup, then the app, the record and the images removed; the backups kept
#              unless you say otherwise.
# The release's .github/workflows/image.yml runs it on Linux too (release/check-launchers.sh), with macOS's own
# commands stood in for.
set -u

action="${1:-start}"
release="$(cd "$(dirname "$0")/.." && pwd)"
port="${PROVENANCE_PIPELINE_PORT:-3300}"
url="http://localhost:$port"
# Beside the release's folder, never inside it: deleting that folder keeps them.
export PROVENANCE_PIPELINE_BACKUPS="${PROVENANCE_PIPELINE_BACKUPS:-$HOME/Provenance Pipeline Backups}"
backups="$PROVENANCE_PIPELINE_BACKUPS"
extension="$release/Provenance Pipeline.mcpb"
container=provenance-pipeline
source_label="org.opencontainers.image.source=https://github.com/ZPAlexis/provenance-pipeline"

say() { printf '%s\n' "$*"; }
stop_here() {
  say ""
  say "$*"
  exit 1
}
# What the user types, asked on the terminal (the question goes to stderr: the answer alone is what is returned).
ask() {
  local answer
  printf '%s ' "$1" >&2
  read -r answer || answer=""
  printf '%s' "$answer"
}

# macOS holds back a file downloaded from the web until it is opened once by hand. This one was, so the others in
# the folder needn't be.
xattr -dr com.apple.quarantine "$release" 2>/dev/null || true

find_docker() {
  local candidate
  for candidate in "$(command -v docker 2>/dev/null)" /usr/local/bin/docker /opt/homebrew/bin/docker \
    "$HOME/.docker/bin/docker" /Applications/Docker.app/Contents/Resources/bin/docker; do
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then
      printf '%s' "$candidate"
      return 0
    fi
  done
  return 1
}

docker="$(find_docker)" ||
  stop_here "Docker Desktop isn't installed. Install it (https://www.docker.com/products/docker-desktop/), open it once, then try again."
PATH="$(dirname "$docker"):$PATH" # Docker's own helpers sit beside it
export PATH

compose() { "$docker" compose --project-directory "$release" -f "$release/compose.yaml" "$@"; }
docker_running() { "$docker" info >/dev/null 2>&1; }
running() { [ "$("$docker" inspect --format '{{.State.Running}}' "$container" 2>/dev/null)" = true ]; }

ensure_docker() {
  docker_running && return 0
  say "Starting Docker Desktop..."
  open -a Docker 2>/dev/null ||
    stop_here "Docker Desktop couldn't be opened. Open it yourself, wait until it says it is running, then try again."
  local tries=0
  while [ "$tries" -lt 90 ]; do
    tries=$((tries + 1))
    sleep 2
    docker_running && return 0
  done
  stop_here "Docker Desktop didn't start within three minutes. Open it, wait until it says it is running, then try again."
}

start_app() {
  mkdir -p "$backups"
  [ -f "$release/api-key.txt" ] || : >"$release/api-key.txt"
  # The backups folder, kept in the release's .env too, so the guide's restore command finds it.
  grep -q '^PROVENANCE_PIPELINE_BACKUPS=' "$release/.env" 2>/dev/null ||
    printf "PROVENANCE_PIPELINE_BACKUPS='%s'\n" "$backups" >>"$release/.env"
  say "Fetching the newest version (skipped when offline)..."
  compose pull --ignore-pull-failures
  local image
  for image in $(compose config --images 2>/dev/null); do
    "$docker" image inspect "$image" >/dev/null 2>&1 ||
      stop_here "Couldn't download Provenance Pipeline (about 500 MB the first time). Check this computer's internet connection, then try again."
  done
  say "Starting Provenance Pipeline (the first start takes a little longer)..."
  if ! compose up --detach --wait --wait-timeout 300; then
    compose logs --tail 30 app
    stop_here "Provenance Pipeline didn't start: the lines above say why. Try again, or see the guide."
  fi
  # Earlier versions an update left behind: never one in use, never another app's.
  "$docker" image prune --force --filter "label=$source_label" >/dev/null 2>&1 || true
}

backup() {
  say "Backing up your record..."
  # Given no input: it would take what the user types next, meant for the question after it.
  if compose exec -T app bin/rails db:backup </dev/null >/dev/null 2>&1; then
    say "Backed up to $backups"
    return 0
  fi
  return 1
}

claude_open() { pgrep -x Claude >/dev/null 2>&1; }

case "$action" in
start)
  ensure_docker
  start_app
  say ""
  say "Provenance Pipeline is running: $url"
  [ -n "${PROVENANCE_PIPELINE_NO_BROWSER:-}" ] || open "$url" 2>/dev/null || true # a check sets it
  if claude_open; then
    say "Claude Desktop is open: quit it and open it again, or turn the Provenance Pipeline extension off and on in its Extensions settings, so its tools connect."
  fi
  say "You can close this window. Stop Provenance Pipeline stops it."
  ;;

stop)
  docker_running || {
    say "Docker Desktop isn't running, so Provenance Pipeline is already stopped."
    exit 0
  }
  if running; then
    backup || say "The backup didn't work. Stopping anyway: your record is kept."
  fi
  compose stop
  say ""
  say "Stopped. Your record is kept: Start Provenance Pipeline brings it back."
  ;;

connect)
  ensure_docker
  running || start_app
  [ -d /Applications/Claude.app ] || [ -d "$HOME/Applications/Claude.app" ] ||
    stop_here "Claude Desktop isn't installed. Install it (https://claude.ai/download), open it once, then try again."
  say ""
  say "Claude Desktop opens the extension: click Install."
  open -a Claude "$extension" ||
    stop_here "Claude Desktop couldn't open it. In Claude Desktop's Settings, open Extensions (under Desktop app), click Install Extension, and pick \"Provenance Pipeline.mcpb\" in this folder."
  ;;

uninstall)
  say "This removes Provenance Pipeline from this computer, and your record with it."
  say "A last backup is made first. Your backups are kept unless you say otherwise at the end."
  [ "$(ask "Type remove to go on, anything else to stop:")" = remove ] || {
    say "Nothing was removed."
    exit 0
  }
  ensure_docker
  if "$docker" volume inspect provenance-pipeline_db >/dev/null 2>&1; then
    running || compose up --detach --wait --wait-timeout 300 >/dev/null 2>&1
    if ! backup; then
      [ "$(ask "The last backup didn't work. Type remove again to remove it all the same:")" = remove ] || {
        say "Nothing was removed."
        exit 0
      }
    fi
  fi
  say "Removing the app, your record and its images..."
  compose down --volumes --remove-orphans
  images="$("$docker" image ls --quiet --filter "label=$source_label" | sort -u)"
  [ -z "$images" ] || "$docker" image rm --force $images >/dev/null 2>&1
  "$docker" image rm postgres:16 >/dev/null 2>&1 || true # kept if another container uses it

  say ""
  if ls "$backups"/*.dump >/dev/null 2>&1; then
    say "Your backups are in: $backups"
    say "They are the only copy of your record now. The guide says how to restore one."
    if [ "$(ask "Type delete to delete them too, anything else to keep them:")" = delete ]; then
      rm -f "$backups"/*.dump
      rmdir "$backups" 2>/dev/null || true
      say "Deleted."
    else
      say "Kept."
    fi
  fi
  say ""
  say "Provenance Pipeline is removed. What is left:"
  say "- this folder: delete it yourself"
  say "- the extension in Claude Desktop, if you installed it: in its Settings, Extensions (under Desktop app), Provenance Pipeline > Uninstall"
  say "- Docker Desktop: uninstall it like any app if you no longer need it"
  ;;

*)
  stop_here "Unknown action: $action (start, stop, connect or uninstall)"
  ;;
esac
