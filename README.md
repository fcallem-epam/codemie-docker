# codemie-docker

Container with Claude Code and the CodeMie CLI (`@codemieai/code`), in three variants from minimal to full.

## Quick start

```bash
cp .envrc.example .envrc   # optional: ENABLE_* mounts and IMAGE_VARIANT
./build.sh                 # builds epam-codemie-code:full (or: ./build.sh minimal|dev)
./start.sh                 # interactive; ./start.sh -d <name> runs detached, ./start.sh <name> reattaches
```

`start.sh` runs the variant in `IMAGE_VARIANT` (default `full`) and builds it only if it is missing. Run `./build.sh <variant>` after changing the Dockerfile, `packages/`, `vendor/` or `home/`.

## Variants

Each variant contains the previous one. Sizes are uncompressed, as `docker images` shows them.

| Variant | Size | Adds |
|---|---|---|
| `minimal` | ~1.7 GB | Ubuntu 24.04, Node 24, CodeMie CLI, Claude Code, git, ssh, zsh, `vi` |
| `dev` | ~2.5 GB | Neovim with LazyVim (config in `home/.config/nvim`, plugins and tree-sitter parsers preinstalled), lazygit, direnv, ripgrep, fd, jq, gcc |
| `full` | ~4.4 GB | gh, AWS CLI, Homebrew with engram, snyk, glab, yamllint, shellcheck, uv and lazydocker, npkill/ntl/http-server/npm-check-updates, wheelhouse skills, oh-my-zsh + powerlevel10k + zinit, fzf, zoxide and the dotfiles in `home/` |

`lazydocker` needs a Docker socket, which is not mounted.

### Adding tools

List them in `packages/`, one per line (`#` comments allowed), and rebuild:

| File | Variant | Installed with |
|---|---|---|
| `packages/dev.apt` | dev (and full) | `apt-get` |
| `packages/full.apt` | full | `apt-get` |
| `packages/full.brew` | full | `brew`; write tap formulae as `owner/tap/formula`, the tap is added and trusted for you |
| `packages/full.npm` | full | `npm i -g` |

Tools that are not in Ubuntu's apt, or are too old there, are downloaded as release binaries in the Dockerfile's `dev` stage (Neovim, lazygit and tree-sitter; their versions are build args).

## Claude Code version

By default Claude Code updates itself, as on the host: it downloads new releases in the background and asks you to `/restart`. The updates live in the named volumes `epam-codemie-claude-bin` and `epam-codemie-claude-versions`, so they survive `--rm` restarts and image rebuilds.

To pin the version to the image instead, so it cannot change at runtime:

```bash
export CLAUDE_CODE_VERSION=2.1.334   # in .envrc
./build.sh
```

The pinned image disables the auto-updater and `start.sh` stops mounting the two volumes. Unset the variable and rebuild to go back to self-updates.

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
- **AWS SSO** (full only): `aws sso login` always uses the device-code flow.

## Unreleased codemie-code build (`vendor/`)

Pasting callback URLs needs [codemie-ai/codemie-code#913](https://github.com/codemie-ai/codemie-code/pull/913). Until it is released, the image installs `vendor/codemieai-code-*.tgz` instead of the npm package.

- Update it: in the codemie-code checkout, `npm pack --pack-destination <this repo>/vendor`, then `./build.sh`.
- Once #913 is released: delete the `.tgz` (keep `vendor/.gitkeep`) and rebuild.
