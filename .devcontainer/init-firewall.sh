#!/bin/bash
set -euo pipefail  # Exit on error, undefined vars, and pipeline failures
IFS=$'\n\t'       # Stricter word splitting

if [ "${DEVCONTAINER_FIREWALL:-1}" = "0" ]; then
    echo "DEVCONTAINER_FIREWALL=0 — skipping firewall setup"
    exit 0
fi

# `postStartCommand` reruns this script on every container start, and `-F`
# only flushes rules — it never resets a chain's default policy. So if a
# PREVIOUS run finished by setting policy DROP, and THIS run aborts partway
# (e.g. an unresolvable domain below) after the flush but before the
# ACCEPT rules are back in place, the container is left with default-DROP
# and no allow rules at all — a full lockout, not a safe fallback. Reset to
# ACCEPT on any early exit so a failed run fails open instead: the container
# stays reachable (this firewall is defense-in-depth on top of Docker's own
# isolation, not the sole boundary — DEVCONTAINER_FIREWALL=0 already accepts
# "no firewall" as a supported state) and you can still get a shell to fix
# whatever broke and rerun update-allowlist.sh.
trap 'iptables -P INPUT ACCEPT; iptables -P OUTPUT ACCEPT; iptables -P FORWARD ACCEPT; echo "init-firewall.sh failed — reset to ACCEPT (fail-open), see error above" >&2' ERR

# 1. Extract Docker DNS info BEFORE any flushing
DOCKER_DNS_RULES=$(iptables-save -t nat | grep "127\.0\.0\.11" || true)

# Flush existing rules and delete existing ipsets so re-running this script
# (e.g. via update-allowlist.sh after DEVCONTAINER_EXTRA_DOMAINS changes) is
# idempotent rather than additive.
iptables -F
iptables -X
iptables -t nat -F
iptables -t nat -X
iptables -t mangle -F
iptables -t mangle -X
ipset destroy allowed-domains 2>/dev/null || true

# 2. Selectively restore ONLY internal Docker DNS resolution
if [ -n "$DOCKER_DNS_RULES" ]; then
    echo "Restoring Docker DNS rules..."
    iptables -t nat -N DOCKER_OUTPUT 2>/dev/null || true
    iptables -t nat -N DOCKER_POSTROUTING 2>/dev/null || true
    echo "$DOCKER_DNS_RULES" | xargs -L 1 iptables -t nat
else
    echo "No Docker DNS rules to restore"
fi

# Allow DNS and localhost before any restrictions
iptables -A OUTPUT -p udp --dport 53 -j ACCEPT
iptables -A INPUT -p udp --sport 53 -j ACCEPT
iptables -A OUTPUT -p tcp --dport 22 -j ACCEPT
iptables -A INPUT -p tcp --sport 22 -m state --state ESTABLISHED -j ACCEPT
iptables -A INPUT -i lo -j ACCEPT
iptables -A OUTPUT -o lo -j ACCEPT

# Create ipset with CIDR support
ipset create allowed-domains hash:net

# Fetch GitHub meta information and aggregate + add their IP ranges
echo "Fetching GitHub IP ranges..."
gh_ranges=$(curl -s https://api.github.com/meta)
if [ -z "$gh_ranges" ]; then
    echo "ERROR: Failed to fetch GitHub IP ranges"
    exit 1
fi

if ! echo "$gh_ranges" | jq -e '.web and .api and .git' >/dev/null; then
    echo "ERROR: GitHub API response missing required fields"
    exit 1
fi

echo "Processing GitHub IPs..."
while read -r cidr; do
    if [[ ! "$cidr" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}/[0-9]{1,2}$ ]]; then
        echo "ERROR: Invalid CIDR range from GitHub meta: $cidr"
        exit 1
    fi
    echo "Adding GitHub range $cidr"
    ipset add allowed-domains "$cidr"
done < <(echo "$gh_ranges" | jq -r '(.web + .api + .git)[]' | aggregate -q)

