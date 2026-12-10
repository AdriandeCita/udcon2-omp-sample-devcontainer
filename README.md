# Devcontainer sample: oh-my-pi with compose-broker and a host browser

A small demo stack (`ticker` and `web`) worked on by oh-my-pi inside a
firewalled devcontainer. The devcontainer has no Docker access of its own:

- **[compose-broker](https://github.com/AdriandeCita/compose-broker)**, running
  on the host, builds and runs the stack in `compose.yaml` and exposes it to
  oh-my-pi as the `compose` MCP server (`stack_up`, `stack_status`,
  `stack_logs`, `stack_restart`, `stack_down`).
- **[chrome-devtools-mcp](https://github.com/ChromeDevTools/chrome-devtools-mcp)**,
  running inside the devcontainer, drives a Chrome running **on the host**, so
  oh-my-pi can open the app, take screenshots and read the console.

```
 host                                          devcontainer (firewalled)
 ───────────────────────────────────────       ─────────────────────────────
 compose-broker serve ── broker.sock ◄──bind mount── socat ◄── omp: compose MCP
   └─ docker compose: web :8080 ◄───────────── 172.17.0.1:8080 (curl)
 Chrome :9222 ◄── socat 172.17.0.1:9223 ◄───── chrome-devtools-mcp --browser-url
```

## Project layout

| Path | What it is |
| --- | --- |
| `compose.yaml` | The stack: `ticker` (logs a tick every second) and `web` (static page on port 8080) |
| `ticker/`, `web/` | Service sources and Dockerfiles |
| `.devcontainer/` | Devcontainer image, mounts, and the outbound firewall (`init-firewall.sh`) |
| `.mcp.json` | MCP servers: `compose` (via `socat`) and `chrome-devtools` |

## Requirements (host)

- Linux with a local Docker daemon on a unix socket (see the compose-broker
  README for what is and isn't supported), Python 3.11+, the `docker` CLI
- `socat`
- Google Chrome (or Chromium)
- VS Code with Dev Containers, or the `devcontainer` CLI

## Setup

### 1. Install compose-broker on the host

```sh
git clone https://github.com/AdriandeCita/compose-broker ~/opt/compose-broker
ln -s ~/opt/compose-broker/bin/compose-broker ~/.local/bin/compose-broker   # ~/.local/bin must be on PATH
compose-broker sandbox build    # once; downloads pinned binaries
```

### 2. Register this project and start the broker

```sh
compose-broker register udcon2-omp-sample-devcontainer /path/to/this/repo
compose-broker serve            # leave running; socket: $XDG_RUNTIME_DIR/compose-broker/broker.sock
```

`register` shows the resolved compose config and asks you to confirm it; that
is the first approval. The project name matters: the stack runs as
`cb-udcon2-omp-sample-devcontainer`.

The devcontainer side is already wired up:

- `devcontainer.json` creates `$XDG_RUNTIME_DIR/compose-broker` on the host
  (`initializeCommand`) and bind-mounts the **directory** at
  `/run/compose-broker`, so a broker restart doesn't leave a dead socket.
- The image installs `socat`, and `.mcp.json` runs
  `socat STDIO UNIX-CONNECT:/run/compose-broker/broker.sock` as the `compose`
  server.

`compose-broker snippet udcon2-omp-sample-devcontainer` prints these pieces if
you need them for another project.

### 3. Start Chrome on the host for chrome-devtools-mcp

Recent Chrome only serves remote debugging on `127.0.0.1` and refuses it on
your default profile, so run it with a separate profile and forward the port
to the Docker bridge address:

```sh
google-chrome --remote-debugging-port=9222 --user-data-dir="$HOME/.chrome-agent"
socat TCP-LISTEN:9223,bind=172.17.0.1,fork,reuseaddr TCP:127.0.0.1:9222
```

Anyone who can reach port 9223 controls that Chrome profile: keep it separate
from your everyday browsing, and keep the forward bound to the bridge address
(`172.17.0.1`), not `0.0.0.0`. If your Docker bridge uses another address,
check it with `ip route` inside the container (the `default via` address).

`.mcp.json` points chrome-devtools-mcp at it:

```json
"chrome-devtools": {
  "command": "bunx",
  "args": ["-y", "chrome-devtools-mcp@latest", "--no-usage-statistics",
           "--browser-url=http://172.17.0.1:9223"]
}
```

### 4. Build and open the devcontainer

Open the folder in VS Code and run **Dev Containers: Reopen in Container**
(or `devcontainer up --workspace-folder .`).

On start, `init-firewall.sh` blocks all outbound traffic except an allowlist.
To the host it allows only port **8080** (the app) and **9223** (Chrome).

> The firewall script is **copied into the image** (`/usr/local/bin/init-firewall.sh`).
> After editing `.devcontainer/init-firewall.sh`, **rebuild** the container;
> a restart keeps running the old copy.

### 5. Connect oh-my-pi

Start `omp` in the container. If the broker or Chrome wasn't running when it
started, run `/mcp` to reconnect. Check with:

- `compose`: `stack_status` lists the services.
- `chrome-devtools`: `curl http://172.17.0.1:9223/json/version` from the
  container prints Chrome's version.

## Day-to-day use

- Edit code, then `stack_up` (rebuilds and restarts), then check `stack_logs`.
- The app is at **http://localhost:8080** on the host, and at
  **http://172.17.0.1:8080** from inside the devcontainer. The host Chrome
  driven by chrome-devtools-mcp uses `localhost:8080`.
- Ports are published on all host interfaces (`"8080:8080"`), so the app is
  also reachable from your network unless the host firewall blocks it. Use
  `"127.0.0.1:8080:8080"` if you only need it on the host; the devcontainer
  then can't reach it.

## The demo stack

### ticker

A simple bash script that logs a tick every `TICK_INTERVAL` seconds (default: 1)
and emits a warning to stderr every `WARN_EVERY` ticks (default: 5), so both
stdout and stderr log streams have content.

Environment variables:
- `TICK_INTERVAL`: seconds between ticks
- `WARN_EVERY`: emit warning every N ticks

### web

A minimal static web server using busybox httpd, serving `index.html` on port 8080.
The build context is `web/`, demonstrating how nested contexts work with
compose-broker.

## Firewall configuration

The devcontainer runs with an outbound firewall managed by `init-firewall.sh`.
By default, it allows:

- DNS queries (port 53)
- SSH connections (port 22)
- Localhost traffic
- GitHub API and Git endpoints (web, api, git)
- Package registries: npm, PyPI, Docker Hub
- oh-my-pi AI provider APIs
- Host access on ports **8080** (app) and **9223** (Chrome)

### Adding more domains

Set `DEVCONTAINER_EXTRA_DOMAINS` in your environment (space or comma-separated)
before starting the container:

```sh
export DEVCONTAINER_EXTRA_DOMAINS="example.com api.example.org"
```

Or set it in `.devcontainer/devcontainer.json`:

```json
"containerEnv": {
  "DEVCONTAINER_EXTRA_DOMAINS": "example.com api.example.org"
}
```

Then rebuild the container. The firewall resolves these domains to IPs and
adds them to the allowlist.

### Disabling the firewall

Set `DEVCONTAINER_FIREWALL=0` before starting:

```sh
export DEVCONTAINER_FIREWALL=0
```

Or in `devcontainer.json`:

```json
"containerEnv": {
  "DEVCONTAINER_FIREWALL": "0"
}
```

### Changing `compose.yaml`

Any change to the compose configuration (services, ports, mounts, volumes)
makes `stack_up` refuse to run until you approve it on the host:

```sh
compose-broker check udcon2-omp-sample-devcontainer     # diff and policy findings
compose-broker approve udcon2-omp-sample-devcontainer
```

The running broker picks up the approval without a restart. Some things are
refused by policy and can't be approved: built services may not set `image:`,
build contexts must stay inside the project, and bind mounts are limited to
the project root. See the compose-broker README for the full list.

## Troubleshooting

| Symptom | Cause / fix |
| --- | --- |
| `compose` fails with `Executable not found in $PATH: socat` | Image built without `socat`; rebuild the devcontainer |
| `compose` connects but has no tools ("not associated with any registered project") | Project not registered: `compose-broker register ...`, then `/mcp` |
| `compose` shows "Connection closed" | Broker wasn't running when omp started; start `compose-broker serve`, then `/mcp` |
| `stack_up`: "configuration differs from the version the human approved" | Run `compose-broker approve udcon2-omp-sample-devcontainer` on the host |
| chrome-devtools: `Could not find Google Chrome executable` | `--browser-url` missing from `.mcp.json`; it's trying to launch Chrome in the container |
| Connecting to `172.17.0.1:<port>` fails with `EHOSTUNREACH` | Blocked by the devcontainer firewall; add the port in `init-firewall.sh` and **rebuild** |
| Connecting fails with `ECONNREFUSED` | Firewall allows it but nothing listens on the host: check the app's port binding, or that Chrome and the `socat` forward are running |
| DNS resolution fails for allowed domains | The firewall uses DNS-to-IP mapping at startup; domains resolved to IPs that changed need a container restart |

Broker logs: the `compose-broker serve` output, and the audit log at
`~/.local/state/compose-broker/audit.log`.

## Architecture notes

This setup demonstrates several security and isolation patterns:

1. **No Docker-in-Docker**: The devcontainer has no Docker socket access.
   compose-broker mediates all container operations from the host.

2. **Principle of least privilege**: The firewall denies all outbound traffic
   by default, allowing only explicitly permitted destinations.

3. **Approval workflow**: Changes to container configuration require explicit
   human approval before they can be deployed.

4. **Separate browser profile**: Chrome runs with a dedicated profile isolated
   from normal browsing, exposed only to the Docker bridge network.

5. **Fail-open safety**: The firewall script resets to ACCEPT on failure,
   preventing lockouts while maintaining security as defense-in-depth.
