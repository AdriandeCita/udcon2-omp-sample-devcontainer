#!/bin/bash
# Re-applies the firewall allowlist without a full container rebuild — for
# when you've changed DEVCONTAINER_EXTRA_DOMAINS (or the BASE_DOMAINS list in
# init-firewall.sh itself) and want it picked up immediately. init-firewall.sh
# is idempotent (it destroys and recreates the ipset/iptables state each run),
# so this is just re-invoking it with root via the sudoers rule from the
# Dockerfile.
set -euo pipefail

if [ "$#" -gt 0 ]; then
    existing="${DEVCONTAINER_EXTRA_DOMAINS:-}"
    added="$*"
    added="${added// /,}"
    export DEVCONTAINER_EXTRA_DOMAINS="${existing:+$existing,}$added"
fi

exec sudo -E /usr/local/bin/init-firewall.sh
