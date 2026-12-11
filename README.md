# PokaYoke AppFlow

Audience: recipients of the released binary tarballs. If you are running AppFlow from a source checkout, this document is not for you; see the source README in the private repository.

---

## What this is

PokaYoke AppFlow ships as **obfuscated, self-contained Linux binaries**. Every artifact in a release is either a Nuitka-compiled executable, an obfuscated JS bundle, or a wrapper script. There is no Python installation step, no `pip install`, and no source compilation on the customer side. The only runtime dependency is a working license file.

Three artifacts are published per build:

| Artifact | Purpose |
|---|---|
| `appflow-appflow-bridge-nuitka-linux-x86_64-<BUILD>.tar.gz` | The three main executables: `appflow-cli`, `appflow-mcp`, `appflow-bridge`. Also ships `start-appflow-bridge.sh` and `pokayoke-control.sh`. |
| `skills-binaries-<BUILD>.tar.gz` | The 17 language-specific skill binaries plus their Python wrappers. |
| `skills-javascript-node-<BUILD>.tar.gz` | The Node.js graph generator (obfuscated JS) and its vendored license module. Requires Node.js 18+ and a one-time `npm install` at the consumer side. |

Each `.tar.gz` has a `.asc` sidecar (detached ASCII-armored GPG signature). Always verify before extracting. §11 covers signature verification.

Release URL: **https://releases.poka-yoke.app/latest/**. `manifest.json` and `index.html` at that prefix list every file with byte size and download link.

---

## Requirements

| Item | Minimum | Notes |
|---|---|---|
| OS | Linux x86_64 | glibc ≥ 2.35. Ubuntu 22.04+ / Debian 12+ tested. |
| Kernel | Any modern | No netfilter requirements unless you use transparent proxy (§10). |
| Disk | ~1 GB free | The `skills-binaries` tarball is ~400 MB uncompressed. |
| Network | HTTPS egress to `poka-yoke.app` | Or a working HTTP/SOCKS proxy (§10). |
| License | Active PokaYoke license | Free 30-day trial at https://poka-yoke.app. |
| Node.js (optional) | 18+ | Only if you plan to use `skills-javascript-node`. |

No Python, no virtual environment, no `pip`, no build tools.

---

## Quick start

```bash
# 1. Download and verify
cd ~/opt
BASE=https://releases.poka-yoke.app/latest
BUILD=ca03031-20261210T212910Z   # replace with the current build ID

curl -fsSLO "$BASE/appflow-appflow-bridge-nuitka-linux-x86_64-$BUILD.tar.gz"
curl -fsSLO "$BASE/appflow-appflow-bridge-nuitka-linux-x86_64-$BUILD.tar.gz.asc"
curl -fsSLO "$BASE/skills-binaries-$BUILD.tar.gz"
curl -fsSLO "$BASE/skills-binaries-$BUILD.tar.gz.asc"

gpg --verify "appflow-appflow-bridge-nuitka-linux-x86_64-$BUILD.tar.gz.asc" \
             "appflow-appflow-bridge-nuitka-linux-x86_64-$BUILD.tar.gz"
gpg --verify "skills-binaries-$BUILD.tar.gz.asc" \
             "skills-binaries-$BUILD.tar.gz"

# 2. Extract both into the SAME directory — they merge into one tree
mkdir -p ~/opt/appflow && cd ~/opt/appflow
tar xzf ~/opt/appflow-appflow-bridge-nuitka-linux-x86_64-$BUILD.tar.gz
tar xzf ~/opt/skills-binaries-$BUILD.tar.gz

# 3. Place your license
mkdir -p ~/.pokayoke
cp /path/to/downloaded/license.json ~/.pokayoke/license.json
chmod 600 ~/.pokayoke/license.json

# 4. Smoke test — this exercises the license gate end-to-end
./appflow.dist/appflow-cli --help

# 5. Start the bridge viewer
./appflow-bridge.dist/appflow-bridge
# → open http://localhost:8080
```

If step 4 prints usage text with no `LicenseError` and step 5 brings up the viewer, you are operational.

---

## Artifact layout

After extracting both tarballs into the same directory:

```
~/opt/appflow/
├── appflow.dist/
│   ├── appflow-cli                 ← main CLI
│   └── ... (shared libraries, bundled Python modules)
├── appflow-mcp.dist/
│   └── appflow-mcp                 ← MCP stdio server
├── appflow-bridge.dist/
│   ├── appflow-bridge              ← bridge service (FastAPI + viewer)
│   └── appflow_bridge/viewer/      ← static viewer assets served by the bridge
├── start-appflow-bridge.sh         ← one-liner launcher for the bridge
├── pokayoke-control.sh             ← start|stop|restart|status helper
└── skills-binaries/                ← from the second tarball
    ├── wrappers/                   ← 17 Python wrappers, flat directory
    │   ├── graph_generator_python.py
    │   ├── instrumentation_tool_python.py
    │   ├── ... (all 17 files)
    ├── python/
    │   ├── graph_generator_python.dist/
    │   │   ├── graph_generator_python   ← executable
    │   │   └── ... (shared libraries, bundled modules)
    │   └── ... (6 more python .dist dirs)
    ├── javascript/
    │   └── ... (6 javascript .dist dirs)
    └── javakotlin/scripts/
        └── ... (4 javakotlin .dist dirs)
```

Each `.dist/` directory is a self-contained executable environment. The binary inside reads its own bundled libraries; you do not need any system Python or packages.

The `skills-javascript-node-<BUILD>.tar.gz` extracts separately:

```
<your-chosen-dir>/
├── graph_generator_js.js           ← obfuscated JS graph generator
├── package.json                    ← declares typescript dependency
├── README.md
└── vendor/poka-yoke-licensing/     ← vendored license module
```

Running it requires `node` ≥ 18 and a one-time `npm install` inside that directory. §8 covers usage.

---

## One-time setup — license

### Where to get a license

Sign up for the free 30-day trial at **https://poka-yoke.app**. Your account portal provides a `license.json` file with the structure:

```json
{
  "email": "you@example.com",
  "product": "pokayoke",
  "license_key": "PY-xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"
}
```

Download that file and place it at the default location:

```bash
mkdir -p ~/.pokayoke
cp ~/Downloads/license.json ~/.pokayoke/license.json
chmod 600 ~/.pokayoke/license.json
```

### License file resolution

Every PokaYoke binary resolves the license in this order:

1. `$POKAYOKE_LICENSE_FILE` environment variable (absolute path)
2. `~/.pokayoke/license.json` (default)

If neither exists, or the file is present but the server rejects the key, every one-shot binary exits with code 1 at startup and a `LicenseError` message. The bridge starts, prints the error, and exits with code 2. Fail-closed by design.

### Environment variables (optional)

You do not need any environment variables for basic operation. For non-default locations:

```bash
export POKAYOKE_LICENSE_FILE=/path/to/license.json
export POKAYOKE_CONFIG_FILE=/path/to/appflow_bridge.yml   # bridge config
export POKAYOKE_DATA_DIR=/path/to/data                    # project data, snapshots
```

Add these to `~/.bashrc` or `~/.profile` to make them persistent for your user.

> **Note on `pokayoke-setup.sh`:** The interactive setup script referenced in some internal documentation is not yet shipped in the tarball. Once it is, it will create `~/.pokayoke/` and append the three environment variables to your shell profile. **It does not issue a license** — the actual `license.json` always comes from the https://poka-yoke.app portal.

---

## Configuration — `appflow_bridge.yml`

The bridge requires a YAML configuration file. It resolves in this order:

1. `--config <path>` CLI flag
2. `$POKAYOKE_CONFIG_FILE` environment variable
3. `~/.pokayoke/pokayoke.yml`

Place your config at `~/.pokayoke/pokayoke.yml` for the simplest setup. Minimal working content:

```yaml
# ~/.pokayoke/pokayoke.yml
tempo_url: http://localhost:3200
prom_url: http://localhost:9090
base_graph_path: ~/.pokayoke/data/projects/default/appflow_graph.json

projects:
  default:
    name: default
    base_graph_path: ~/.pokayoke/data/projects/default/appflow_graph.json
    service_pattern: ".*"

entry_points:
  - span_attributes:
      appflow.entry_point: "true"

heatmap:
  p95_latency_ms: 500
  error_rate_threshold: 0.05

session:
  snapshot_dir: ~/.pokayoke/data/snapshots
```