# Baseline domains: package registries the build/agent depend on, plus the
# AI provider APIs oh-my-pi itself calls out to. Anything beyond this is
# opt-in via DEVCONTAINER_EXTRA_DOMAINS rather than hardcoded here, since the
# full provider list oh-my-pi supports (40+) is far larger than any one
# project will actually use.
BASE_DOMAINS=(
    "registry.npmjs.org"
    "pypi.org"
    "files.pythonhosted.org"
    "api.github.com"
    "objects.githubusercontent.com"
    "raw.githubusercontent.com"
    "api.anthropic.com"
    "api.openai.com"
    "generativelanguage.googleapis.com"
    "openrouter.ai"
    "litellm.product-ai-us.app.underdefense.com"
)

EXTRA_DOMAINS=()
if [ -n "${DEVCONTAINER_EXTRA_DOMAINS:-}" ]; then
    IFS=',' read -r -a EXTRA_DOMAINS <<< "$DEVCONTAINER_EXTRA_DOMAINS"
    IFS=$'\n\t'
fi

resolve_domain() {
    local domain="$1" required="$2"
    echo "Resolving $domain..."
    local ips
    ips=$(dig +noall +answer A "$domain" | awk '$4 == "A" {print $5}')
    if [ -z "$ips" ]; then
        if [ "$required" = "1" ]; then
            echo "ERROR: Failed to resolve $domain"
            exit 1
        else
            echo "WARNING: Failed to resolve $domain (from DEVCONTAINER_EXTRA_DOMAINS) — skipping, not blocking the rest of the allowlist"
            return 0
        fi
    fi

    while read -r ip; do
        if [[ ! "$ip" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]]; then
            if [ "$required" = "1" ]; then
                echo "ERROR: Invalid IP from DNS for $domain: $ip"
                exit 1
            else
                echo "WARNING: Invalid IP from DNS for $domain: $ip — skipping"
                continue
            fi
        fi
        echo "Adding $ip for $domain"
        ipset add allowed-domains "$ip" 2>/dev/null || true
    done < <(echo "$ips")
}

for domain in "${BASE_DOMAINS[@]}"; do
    resolve_domain "$domain" 1
done

for domain in "${EXTRA_DOMAINS[@]}"; do
    domain=$(echo "$domain" | xargs)  # trim whitespace
    [ -z "$domain" ] && continue
    resolve_domain "$domain" 0
done

# Get host IP from default route
HOST_IP=$(ip route | grep default | cut -d" " -f3)
if [ -z "$HOST_IP" ]; then
    echo "ERROR: Failed to detect host IP"
    exit 1
fi

HOST_NETWORK=$(echo "$HOST_IP" | sed "s/\.[0-9]*$/.0\/24/")
echo "Host network detected as: $HOST_NETWORK"

iptables -A INPUT -s "$HOST_NETWORK" -j ACCEPT
# iptables -A OUTPUT -d "$HOST_NETWORK" -j ACCEPT
for port in 8080 9223; do   # the app's published ports (+ 9223 for a host browser, see "Letting the agent use a browser")
  iptables -A OUTPUT -d "$HOST_IP" -p tcp --dport "$port" -j ACCEPT
done

# Default deny, then punch the specific holes above back open
iptables -P INPUT DROP
iptables -P FORWARD DROP
iptables -P OUTPUT DROP

iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT

iptables -A OUTPUT -m set --match-set allowed-domains dst -j ACCEPT

iptables -A OUTPUT -j REJECT --reject-with icmp-admin-prohibited

echo "Firewall configuration complete"
echo "Verifying firewall rules..."
if curl --connect-timeout 5 https://example.com >/dev/null 2>&1; then
    echo "ERROR: Firewall verification failed - was able to reach https://example.com"
    exit 1
else
    echo "Firewall verification passed - unable to reach https://example.com as expected"
fi

if ! curl --connect-timeout 5 https://api.github.com/zen >/dev/null 2>&1; then
    echo "ERROR: Firewall verification failed - unable to reach https://api.github.com"
    exit 1
else
    echo "Firewall verification passed - able to reach https://api.github.com as expected"
fi
