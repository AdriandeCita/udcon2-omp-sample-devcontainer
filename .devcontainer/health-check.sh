#!/bin/bash
# Sanity-checks the devcontainer after firewall init: run manually any time
# with `.devcontainer/health-check.sh`, or automatically from postStartCommand.
set -uo pipefail

pass=0
fail=0

check() {
    local desc="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        echo "  OK   $desc"
        pass=$((pass + 1))
    else
        echo "  FAIL $desc"
        fail=$((fail + 1))
    fi
}

echo "== firewall =="
if [ "${DEVCONTAINER_FIREWALL:-1}" = "0" ]; then
    echo "  SKIP firewall disabled (DEVCONTAINER_FIREWALL=0)"
else
    check "default OUTPUT policy is DROP" bash -c "sudo iptables -S OUTPUT | head -1 | grep -q '\-P OUTPUT DROP'"
    check "example.com is blocked" bash -c "! curl --connect-timeout 5 -s https://example.com >/dev/null"
fi

echo "== network =="
check "DNS resolution works" dig +short github.com
check "github.com reachable" curl --connect-timeout 5 -s https://api.github.com/zen
check "npm registry reachable" curl --connect-timeout 5 -s https://registry.npmjs.org

echo "== oh-my-pi =="
check "omp on PATH" command -v omp
if command -v omp >/dev/null 2>&1; then
    echo "  version: $(omp --version 2>&1 || echo unknown)"
fi
check ".omp state dir mounted" test -d /home/vscode/.omp

echo ""
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