Adjust `tempo_url`, `prom_url`, and `base_graph_path` to match your environment. If you are not running Tempo or Prometheus, launch the bridge with `--no-ingestion` — it will serve the static graph viewer without polling.

> **Bundled template:** A full annotated `appflow_bridge.yml` will ship inside `appflow-bridge.dist/` in a future release. Until then, the template above is the recommended starting point.

---

## Running the bridge

### Option A — direct (recommended)

```bash
./appflow-bridge.dist/appflow-bridge --config ~/.pokayoke/pokayoke.yml
```

Open **http://localhost:8080**.

Flags:

| Flag | Purpose |
|---|---|
| `--config <path>` | Path to the bridge YAML |
| `--project <id>` | Project to select on load (overrides default) |
| `--no-ingestion` | Serve only the static graph viewer, no Tempo/Prometheus polling |

On startup the bridge gates on the license, verifies Tempo and Prometheus reachability (unless `--no-ingestion`), starts pollers, and serves the viewer. A successful start prints a license check-in line (`[poka-yoke] check-in response: status=200 …`) followed by the FastAPI bind line.

### Option B — `start-appflow-bridge.sh`

A convenience launcher:

```bash
./start-appflow-bridge.sh
```

It execs `appflow-bridge.dist/appflow-bridge` with `--config appflow-bridge.dist/appflow_bridge.yml`. You will need to place your config at that path, or edit the script's final `exec` line to point at `~/.pokayoke/pokayoke.yml`.

### Option C — `pokayoke-control.sh` (lifecycle helper)

```bash
# Set the paths the script needs
export REPO_ROOT="$PWD"                       # where you extracted the tarballs
export MAIN_BIN_DIR="$PWD"                    # contains appflow-bridge.dist/
export BRIDGE_CONFIG="$HOME/.pokayoke/pokayoke.yml"

./pokayoke-control.sh start
./pokayoke-control.sh status
./pokayoke-control.sh stop
```

The script also has a static viewer path (`DOCS_DIR` → `python3 -m http.server`). That path serves a generated static HTML viewer and is unrelated to the live bridge; most users will not need it. See §7 for static viewer generation.

Log files from `pokayoke-control.sh` are always written to `/tmp/pokayoke_bridge.log`, `/tmp/pokayoke_http.log`, and `/tmp/pokayoke_bridge.pid`.

---

## Generating static graphs (`appflow-cli`)

The `appflow-cli` binary produces the graph JSON the bridge consumes and can also emit a standalone self-contained HTML viewer.

### Command overview

```bash
./appflow.dist/appflow-cli --help
```

Commands:

| Command | Purpose |
|---|---|
| `generate` | Parse source → IR → graph JSON or HTML viewer |
| `enrich-graph` | Add semantic annotations (callers/callees, supertypes, popup metadata) to an existing graph |
| `diff` | Compare two graph JSON files |
| `filter-graph` | Apply filters to a project graph |
| `highlight-neighborhood` | Extract a subgraph around a set of nodes |
| `snapshot-apply-edits` | Apply a snapshot edit list |
| `semantic-check` | Inspect semantic payload quality |
| `upload-config` | Upload an `appflow.yml` to a project |
| `upload-graph` | Upload a graph JSON to a project |
| `collect-recursive-call-plan` | Extract a recursive call plan |

### Generate a graph JSON

```bash
./appflow.dist/appflow-cli generate \
  --config ./appflow.yml \
  --format json \
  --out ./appflow_graph.json
```

Then run enrichment so the bridge receives semantic relations:

```bash
./appflow.dist/appflow-cli enrich-graph --config ./appflow.yml
```

`enrich-graph` modifies `appflow_graph.json` in place, adding callers/callees, semantic labels, popup metadata, and a top-level `semantic` summary. The bridge will load the graph without enrichment, but callers/callees panels and the semantic filter rail will be empty.

### Generate a static HTML viewer

```bash
./appflow.dist/appflow-cli generate \
  --config ./appflow.yml \
  --format html \
  --out ./docs/appflow/index.html
```

