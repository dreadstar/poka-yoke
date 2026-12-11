# Addendum — Proxy Support in Distribution Binary Artifacts

Companion to `OBFUSCATION_PIPELINE_PROCESS.md`.
Covers runtime proxy support for the **Python binary artifacts** — the Nuitka-compiled executables shipped in the release tarballs.

Applies to:

- `appflow-appflow-bridge-nuitka-linux-x86_64-<build>.tar.gz`
  (`appflow.dist/appflow-cli`, `appflow-mcp.dist/appflow-mcp`, `appflow-bridge.dist/appflow-bridge`)
- `skills-binaries-<build>.tar.gz`
  (17 skill binaries + the wrappers under `skills-binaries/wrappers/`)

**Out of scope:** `graph-generator-0.1.0.jar` (JVM), `appflow-telemetry-0.1.0.aar` (Android), `appflow-telemetry-1.0.0.tgz` (npm). Those are build-time dependencies consumed by Gradle/npm, not executables that make runtime network calls for licensing. Their proxy story is separate and not covered here.

---

## 1. TL;DR

Every shipped Python binary makes **one runtime network call**: the license check-in to `https://poka-yoke.app/api/v1/licenses/validate`. That call is made by the embedded `requests` library, which honours the standard `HTTPS_PROXY` / `ALL_PROXY` environment variables. The binaries bundle PySocks, so SOCKS5 proxies work out of the box.

| Host network | What to do |
|---|---|
| Direct egress | Nothing. Just run the binary or wrapper. |
| HTTP proxy | `export HTTPS_PROXY=http://proxy:port` |
| SOCKS5 proxy | `export HTTPS_PROXY=socks5h://proxy:port` |
| Transparent proxy (redsocks, TUN) | Nothing. The kernel redirects below the TCP layer. |

Set the variable **before** invoking the wrapper or binary. It is inherited by the child process. There is no proxy config file to edit and no CLI flag to pass.

---

## 2. What network calls the binaries make

The license gate (`poka_yoke_licensing`) is compiled into every binary. At startup it reads `~/.pokayoke/license.json` (or `$POKAYOKE_LICENSE_FILE`) and then:

1. Verifies the license signature locally (no network).
2. POSTs the license key + machine ID to `https://poka-yoke.app/api/v1/licenses/validate`.

Step 2 is the **only** network call the binaries make for licensing.

**One-shot binaries** (the CLI and all 17 skill binaries) call `enforce_license(grace_on_miss=False)` — a failed check-in aborts the run immediately with exit code 1. There is no grace period.

**Long-running binaries** (`appflow-bridge`, `appflow-mcp`) call `enforce_license()` then `start_periodic_checkin()`. Startup is still gated with no grace; a periodic re-check runs hourly and tolerates 1 consecutive miss before locking the process (2 misses → SIGTERM).

Consequence: **on a host where the license check-in cannot reach `poka-yoke.app`, every one-shot binary exits 1 at startup** with a clear error message (§6). This is fail-closed behaviour by design, not a bug.

---

## 3. How proxy configuration is supplied

The mechanism is entirely standard Python:

```
HTTPS_PROXY / ALL_PROXY          (env var)
        ↓
requests.Session          (reads os.environ at request time)
        ↓
urllib3 + PySocks         (bundled into the compiled binary)
        ↓
SOCKS5 or HTTP CONNECT to poka-yoke.app
```

Notes:

- **`requests` reads the env var at the moment of the request**, so setting it before invoking the binary is sufficient. No restart needed.
- **`HTTPS_PROXY` matters, `HTTP_PROXY` does not** for the license check-in — the endpoint is HTTPS. `ALL_PROXY` is a fallback that applies to any scheme. `http_proxy` (lowercase) is also honoured.
- **`NO_PROXY`** (or `no_proxy`) can bypass the proxy for specific hosts. Rarely needed here — the license endpoint is fixed and must go through the proxy when direct egress is blocked.
- **PySocks is bundled.** You do not need to `pip install` it. The binary ships with everything needed to speak `socks5h://`.

---

## 4. The wrapper's role

The 17 skill binaries are shipped with **Python wrappers** under `skills-binaries/wrappers/` (`python/`, `javascript/`, `javakotlin/`), and the bridge is shipped with `pokayoke-control.sh`. The wrappers exist to:

- resolve the compiled `.dist` binary by relative path,
- forward all CLI arguments unchanged,
- forward the exit code unchanged (0–4 pass through; exit code 2 means "binary not found" — fail-closed),
- support an `APPFLOW_*_BIN` env override for testing.

