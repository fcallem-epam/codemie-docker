#!/bin/bash
set -e

export PATH="/home/epam/.brew/bin:/home/epam/.brew/sbin:${PATH}"

# Only the full image has gh and brew, which use the token
if command -v gh >/dev/null && [ -z "${GH_TOKEN}" ]; then
  echo "ERROR: GH_TOKEN is required. Run: ./start.sh (it injects it automatically)"
  exit 1
fi
export HOMEBREW_GITHUB_API_TOKEN="${GH_TOKEN}"

exec zsh
