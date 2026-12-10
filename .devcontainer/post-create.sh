#!/bin/bash
# Runs once, the first time the container is created (devcontainer.json's
# postCreateCommand). Firewall init happens later, in postStartCommand,
# since iptables state doesn't survive a container being recreated and has
# to be reasserted on every start, not just the first — see this repo's
# README.md.
set -euo pipefail

echo "== oh-my-pi devcontainer: post-create =="
echo "user:      $(whoami)"
echo "workspace: $(pwd)"

if command -v omp >/dev/null 2>&1; then
    echo "omp:       $(omp --version 2>&1 || echo 'installed, version unknown')"
else
    echo "omp:       WARNING — not found on PATH"
fi

echo "state dir: /home/vscode/.omp $( [ -d /home/vscode/.omp ] && echo '(present)' || echo '(MISSING)' )"
echo ""
echo "Firewall and health checks run on container start (postStartCommand)."
