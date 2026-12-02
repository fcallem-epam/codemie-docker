FROM --platform=linux/amd64 ubuntu:24.04 AS bare

ENV DEBIAN_FRONTEND=noninteractive

# Base tools (sudo must be installed before useradd touches /etc/sudoers)
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    ca-certificates \
    curl \
    direnv \
    git \
    jq \
    openssh-client \
    unzip \
    vim-tiny \
    zsh \
    gnupg \
    sudo \
    && rm -rf /var/lib/apt/lists/*

# Create the non-root user brew requires
# Sudo is scoped to only what's needed at runtime: writing managed-settings
# FIXME: regular users are not supposed to modify them
RUN useradd -m -s /usr/bin/zsh epam \
    && echo 'epam ALL=(ALL) NOPASSWD: /usr/bin/tee /etc/claude-code/*' >> /etc/sudoers

# AWS CLI v2
RUN curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o /tmp/awscli.zip \
    && unzip -q /tmp/awscli.zip -d /tmp/aws-install \
    && /tmp/aws-install/aws/install \
    && rm -rf /tmp/awscli.zip /tmp/aws-install

# `aws sso login` defaults to the authorization-code flow: it opens a browser and
# listens on a random localhost port. A container has neither, and Docker port
# mapping cannot reach a loopback-only listener, so force the device-code flow
# (prints a URL + code to enter on the host).
# Write the wrapper to its own file: /usr/local/bin/aws is a symlink, so redirecting
# into it would clobber the real binary and make aws exec itself.
RUN REAL_AWS="$(readlink -f /usr/local/bin/aws)" \
    && { \
    echo '#!/bin/sh'; \
    echo '# shortcut: no ports are published, so the callback cannot be reached; drop if that changes'; \
    echo 'case " $* " in *" --use-device-code "*) ;; *" sso login "*) set -- "$@" --use-device-code ;; esac'; \
    echo "exec \"${REAL_AWS}\" \"\$@\""; \
    } > /usr/local/bin/aws-wrapper \
    && chmod +x /usr/local/bin/aws-wrapper \
    && ln -sf /usr/local/bin/aws-wrapper /usr/local/bin/aws

# GitHub CLI
RUN curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
    | gpg --dearmor -o /usr/share/keyrings/githubcli-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
    > /etc/apt/sources.list.d/github-cli.list \
    && apt-get update && apt-get install -y gh \
    && rm -rf /var/lib/apt/lists/*

# Node.js 24
RUN curl -fsSL https://deb.nodesource.com/setup_24.x | bash - \
    && apt-get install -y nodejs \
    && rm -rf /var/lib/apt/lists/*

# Node ships corepack but does not enable it; link pnpm/yarn into /usr/bin as root,
# since a non-root `corepack enable` fails with EACCES on /usr/bin
RUN corepack enable

# Global packages, in one layer so nothing is stored twice:
# - an unreleased codemie-code build in vendor/*.tgz replaces the npm one (see README)
# - codemie-opencode ships musl/baseline variants its launcher never picks (~440MB)
# - chown here, not in a later layer, so epam can `npm i -g` without a 1.7GB copy
# - the npm cache lives in a BuildKit cache mount, not in the image
RUN --mount=type=bind,source=vendor,target=/tmp/vendor \
    --mount=type=cache,target=/root/.npm \
    CODEMIE="$(ls /tmp/vendor/*.tgz 2>/dev/null || echo @codemieai/code)" \
    && npm i -gy npkill ntl http-server npm-check-updates $CODEMIE \
    && find /usr/lib/node_modules/@codemieai/code/node_modules/@codemieai -maxdepth 1 \
    \( -name 'codemie-opencode-*-musl' -o -name 'codemie-opencode-*-baseline' \) -exec rm -rf {} + \
    && chown -R epam:epam /usr/lib/node_modules

# managed-settings dir — created as root, owned by epam (still root here)
RUN mkdir -p /etc/claude-code && chown epam:epam /etc/claude-code

# Switch to non-root — Homebrew refuses to run as root
USER epam
ENV HOME=/home/epam
ENV AWS_PAGER=''
ENV EDITOR=nvim VISUAL=nvim
WORKDIR /home/epam

ENV HOMEBREW_PREFIX=/home/epam/.brew
ENV PATH="/home/epam/.brew/bin:/home/epam/.brew/sbin:${PATH}"

RUN curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh -o /tmp/brew-install.sh \
    && NONINTERACTIVE=1 bash /tmp/brew-install.sh --path=/home/epam/.brew \
    && rm /tmp/brew-install.sh

# One brew run: engram and snyk from their taps, glab, linters, uv for Python tooling
# (uv-managed, no global pip packages; yamllint brings its own PyYAML), and the editor/TUIs:
# neovim (+ ripgrep, fd, tree-sitter-cli that LazyVim needs), lazygit, lazydocker.
# ~/.brew is not a volume: the image is the only source, so add tools here to keep them.
# Downloads go to a BuildKit cache mount (uid = epam) instead of the image.
RUN --mount=type=cache,target=/home/epam/.cache/Homebrew,uid=1001,gid=1001 \
    brew tap gentleman-programming/tap \
    && brew trust gentleman-programming/tap \
    && brew tap snyk/tap \
    && brew trust snyk/tap \
    && HOMEBREW_NO_AUTO_UPDATE=1 brew install gentleman-programming/tap/engram snyk/tap/snyk \
    glab yamllint shellcheck uv \
    neovim ripgrep fd tree-sitter-cli lazygit lazydocker

# wheelhouse skills/agents for Claude Code (non-interactive installer; --copy so the
# result is self-contained inside the image instead of symlinks into the download dir)
# ponytail: layer cache freezes the release — rebuild without cache to pick up a newer one
RUN curl -fsSL https://github.com/bitIO/wheelhouse/releases/latest/download/get.sh | bash -s -- --claude --copy

# Managed-policy memory: ~/.claude is shadowed by the compose bind mount, /etc/claude-code is not
COPY image/CLAUDE.md image/DEV-GUIDELINES.md /etc/claude-code/

# ~/.claude and ~/.claude.json are not baked in: compose bind-mounts both from docker/,
# and copying them here busted the layer cache on every Claude session
COPY --chown=epam:epam --chmod=755 entrypoint.sh /home/epam/entrypoint.sh

# Created as epam so the named volume mounted here starts writable
RUN mkdir -p /home/epam/dev
WORKDIR /home/epam/dev/

# Optional personal configs — mount at runtime via compose.yaml, not baked in:
#   ~/.gitconfig   → -v ~/.gitconfig:/home/epam/.gitconfig:ro
#   ~/.npmrc       → -v ~/.npmrc:/home/epam/.npmrc:ro
#   ~/.wakatime.cfg → -v ~/.wakatime.cfg:/home/epam/.wakatime.cfg:ro

RUN echo 'eval "$(direnv hook zsh)"' > /home/epam/.zshrc

# Claude Code, native installer (it self-updates; start.sh keeps its files in volumes).
# CLAUDE_CODE_VERSION=x.y.z pins it instead: no self-updates, start.sh mounts no volumes.
ARG CLAUDE_CODE_VERSION=
LABEL claude-code.pinned=${CLAUDE_CODE_VERSION}
ENV DISABLE_AUTOUPDATER=${CLAUDE_CODE_VERSION:+1}
ENV PATH="/home/epam/.local/bin:${PATH}"
RUN curl -fsSL https://claude.ai/install.sh | bash -s -- ${CLAUDE_CODE_VERSION}

ENTRYPOINT ["/home/epam/entrypoint.sh"]

FROM bare AS developer

USER root
RUN apt-get update && apt-get install -y --no-install-recommends \
    fzf \
    zoxide \
    && rm -rf /var/lib/apt/lists/*

USER epam
RUN git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh.git /home/epam/.oh-my-zsh \
    && git clone --depth 1 https://github.com/romkatv/powerlevel10k.git /home/epam/.oh-my-zsh/custom/themes/powerlevel10k \
    && git clone --depth 1 --branch 0.44.1 https://github.com/junegunn/fzf.git /home/epam/.fzf \
    && git clone --depth 1 https://github.com/zdharma-continuum/zinit.git /home/epam/.local/share/zinit/zinit.git

# Extension point: dotfiles dropped in home/ land in $HOME
COPY --chown=epam:epam home/ /home/epam/

# Pre-fetch the zinit plugins so the first shell start needs no network
RUN zsh -ic exit

# LazyVim (copied from home/.config/nvim): install the plugins pinned in lazy-lock.json
RUN nvim --headless "+Lazy! restore" +qa