The generated HTML is self-contained — open it directly in a browser, or serve the containing directory:

```bash
python3 -m http.server 8090 --directory ./docs/appflow
```

### Generate an entire workspace

```bash
./appflow.dist/appflow-cli generate --workspace appflow.workspace.yml
```

Configuration file structure for `appflow.yml` and `appflow.workspace.yml` matches the source repository documentation. A full configuration reference will be published as `PROJECT_CONTEXT.md` in an upcoming release; until then, obtain a starter config from your PokaYoke contact.

---

## Using the skill wrappers

Each of the 17 skill binaries is invoked through a Python wrapper that resolves the compiled `.dist` binary, forwards the argument list unchanged, and forwards the exit code unchanged. This gives you three guarantees:

- **Environment passthrough:** any environment variable you export is visible to the child binary. `HTTPS_PROXY`, `POKAYOKE_LICENSE_FILE`, `POKAYOKE_CONFIG_FILE` all work as expected.
- **Exit codes:** the wrapper exits with the same code as the binary for codes 0 through 4.
- **Fail-closed on missing binary:** exit code **2** if the underlying `.dist` binary cannot be found (see `APPFLOW_*_BIN` override below).

### Invocation

```bash
./skills-binaries/wrappers/instrumentation_tool.py --help
./skills-binaries/wrappers/graph_generator_python.py --root /path/to/project
```

The wrappers run under your system `python3` (any 3.10+). They are thin executors — no third-party imports.

### Binary path override

Every wrapper accepts an environment variable naming the specific `.dist` binary to exec. This is useful for testing alternate builds or when you have moved the `.dist` directories:

| Wrapper | Override variable |
|---|---|
| `graph_generator_python.py` | `APPFLOW_GRAPH_GENERATOR_BIN` |
| `instrumentation_tool_python.py` | `APPFLOW_INSTRUMENTATION_TOOL_BIN` |
| `instrumentation_planner_python.py` | `APPFLOW_INSTRUMENTATION_PLANNER_BIN` |
| `instrumentation_applier_python.py` | `APPFLOW_INSTRUMENTATION_APPLIER_BIN` |
| `ipc_detect_python.py` | `APPFLOW_IPC_DETECT_BIN` |
| `ipc_plan_python.py` | `APPFLOW_IPC_PLAN_BIN` |
| `ipc_rewriter_python.py` | `APPFLOW_IPC_REWRITER_BIN` |

Example:

```bash
APPFLOW_INSTRUMENTATION_TOOL_BIN=/opt/appflow-test/skills-binaries/javakotlin/scripts/instrumentation_tool.dist/instrumentation_tool \
  ./skills-binaries/wrappers/instrumentation_tool.py --help
```

### What each skill does

| Skill | Purpose | Typical invocation |
|---|---|---|
| `graph_generator` | Generate a JSON code graph from a target codebase | `graph_generator_python.py --root /path/to/project` |
| `instrumentation_tool` | End-to-end instrumentation: reads the graph, examines code, applies telemetry | `instrumentation_tool.py --mode full --project-id <id> --config telemetry_injection_config.yml` |
| `instrumentation_planner` | Plan the changes required (intermediate step, emits a plan file) | `instrumentation_planner_python.py --graph graph.json --out plan.json --config …` |
| `instrumentation_applier` | Apply a plan produced by `instrumentation_planner` | `instrumentation_applier_python.py --plan plan.json` |
| `ipc_detect` | Detect IPC boundaries in the target codebase; updates the telemetry config (has interactive mode) | `ipc_detect_python.py --config telemetry_injection_config.yml` |
| `ipc_plan` | Plan source mutations from detected boundaries | `ipc_plan_python.py --detections ipc_detections.json --out ipc_plan.json` |
| `ipc_rewriter` | Apply the IPC plan to the target codebase | `ipc_rewriter_python.py --plan ipc_plan.json` |

Each skill is compiled in three language variants — **python**, **javascript**, **javakotlin**. The wrapper name matches the target language: `graph_generator_python.py` runs the Python-target skill, while `instrumentation_tool_js.py` runs the JavaScript-target skill (6 JS wrappers), and `instrumentation_tool.py` runs the Java/Kotlin-target skill (4 javakotlin wrappers).