**What the wrappers do *not* do: they do not modify or strip the environment.** Both the Nuitka path and the PyArmor path inherit the parent process's environment by default; no wrapper declares an environment override. Therefore:

> Any environment variable you export before invoking the wrapper is visible to the child binary — including `HTTPS_PROXY`, `ALL_PROXY`, `POKAYOKE_LICENSE_FILE`, and `POKAYOKE_CONFIG_FILE`.

This is verifiable end-to-end on your own copy (§8): run the wrapper with `HTTPS_PROXY` set and observe the `[poka-yoke] check-in response: status=200` line in stdout.

---

## 5. Configuration recipes

### 5.1 Direct egress — no configuration

```bash
./skills-binaries/wrappers/python/graph_generator_python.py --help
./start-appflow-bridge.sh
```

Nothing to set. The binary reaches `poka-yoke.app` directly.

### 5.2 HTTP proxy

```bash
export HTTPS_PROXY="http://proxy.internal:3128"

./skills-binaries/wrappers/python/graph_generator_python.py \
  --root /path/to/project --out /path/to/graph.json
```

`requests` opens a CONNECT tunnel to the proxy for HTTPS destinations. If the proxy requires authentication, embed credentials in the URL:

```bash
export HTTPS_PROXY="http://user:password@proxy.internal:3128"
```

### 5.3 SOCKS5 proxy

```bash
export HTTPS_PROXY="socks5h://192.168.0.229:1080"

./skills-binaries/wrappers/javakotlin/instrumentation_tool.py \
  --mode full --project-id my-app --config ./telemetry_injection_config.yml
```

**Use `socks5h://`, not `socks5://`.** The `h` suffix means *remote DNS resolution* — the hostname `poka-yoke.app` is resolved by the SOCKS gateway. This is correct in every scenario:

| Host can resolve `poka-yoke.app` locally? | `socks5://` | `socks5h://` |
|---|---|---|
| Yes | works | works |
| No | fails at DNS (`Name or service not known`) | **works** |

Always `socks5h://` — it is correct in both cases and never worse.

### 5.4 Transparent proxy (redsocks, TUN, corporate MITM)

```bash
# No env vars needed. The kernel redirects connections at the TCP layer.
./skills-binaries/wrappers/python/graph_generator_python.py \
  --root /path/to/project --out /path/to/graph.json
```

When the host has a transparent proxy (netfilter REDIRECT to a local redsocks / tun2socks daemon, or a TUN interface), the binary has no idea it is going through a proxy. It makes a plain TCP connection to `poka-yoke.app:443`; the kernel diverts it. This is the recommended deployment for SOCKS-only networks because it also fixes `apt`, `curl`, `git`, `npm`, and any other tool without per-tool configuration.

---

## 6. Fail-closed behaviour and error messages

Every check-in attempt is logged to stdout. What you will see:

### Success

```
[poka-yoke] check-in response: status=200 body='{"valid":true,"status":"ACTIVE","expires_at":"..."}'
```

Then the binary proceeds normally.

### Network unreachable (proxy misconfigured or absent)

```
[poka-yoke] check-in request failed: HTTPSConnectionPool(host='poka-yoke.app', port=443):
Max retries exceeded with url: /api/v1/licenses/validate
(Caused by NewConnectionError('... [Errno 101] Network is unreachable'))
...
poka_yoke_licensing.LicenseError: Initial license activation failed. An active internet
connection is required for first-time activation. Please check your network and try again.
```

Exit code 1. **Cause:** no working path to `poka-yoke.app`. On a SOCKS-only host this means `HTTPS_PROXY` is unset or wrong (§5.3).

### License revoked / invalid (403 from server)

```
[poka-yoke] check-in response: status=403 ...
poka_yoke_licensing.LicenseError: License revoked or invalid (server returned 403).
```

Exit code 1. **Not a proxy issue.** The network path works; the license is rejected. Contact your license administrator.

### Server says not valid

```
[poka-yoke] check-in response: status=200 body='{"valid":false,...}'
poka_yoke_licensing.LicenseError: Server reports license is not valid.
```

Exit code 1. Same — license-state issue, not network.

---

## 7. Supported proxy schemes

`requests` (via `urllib3` + `PySocks`) accepts these schemes in `HTTPS_PROXY` / `ALL_PROXY`:

| Scheme | Use when |
|---|---|
| `http://host:port` | Standard HTTP CONNECT proxy |
| `https://host:port` | HTTP CONNECT over TLS (rare; proxy itself is TLS-terminated) |
| `socks5h://host:port` | **Recommended for SOCKS5.** Remote DNS. |
| `socks5://host:port` | SOCKS5, local DNS. Only when the host resolves FQDNs. |
| `socks4a://host:port` | SOCKS4a (legacy) |
| `socks4://host:port` | SOCKS4 (legacy; IP-only) |

`http://` and `https://` schemes are the classic corporate-proxy case. `socks5h://` is the recommended modern case.

---

## 8. Verifying proxy support on your host

### 8.1 Direct invocation (no wrapper)

```bash
BIN=./skills-binaries/javakotlin/scripts/instrumentation_tool.dist/instrumentation_tool

# Without proxy — expected to fail-closed on a SOCKS-only host
"$BIN" --help 2>&1 | grep -E 'poka-yoke|LicenseError' | head -3

# With proxy — expected to succeed
HTTPS_PROXY="socks5h://192.168.0.229:1080" "$BIN" --help 2>&1 | head -3
```

Expected with proxy:
```
[poka-yoke] check-in response: status=200 body='{"valid":true,...}'
usage: instrumentation_tool ...
```

Expected without proxy (SOCKS-only host):
```
[poka-yoke] check-in request failed: ... Network is unreachable
poka_yoke_licensing.LicenseError: Initial license activation failed.
```

### 8.2 Through the wrapper

```bash
WRAPPER=./skills-binaries/wrappers/python/graph_generator_python.py

HTTPS_PROXY="socks5h://192.168.0.229:1080" "$WRAPPER" --help 2>&1 | head -3
```

If the binary reaches the server (`status=200`) when invoked through the wrapper, the wrapper's env forwarding is working. If it fails with `Network is unreachable`, the env var was not exported to the wrapper's process (a common cause is a systemd unit that omits `Environment=`).

### 8.3 Bridge

```bash
export HTTPS_PROXY="socks5h://192.168.0.229:1080"
./pokayoke-control.sh start

# Then check the bridge log for the check-in line:
grep 'poka-yoke' appflow_bridge.log | tail -3
```

Because `pokayoke-control.sh` detaches the bridge into the background, prefer `export` over a one-shot `VAR=value ./pokayoke-control.sh` prefix — the exported form is unambiguous about inheritance across the fork.

---

## 9. Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| `Network is unreachable` in check-in failure | No working proxy path | Set `HTTPS_PROXY=socks5h://host:port` (§5.3) |
| `Name or service not known` / `[Errno -2]` | `socks5://` on a host that cannot resolve `poka-yoke.app` | Switch to `socks5h://` |
| `InvalidSchema: Missing dependencies for SOCKS support` | Should not occur — PySocks is bundled. If it does, the binary is corrupt. | Re-download from the release bucket; verify `.asc` signature |
| `407 Proxy Authentication Required` | HTTP proxy requires credentials not supplied | `HTTPS_PROXY=http://user:pass@host:port` |
| `SSL: CERTIFICATE_VERIFY_FAILED` | HTTP proxy is MITM-inspecting and its CA is not in the system trust store | Either trust the proxy CA system-wide, or use SOCKS (no MITM) |
| Works interactively, fails from systemd/service | Env var not exported into the service environment | Add `Environment=HTTPS_PROXY=...` to the unit or a drop-in |
| `403` in check-in response | License revoked, not a proxy fault | Contact license admin |
| `{"valid":false}` in check-in response | Server rejected license | Contact license admin |

---

## 10. Out of scope (and why)

| Artifact | Proxy relevance |
|---|---|
| `graph-generator-0.1.0.jar` | Gradle plugin consumed at build time. Its own dependency resolution is a Gradle concern (`gradle.properties` or `JAVA_TOOL_OPTIONS`). No runtime network call. |
| `appflow-telemetry-0.1.0.aar` | Android library linked into a consumer app. The app's outbound telemetry is the app's concern, configured by the app developer via the OTel exporter. |
| `appflow-telemetry-1.0.0.tgz` (npm) | JS telemetry library. Node's `undici`/`fetch` do **not** honour `HTTPS_PROXY` by default — proxy support for the JS library, if needed, is a per-application `ProxyAgent` configuration decision. Not covered by this addendum. |



---

*Addendum created: 2026-12-11. Consistent with build `ca03031-20261210T212910Z`.*

---

