# codemie-docker

Container with Claude Code and the CodeMie CLI (`@codemieai/code`), plus gh, AWS CLI, Node 24 and Homebrew.

## Quick start

```bash
cp .envrc.example .envrc   # optional: ENABLE_* mounts and IMAGE_VARIANT
./build.sh                 # builds epam-codemie-code:developer (or: ./build.sh bare)
./start.sh                 # interactive; ./start.sh -d <name> runs detached, ./start.sh <name> reattaches
```

`start.sh` builds the image only if it is missing. Run `./build.sh` after changing the Dockerfile, `vendor/` or `home/`.

## Claude Code version

By default Claude Code updates itself, as on the host: it downloads new releases in the background and asks you to `/restart`. The updates live in the named volumes `epam-codemie-claude-bin` and `epam-codemie-claude-versions`, so they survive `--rm` restarts and image rebuilds.

To pin the version to the image instead, so it cannot change at runtime:

```bash
export CLAUDE_CODE_VERSION=2.1.334   # in .envrc
./build.sh
```

The pinned image disables the auto-updater and `start.sh` stops mounting the two volumes. Unset the variable and rebuild to go back to self-updates.

Editor and TUIs: `nvim` (LazyVim, config in `home/.config/nvim`), `lazygit`, `lazydocker`. `lazydocker` needs a Docker socket, which is not mounted.

Requirements: Docker, and `gh` logged in on the host (`start.sh` passes `gh auth token` as `GH_TOKEN`).

## What is mounted

| Host | Container | Notes |
|---|---|---|
| `docker/claude-config/` | `~/.claude` | Claude settings, plugins, auth. Created empty by `build.sh` |
| `docker/claude.json` | `~/.claude.json` | Theme, trust, onboarding state |
| `docker/engram/`, `docker/direnv/` | `~/.engram`, direnv state | Persist across `--rm` restarts |
| `~/.aws`, `~/.ssh` | same | Read-only, except `~/.aws/sso` (token cache) |
| named volume `epam-codemie-code-dev`, or `CODE_DIR` | `~/dev` | Clone repos here. By default your host code folder is **not** mounted. If you set `CODE_DIR` in `.envrc` to an absolute path, that folder is mounted read-write and anything in the container can modify or delete its files |

`docker/` is gitignored: it holds your personal config and state.

Optional mounts via `.envrc`: `ENABLE_GITCONFIG`, `ENABLE_NPMRC`, `ENABLE_WAKATIME`, `ENABLE_MANAGED_SETTINGS`. The last one mounts `managed-settings/managed-settings.json` (start from `managed-settings.example.json`).

## Signing in

No ports are published. Browser callbacks cannot reach the container, so paste them instead:

- **CodeMie SSO:** `codemie profile login`, sign in in your browser, then paste the URL it fails to load into the terminal.
- **MCP servers via `codemie mcp-proxy`:** start Claude with `MCP_TIMEOUT=180000 claude`, use the server, then in another shell run `codemie mcp-auth` and paste the URL. You have 2 minutes.
- **AWS SSO:** `aws sso login` always uses the device-code flow.

## Unreleased codemie-code build (`vendor/`)

Pasting callback URLs needs [codemie-ai/codemie-code#913](https://github.com/codemie-ai/codemie-code/pull/913). Until it is released, the image installs `vendor/codemieai-code-*.tgz` instead of the npm package.

- Update it: in the codemie-code checkout, `npm pack --pack-destination <this repo>/vendor`, then `./build.sh`.
- Once #913 is released: delete the `.tgz` (keep `vendor/.gitkeep`) and rebuild.