For the complete per-binary argument list:

```bash
./skills-binaries/wrappers/<wrapper_name>.py --help
```

Every binary respects `--help` and prints a full usage summary (argparse-generated), which is the authoritative reference for flags.

### Java/Kotlin `instrumentation_tool` (representative example)

```bash
./skills-binaries/wrappers/instrumentation_tool.py \
  --mode full \
  --project-id my-android-app \
  --environment dev \
  --config telemetry_injection_config.yml \
  --auto
```

`--mode` accepts `non-recursive`, `recursive`, or `full`. `--auto` skips the interactive project-ID confirmation. `--dry-run` reports intended changes without writing source.

---

## Node.js graph generator

The `skills-javascript-node-<BUILD>.tar.gz` artifact is a separate delivery because it ships obfuscated JavaScript rather than a compiled binary:

```bash
mkdir -p ~/opt/appflow-graph-generator-js
cd ~/opt/appflow-graph-generator-js
curl -fsSLO "$BASE/skills-javascript-node-$BUILD.tar.gz"
curl -fsSLO "$BASE/skills-javascript-node-$BUILD.tar.gz.asc"
gpg --verify "skills-javascript-node-$BUILD.tar.gz.asc" \
             "skills-javascript-node-$BUILD.tar.gz"
tar xzf "skills-javascript-node-$BUILD.tar.gz"

# One-time install of the declared dependency (typescript)
npm install

# Run
node graph_generator_js.js --root /path/to/project --out /path/to/project/build/reports/graph/graph.json
```

The vendored `poka-yoke-licensing` module is installed automatically as a `file:` dependency by `npm install`; no separate action is required. The license is read from the same `~/.pokayoke/license.json` (or `POKAYOKE_LICENSE_FILE`) as the compiled binaries.

`node graph_generator_js.js --help` prints the full flag set. `--scan <subdir>` restricts the walk to specific directories — useful for large monorepos where the default walk is slow.

---

## License enforcement behavior

Every binary gates on the license at startup and (for long-running services) periodically:

| Binary kind | Startup | Periodic re-check | Failure behavior |
|---|---|---|---|
| `appflow-cli` (one-shot) | Yes | No | Exit code 1, message to stderr |
| Skill binaries (one-shot) | Yes | No | Exit code 1, message to stderr |
| `graph_generator_js.js` (one-shot) | Yes | No | Exit code 1, message to stderr |
| `appflow-bridge` (long-running) | Yes | Hourly | Exit code 2 on startup; SIGTERM after 2 consecutive misses |
| `appflow-mcp` (long-running) | Yes | Hourly | Same as bridge |

### What a successful check-in looks like

```
[poka-yoke] check-in response: status=200 body='{"valid":true,"status":"ACTIVE","expires_at":"..."}'
```

### What a failure looks like (no network path)

```
[poka-yoke] check-in request failed: HTTPSConnectionPool(host='poka-yoke.app', port=443):
Max retries exceeded with url: /api/v1/licenses/validate
(Caused by NewConnectionError(...))
poka_yoke_licensing.LicenseError: Initial license activation failed. An active internet
connection is required for first-time activation. Please check your network and try again.
```

Exit code 1. **This means the license server is unreachable.** Solutions:

- Ensure HTTPS egress to `poka-yoke.app:443` is allowed on your network
- Or configure a proxy (§10)

### What a revoked license looks like

```
[poka-yoke] check-in response: status=403 ...
poka_yoke_licensing.LicenseError: License revoked or invalid (server returned 403).
```

Exit code 1. **Network is working; the license is invalid.** Contact support.

### What an invalid license looks like

```
[poka-yoke] check-in response: status=200 body='{"valid":false,...}'
poka_yoke_licensing.LicenseError: Server reports license is not valid.
```

Exit code 1. Same remediation as revoked.

---

## Proxy support

All binaries bundle PySocks, so SOCKS5 and HTTP proxies work without any extra installation. Configuration is via the standard `HTTPS_PROXY` / `ALL_PROXY` environment variables.

### HTTP proxy

```bash
export HTTPS_PROXY="http://proxy.internal:3128"
export HTTP_PROXY="$HTTPS_PROXY"
./appflow.dist/appflow-cli --help
```

