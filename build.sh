#!/bin/bash
set -e
cd "$(dirname "$0")"

VARIANT="${1:-developer}"
case "$VARIANT" in
  bare|developer) ;;
  *) echo "ERROR: usage: ./build.sh [bare|developer]"; exit 1 ;;
esac

# Fresh clones have no Claude config (docker/ is gitignored): start from an empty one
mkdir -p docker/claude-config
[ -f docker/claude.json ] || echo '{}' > docker/claude.json

# CLAUDE_CODE_VERSION (from .envrc) pins Claude Code; unset = latest, self-updating
docker build --target "$VARIANT" -t "epam-codemie-code:$VARIANT" \
  --build-arg "CLAUDE_CODE_VERSION=${CLAUDE_CODE_VERSION:-}" .
echo "Built: epam-codemie-code:$VARIANT"
