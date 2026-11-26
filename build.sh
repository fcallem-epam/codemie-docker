#!/bin/bash
set -e
cd "$(dirname "$0")"

VARIANT="${1:-developer}"
case "$VARIANT" in
  bare|developer) ;;
  *) echo "ERROR: usage: ./build.sh [bare|developer]"; exit 1 ;;
esac

if [ ! -d docker/claude-config ] || [ ! -f docker/claude.json ]; then
  echo "ERROR: docker/claude-config/ and docker/claude.json are missing; copy your Claude config into this folder first."
  exit 1
fi

docker build --target "$VARIANT" -t "epam-codemie-code:$VARIANT" .
echo "Built: epam-codemie-code:$VARIANT"