If the proxy requires authentication, embed credentials:

```bash
export HTTPS_PROXY="http://user:password@proxy.internal:3128"
```

### SOCKS5 proxy

```bash
export HTTPS_PROXY="socks5h://192.168.0.229:1080"
export ALL_PROXY="$HTTPS_PROXY"
./appflow.dist/appflow-cli --help
```

**Use `socks5h://`, not `socks5://`.** The `h` suffix means remote DNS resolution, so `poka-yoke.app` is resolved by the SOCKS gateway rather than your local resolver. `socks5://` fails on hosts that cannot resolve FQDNs directly.

### Transparent proxy (redsocks, TUN, corporate MITM)

If your host already has netfilter REDIRECT to a local `redsocks`/`tun2socks` daemon, no environment variable is needed. The binaries make plain TCP connections; the kernel routes them transparently.

### The `--proxy` flag is not for you

The `--proxy` flag on `run-pipeline.sh` is a build-time flag for the pipeline maintainer, not a customer runtime option. If you are running released binaries, ignore it. The only proxy configuration you need is `HTTPS_PROXY` (§10.1/§10.2) or host-level transparent proxying (§10.3).

---

## Troubleshooting

| Symptom | Diagnosis | Fix |
|---|---|---|
| `LicenseError: Initial license activation failed` at first run | No network path to `poka-yoke.app` | Set `HTTPS_PROXY`, or check firewall |
| `LicenseError: License revoked or invalid (server returned 403)` | License revoked | Contact support; check the portal |
| `LicenseError: Server reports license is not valid` | License rejected server-side | Same |
| `[poka-yoke] check-in request failed: … Name or service not known` | `socks5://` on a host that can't resolve FQDNs | Switch to `socks5h://` |
| `[poka-yoke] check-in request failed: … 407` | HTTP proxy authentication missing | Add `user:password@` to `HTTPS_PROXY` |
| Bridge exits with code 2 immediately | License check failed at bridge startup | Check `HTTPS_PROXY` / license file |
| Bridge starts but exit after 2 hours | 2 consecutive periodic check-in misses | Check network stability; restart |
| `No module named 'socks'` (very unlikely) | Corrupt binary | Re-download, verify `.asc` |
| `appflow-cli: command not found` | Wrong directory | Run from `<extract>/appflow.dist/` |
| `gpg: Can't check signature: No public key` | You don't have PokaYoke's signing key yet | See §11 |

For a healthy start, the bridge log will contain, in order:

1. `[poka-yoke] check-in response: status=200 …`
2. `Uvicorn running on http://0.0.0.0:8080`
3. Poller startup messages

If step 1 is missing, the license check failed before the app started.

---

## Getting a license

- **Trial:** Sign up at **https://poka-yoke.app** for a free 30-day trial. The portal provides your `license.json`.
- **Commercial:** Contact sales through the same site for paid licensing.
- **Renewal:** Re-download your `license.json` from the portal after renewal; the file's `license_key` field will update. Replace `~/.pokayoke/license.json` and restart the binary.

There is no in-place renewal from the command line. The file is the source of truth.

---

## Licensing terms

- **AGPL-3.0-or-later** — the default open-source license. The full text is provided with the source release.
- **Commercial license** — available for organizations that cannot comply with the AGPL. Contact sales via https://poka-yoke.app.

Contributions to the source repository require a Contributor License Agreement; the binaries you receive do not.

---

## Appendix A — Signature verification

Every `.tar.gz` in a release has a detached ASCII-armored GPG signature (`.asc` file). To verify:

```bash
# One-time: import the PokaYoke release signing key
gpg --import pokayoke-release-pubkey.asc
# → the public key is provided at https://releases.poka-yoke.app/keys/pokayoke-release-pubkey.asc

# Per-release: verify each artifact
for f in *.tar.gz; do
  gpg --verify "$f.asc" "$f" \
    && echo "OK: $f" \
    || echo "FAIL: $f"
done
```

The expected output is:

```
gpg: Good signature from "PokaYoke Release Signing Key <releases@poka-yoke.app>"
```

Any `BAD signature` or `Can't check signature` means the file is corrupt or was not issued by PokaYoke. Do not extract or run it.

