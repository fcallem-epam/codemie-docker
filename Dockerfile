# Three images, each built on the previous one: minimal → dev → full.
# Extra packages for dev and full are listed in packages/ (see README).

FROM --platform=linux/amd64 ubuntu:24.04 AS minimal

ENV DEBIAN_FRONTEND=noninteractive

# Base tools (sudo must be installed before useradd touches /etc/sudoers)
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    git \
    openssh-client \
    vim-tiny \
    zsh \
    sudo \
    && rm -rf /var/lib/apt/lists/*

# Create the non-root user
# Sudo is scoped to only what's needed at runtime: writing managed-settings
# FIXME: regular users are not supposed to modify them
RUN useradd -m -s /usr/bin/zsh epam \
    && echo 'epam ALL=(ALL) NOPASSWD: /usr/bin/tee /etc/claude-code/*' >> /etc/sudoers

# Node.js 24
RUN curl -fsSL https://deb.nodesource.com/setup_24.x | bash - \
    && apt-get install -y nodejs \
    && rm -rf /var/lib/apt/lists/*

# Node ships corepack but does not enable it; link pnpm/yarn into /usr/bin as root,
# since a non-root `corepack enable` fails with EACCES on /usr/bin
RUN corepack enable

# codemie-code, in one layer so nothing is stored twice:
# - an unreleased codemie-code build in vendor/*.tgz replaces the npm one (see README)
# - codemie-opencode ships musl/baseline variants its launcher never picks (~440MB)
# - chown here, not in a later layer, so epam owns it without a copy of every file
# - the npm cache lives in a BuildKit cache mount, not in the image
RUN --mount=type=bind,source=vendor,target=/tmp/vendor \
    --mount=type=cache,target=/root/.npm \
    CODEMIE="$(ls /tmp/vendor/*.tgz 2>/dev/null || echo @codemieai/code)" \
    && npm i -gy $CODEMIE \
    && find /usr/lib/node_modules/@codemieai/code/node_modules/@codemieai -maxdepth 1 \
    \( -name 'codemie-opencode-*-musl' -o -name 'codemie-opencode-*-baseline' \) -exec rm -rf {} + \
    && chown -R epam:epam /usr/lib/node_modules

# managed-settings dir — created as root, owned by epam (still root here)
RUN mkdir -p /etc/claude-code && chown epam:epam /etc/claude-code

USER epam
ENV HOME=/home/epam
ENV EDITOR=vi VISUAL=vi
WORKDIR /home/epam

# Managed-policy memory: ~/.claude is shadowed by the compose bind mount, /etc/claude-code is not
COPY image/CLAUDE.md image/DEV-GUIDELINES.md /etc/claude-code/

# ~/.claude and ~/.claude.json are not baked in: compose bind-mounts both from docker/,
# and copying them here busted the layer cache on every Claude session
COPY --chown=epam:epam --chmod=755 entrypoint.sh /home/epam/entrypoint.sh

# Created as epam so the named volume mounted here starts writable
RUN mkdir -p /home/epam/dev

# Optional personal configs — mount at runtime via compose.yaml, not baked in:
#   ~/.gitconfig   → -v ~/.gitconfig:/home/epam/.gitconfig:ro
#   ~/.npmrc       → -v ~/.npmrc:/home/epam/.npmrc:ro
#   ~/.wakatime.cfg → -v ~/.wakatime.cfg:/home/epam/.wakatime.cfg:ro

# Without a ~/.zshrc, zsh opens its new-user setup wizard on every start
RUN echo '# minimal image: no shell setup' > /home/epam/.zshrc

# Claude Code, native installer (it self-updates; start.sh keeps its files in volumes).
# CLAUDE_CODE_VERSION=x.y.z pins it instead: no self-updates, start.sh mounts no volumes.
ARG CLAUDE_CODE_VERSION=
LABEL claude-code.pinned=${CLAUDE_CODE_VERSION}
ENV DISABLE_AUTOUPDATER=${CLAUDE_CODE_VERSION:+1}
# npm/pnpm global installs go to epam's home: /usr/bin, where npm links bins by default, is root's
ENV NPM_CONFIG_PREFIX=/home/epam/.npm-global PNPM_HOME=/home/epam/.local/share/pnpm
ENV PATH="/home/epam/.local/bin:/home/epam/.npm-global/bin:/home/epam/.local/share/pnpm/bin:${PATH}"
RUN curl -fsSL https://claude.ai/install.sh | bash -s -- ${CLAUDE_CODE_VERSION}

WORKDIR /home/epam/dev/
ENTRYPOINT ["/home/epam/entrypoint.sh"]

FROM minimal AS dev

USER root
RUN --mount=type=bind,source=packages,target=/tmp/packages \
    apt-get update && apt-get install -y --no-install-recommends \
    $(sed 's/#.*//' /tmp/packages/dev.apt) \
    && rm -rf /var/lib/apt/lists/* \
    && ln -s /usr/bin/fdfind /usr/local/bin/fd

