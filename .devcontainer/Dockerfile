ARG VARIANT=jammy
FROM mcr.microsoft.com/devcontainers/base:${VARIANT}

ARG TZ
ENV TZ="$TZ"
ENV DEVCONTAINER=true

# --- OS packages ---------------------------------------------------------
# fd-find and bat ship under renamed binaries on Debian/Ubuntu to avoid
# clashing with unrelated packages that already own `fd`/`bat` — symlinked
# to their upstream names below so muscle memory and oh-my-pi's own shelling
# out to `fd`/`bat` both work.
RUN apt-get update && apt-get install -y --no-install-recommends \
  fzf \
  ripgrep \
  fd-find \
  bat \
  jq \
  unzip \
  less \
  gnupg2 \
  iptables \
  ipset \
  iproute2 \
  dnsutils \
  aggregate \
  vim \
  socat \
    && ln -s "$(command -v fdfind)" /usr/local/bin/fd \
  && ln -s "$(command -v batcat)" /usr/local/bin/bat \
  && apt-get clean && rm -rf /var/lib/apt/lists/*

RUN git config --system --add safe.directory '*'

# Create the workspace and the oh-my-pi state dir up front so the named
# volume devcontainer.json mounts at /home/vscode/.omp (see that file's
# `mounts` comment) comes up owned by vscode instead of Docker's default
# root:root for a freshly created volume.
RUN mkdir -p /workspace /home/vscode/.omp && \
  chown -R vscode:vscode /workspace /home/vscode/.omp

WORKDIR /workspace

# --- Bun + oh-my-pi --------------------------------------------------------
# oh-my-pi ships as the npm package @oh-my-pi/pi-coding-agent and requires
# Bun >= 1.3.14 to run; the base image is deliberately generic (no Node/Bun),
# so Bun is installed here the same way the Claude Code reference Dockerfile
# installs `uv` on top of a base image that doesn't ship Python — a add-on
# runtime, not a base-image swap.
ARG BUN_VERSION=1.4.4
ENV BUN_INSTALL=/usr/local/share/bun
ENV PATH="$BUN_INSTALL/bin:$PATH"
RUN mkdir -p "$BUN_INSTALL" && chown -R vscode:vscode "$BUN_INSTALL"

USER vscode

RUN curl -fsSL https://bun.sh/install | bash -s "bun-v${BUN_VERSION}"

# Installed during image build (not postCreateCommand) so the version is
# pinned and cached in a Docker layer instead of re-fetched on every
# container create — see devcontainer-poc.md's "Agent Installation" section.
ARG OMP_VERSION=latest
RUN bun install -g "@oh-my-pi/pi-coding-agent@${OMP_VERSION}"

ENV SHELL=/bin/zsh
ENV EDITOR=nano
ENV VISUAL=nano

# --- Firewall --------------------------------------------------------------
USER root
COPY init-firewall.sh update-allowlist.sh health-check.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/init-firewall.sh /usr/local/bin/update-allowlist.sh /usr/local/bin/health-check.sh && \
  echo "vscode ALL=(root) NOPASSWD:SETENV: /usr/local/bin/init-firewall.sh, /usr/local/bin/update-allowlist.sh" > /etc/sudoers.d/vscode-firewall && \
  chmod 0440 /etc/sudoers.d/vscode-firewall

USER vscode