### Release integrity data

`https://releases.poka-yoke.app/latest/manifest.json` lists every file in the current release with a `size_bytes` field. It is generated by the release pipeline. Cross-check against your download:

```bash
stat -c '%n %s' *.tar.gz
```

Byte sizes should match `size_bytes` in the manifest.

---

## Appendix B — Environment variable reference

| Variable | Effect | Default |
|---|---|---|
| `POKAYOKE_LICENSE_FILE` | Absolute path to license JSON | `~/.pokayoke/license.json` |
| `POKAYOKE_CONFIG_FILE` | Absolute path to bridge config | `~/.pokayoke/pokayoke.yml` |
| `POKAYOKE_DATA_DIR` | Root for projects, graphs, snapshots | `~/.pokayoke/data` |
| `HTTPS_PROXY` | HTTP or SOCKS proxy URL (see §10) | unset |
| `HTTP_PROXY` | Standard HTTP proxy, mostly redundant for PokaYoke HTTPS calls | unset |
| `ALL_PROXY` | Fallback for any scheme | unset |
| `APPFLOW_GRAPH_GENERATOR_BIN` | Override path to `graph_generator` binary | resolved from wrapper location |
| `APPFLOW_INSTRUMENTATION_TOOL_BIN` | Override path to `instrumentation_tool` binary | resolved from wrapper location |
| `APPFLOW_INSTRUMENTATION_PLANNER_BIN` | Override path to `instrumentation_planner` binary | resolved from wrapper location |
| `APPFLOW_INSTRUMENTATION_APPLIER_BIN` | Override path to `instrumentation_applier` binary | resolved from wrapper location |
| `APPFLOW_IPC_DETECT_BIN` | Override path to `ipc_detect` binary | resolved from wrapper location |
| `APPFLOW_IPC_PLAN_BIN` | Override path to `ipc_plan` binary | resolved from wrapper location |
| `APPFLOW_IPC_REWRITER_BIN` | Override path to `ipc_rewriter` binary | resolved from wrapper location |
| `REPO_ROOT` | `pokayoke-control.sh` only — where artifacts live | three levels above the script |
| `MAIN_BIN_DIR` | `pokayoke-control.sh` only — where `.dist/` dirs live | `$REPO_ROOT/ops/build/latest/py-out/linux.x86_64` (source checkout default) |

---

## Appendix C — `pokayoke-control.sh` reference

Invoked as `./pokayoke-control.sh {start|stop|restart|status}`.

| Command | Effect |
|---|---|
| `start` | Launch `appflow-bridge` (foreground process detached with `nohup`), then launch a `python3 -m http.server` for the static viewer |
| `stop` | Terminate both processes |
| `restart` | `stop` then `start` |
| `status` | Report running state of each |

Recognized environment variables (see Appendix B). Log files are fixed paths:

- `/tmp/pokayoke_bridge.log`
- `/tmp/pokayoke_http.log`
- `/tmp/pokayoke_bridge.pid`

If `start` reports `Bridge binary not found: …`, set `BRIDGE_BIN` explicitly to `<extract>/appflow-bridge.dist/appflow-bridge`. If it reports `Bridge crashed`, tail `/tmp/pokayoke_bridge.log` — the first 20 lines will include the license check-in result.

For most customers, the direct invocation in §6.1 is simpler and easier to troubleshoot than `pokayoke-control.sh`. Use the wrapper only when you specifically want the paired static-viewer-plus-bridge lifecycle.

---

## Appendix D — Version identification

Each build carries a build ID of the form `<git-short-sha>-<UTC-timestamp>`, e.g. `ca03031-20261210T212910Z`. It appears in:

- The tarball names (§1)
- The `version` field of `appflow_telemetry` and related PyPI/npm packages (not relevant to this distribution)
- The Maven artifact POMs (not relevant to this distribution)

When contacting support, provide the full build ID. It is the fastest way for us to correlate your environment with our build records.

---

*Document version: aligned to build `ca03031-20261210T212910Z`, published 2026-12-11. Future releases may add fields, flags, or configuration keys; check the release notes at https://releases.poka-yoke.app/latest/ for changes.*