# Not in Ubuntu 24.04's apt, or too old for LazyVim there: release binaries.
# Into /usr/local/bin, not ~/.local/bin, which start.sh shadows with a volume.
ARG NVIM_VERSION=0.12.7
ARG LAZYGIT_VERSION=0.66.3
ARG TREE_SITTER_VERSION=0.27.2
RUN curl -fsSL "https://github.com/neovim/neovim/releases/download/v${NVIM_VERSION}/nvim-linux-x86_64.tar.gz" \
    | tar -xz -C /opt \
    && ln -s /opt/nvim-linux-x86_64/bin/nvim /usr/local/bin/nvim \
    && curl -fsSL "https://github.com/jesseduffield/lazygit/releases/download/v${LAZYGIT_VERSION}/lazygit_${LAZYGIT_VERSION}_linux_x86_64.tar.gz" \
    | tar -xz -C /usr/local/bin lazygit \
    && curl -fsSL "https://github.com/tree-sitter/tree-sitter/releases/download/v${TREE_SITTER_VERSION}/tree-sitter-linux-x64.gz" \
    | gunzip > /usr/local/bin/tree-sitter \
    && chmod +x /usr/local/bin/tree-sitter

USER epam
ENV EDITOR=nvim VISUAL=nvim

RUN printf '%s\n' 'eval "$(direnv hook zsh)"' 'alias vim=nvim' > /home/epam/.zshrc

# LazyVim: install the plugins pinned in lazy-lock.json
COPY --chown=epam:epam home/.config/nvim/ /home/epam/.config/nvim/
# Parser installs are async: wait for them, or +qa leaves them writing into ~/.cache/nvim while rm runs
RUN nvim --headless "+Lazy! restore" \
      "+lua require('nvim-treesitter').install(LazyVim.opts('nvim-treesitter').ensure_installed):wait(600000)" +qa \
    && rm -rf /home/epam/.cache/nvim

FROM dev AS full

USER root
RUN --mount=type=bind,source=packages,target=/tmp/packages \
    apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    gnupg \
    $(sed 's/#.*//' /tmp/packages/full.apt) \
    && rm -rf /var/lib/apt/lists/*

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

# Homebrew refuses to run as root
USER epam

# Extra global npm packages, as epam into ~/.npm-global; npm's cache stays out of the image
RUN --mount=type=bind,source=packages,target=/tmp/packages \
    --mount=type=cache,target=/home/epam/.npm,uid=1001,gid=1001 \
    npm i -gy $(sed 's/#.*//' /tmp/packages/full.npm)

ENV AWS_PAGER=''
ENV HOMEBREW_PREFIX=/home/epam/.brew
ENV PATH="/home/epam/.brew/bin:/home/epam/.brew/sbin:${PATH}"

RUN curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh -o /tmp/brew-install.sh \
    && NONINTERACTIVE=1 bash /tmp/brew-install.sh --path=/home/epam/.brew \
    && rm /tmp/brew-install.sh

# One brew run for packages/full.brew; owner/tap/formula entries get their tap added and trusted.
# ~/.brew is not a volume: the image is the only source, so add tools to the list to keep them.
# Downloads go to a BuildKit cache mount (uid = epam) instead of the image.
RUN --mount=type=bind,source=packages,target=/tmp/packages \
    --mount=type=cache,target=/home/epam/.cache/Homebrew,uid=1001,gid=1001 \
    FORMULAE="$(sed 's/#.*//' /tmp/packages/full.brew)" \
    && for TAP in $(printf '%s\n' $FORMULAE | grep '/.*/' | sed 's|/[^/]*$||' | sort -u); do \
    brew tap "$TAP" && brew trust "$TAP" || exit 1; \
    done \
    && HOMEBREW_NO_AUTO_UPDATE=1 brew install $FORMULAE

# wheelhouse skills/agents for Claude Code (non-interactive installer; --copy so the
# result is self-contained inside the image instead of symlinks into the download dir)
# ponytail: layer cache freezes the release — rebuild without cache to pick up a newer one
RUN curl -fsSL https://github.com/bitIO/wheelhouse/releases/latest/download/get.sh | bash -s -- --claude --copy

RUN git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh.git /home/epam/.oh-my-zsh \
    && git clone --depth 1 https://github.com/romkatv/powerlevel10k.git /home/epam/.oh-my-zsh/custom/themes/powerlevel10k \
    && git clone --depth 1 --branch 0.44.1 https://github.com/junegunn/fzf.git /home/epam/.fzf \
    && git clone --depth 1 https://github.com/zdharma-continuum/zinit.git /home/epam/.local/share/zinit/zinit.git

# Extension point: dotfiles dropped in home/ land in $HOME (replaces dev's ~/.zshrc)
COPY --chown=epam:epam home/ /home/epam/

# Pre-fetch the zinit plugins so the first shell start needs no network
RUN zsh -ic exit
