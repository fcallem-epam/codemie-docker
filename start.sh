#!/bin/bash
set -e
cd "$(dirname "$0")"

DETACH=false
NAME=""
for arg in "$@"; do
  case "$arg" in
    -d|--detach) DETACH=true ;;
    *) NAME="$arg" ;;
  esac
done

if [ "$DETACH" = true ] && [ -z "$NAME" ]; then
  echo "ERROR: usage: ./start.sh [-d] [name] (-d needs a name so you can reattach)"
  exit 1
fi

if [ -n "$NAME" ] && [ -n "$(docker ps -q -f "name=^${NAME}$")" ]; then
  echo "==> '${NAME}' is already running; attaching (detach with Ctrl-p Ctrl-q)"
  exec docker attach "$NAME"
fi

mkdir -p docker/direnv docker/claude-sessions

# Load .envrc if direnv is available (picks up ENABLE_* vars without needing `direnv allow`)
# Users can also just export the vars in their shell before running this script
if [ -f .envrc ] && command -v direnv &>/dev/null; then
  eval "$(direnv export bash 2>/dev/null)" || source .envrc 2>/dev/null || true
fi

# Create a bind-mounted code dir as the current user (Docker would create it as root)
case "${CODE_DIR:-}" in /*) mkdir -p "$CODE_DIR" ;; esac

export IMAGE_VARIANT="${IMAGE_VARIANT:-full}"
# Old names from before the minimal/dev/full split: otherwise a stale :developer image would run
case "$IMAGE_VARIANT" in
  developer) echo "==> IMAGE_VARIANT=developer is now 'full'; update your .envrc"; IMAGE_VARIANT=full ;;
  bare) echo "==> IMAGE_VARIANT=bare is now 'minimal'; update your .envrc"; IMAGE_VARIANT=minimal ;;
esac

docker image inspect "epam-codemie-code:${IMAGE_VARIANT}" >/dev/null 2>&1 || ./build.sh "$IMAGE_VARIANT"

# GH_TOKEN is short-lived — always fetch fresh from the host gh session
export GH_TOKEN="$(gh auth token)"

# Build optional volume flags from ENABLE_* env vars
OPTIONAL_VOLS=()
[ "${ENABLE_GITCONFIG:-false}"        = "true" ] && OPTIONAL_VOLS+=(-v "${HOME}/.gitconfig:/home/epam/.gitconfig:ro")
[ "${ENABLE_NPMRC:-false}"            = "true" ] && OPTIONAL_VOLS+=(-v "${HOME}/.npmrc:/home/epam/.npmrc:ro")
[ "${ENABLE_WAKATIME:-false}"         = "true" ] && OPTIONAL_VOLS+=(-v "${HOME}/.wakatime.cfg:/home/epam/.wakatime.cfg:ro")

# ENABLE_MANAGED_SETTINGS: mount a local managed-settings/managed-settings.json into /etc/claude-code/.
# The named volume for /etc/claude-code has been removed from compose.yaml so this
# bind-mount is the single source of truth.
if [ "${ENABLE_MANAGED_SETTINGS:-false}" = "true" ]; then
  HOST_MANAGED="/Library/Application Support/ClaudeCode/managed-settings.json"
  if [ ! -f managed-settings/managed-settings.json ]; then
    if [ -f "${HOST_MANAGED}" ]; then
      echo "==> Seeding managed-settings/managed-settings.json from host system path..."
      cp "${HOST_MANAGED}" managed-settings/managed-settings.json
      [ -f "${HOST_MANAGED%.json}.version" ] && cp "${HOST_MANAGED%.json}.version" managed-settings/managed-settings.version || true
    else
      echo "ERROR: ENABLE_MANAGED_SETTINGS=true but managed-settings/managed-settings.json not found."
      echo "       Start from the template: cp managed-settings/managed-settings.example.json managed-settings/managed-settings.json"
      exit 1
    fi
  fi
  OPTIONAL_VOLS+=(-v "$(pwd)/managed-settings/managed-settings.json:/etc/claude-code/managed-settings.json:ro")
  [ -f managed-settings/managed-settings.version ] && OPTIONAL_VOLS+=(-v "$(pwd)/managed-settings/managed-settings.version:/etc/claude-code/managed-settings.version:ro")
fi

# Unpinned Claude updates itself: keep its versions and launcher across --rm restarts.
# Named volumes start as a copy of the image's files.
# shortcut: anything later baked into ~/.local/bin is hidden by the volume; `docker volume rm epam-codemie-claude-bin` to reseed
if [ -z "$(docker image inspect -f '{{index .Config.Labels "claude-code.pinned"}}' "epam-codemie-code:${IMAGE_VARIANT}")" ]; then
  OPTIONAL_VOLS+=(-v epam-codemie-claude-bin:/home/epam/.local/bin -v epam-codemie-claude-versions:/home/epam/.local/share/claude)
fi

RUN_ARGS=()
[ -n "$NAME" ] && RUN_ARGS+=(--name "$NAME")
[ "$DETACH" = true ] && RUN_ARGS+=(-d)

docker compose run --rm \
  "${RUN_ARGS[@]}" \
  "${OPTIONAL_VOLS[@]}" \
  claude

[ "$DETACH" = true ] && echo "==> Running in background. Attach: ./start.sh ${NAME}   Logs: docker logs ${NAME}"
