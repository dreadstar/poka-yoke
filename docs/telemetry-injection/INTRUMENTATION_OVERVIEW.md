# AppFlow / Poka Yoke Telemetry Injection — Unified Guide & Comparison

## Part 1: Cross-Language Comparison Matrix

| Dimension | Java / Kotlin (JVM & Android) | JavaScript / TypeScript | Python |
| --- | --- | --- | --- |
| **Graph schema & ID prefix** | `graph.json` (`1.1-call-sites`), `jv:` prefix (and `android-startup` entrypoint)

 | `graph.json` (`2.0-prefixed-ids`), `ts:` prefix

 | `graph.json` (`2.0-prefixed-ids`), `py:` prefix

 |
| **Offset unit** | UTF-16 (`utf16_to_index`)

 | UTF-16 (`utf16_to_index`, `offset_unit: "utf16"`)

 | Codepoint (`text[start:end]`)

 |
| **Config `ipc` path** | Canonical `appflow.languages.java.ipc` (legacy flat/top-level blocks still appear in older configs)

 | `appflow.languages.typescript.ipc` (seed `ipc: {}` before splicing)

 | `appflow.languages.python.ipc` (`CONFIG_TEMPLATE` bootstraps if missing)

 |
| **Backup convention** | `<config>.bak.md`

 | `<config>.bak`

 | `<config>.bak` (restore checks `.bak`, then `.bak.md`)

 |
| **Init model** | Startup/anchor-driven (`androidx.startup.Initializer` or `configure_at` on `onCreate`)

 | Sync init at entry (`_appflow_init.js` / worker entrypoint)

 | Explicit sync `AppFlowTelemetry.initialize()` at entry

 |
| **IPC candidate groups** | Catalog (`ipc.use`) + custom candidates (`ipc.custom`)

 | `[D]` catalog, `[E]` external endpoints, `[O]` origins, `[C]` custom

 | `[D]` catalog, `[E]` external, `[C]` custom, `[O]` origins, `[S]` silent

 |
| **Execution & convergence** | Two-pass pipeline (`APPFLOW_ENV` / `APPFLOW_ENV_PASS2`) + manual Gradle wiring

 | Staged pipeline (`--apply` / `--reset` / `--force`) + `node --check` + SHA-256 convergence

 | Staged pipeline + compile/import checks + SHA-256 convergence

 |

---

## Part 2: Common Setup & Operating Model

### 2.1 Shared Config Contract

All three families share `telemetry_injection_config.yml` keyed by `appflow.project_id`, `appflow.environments.<env>.otlp_endpoint`, `appflow.pacing`, and `appflow.languages.<lang>`. Keep `device_id` as a literal or `${...}` expression (never env-var reads in emitted code), and keep `exclude` as a sibling of `match` rather than nested inside it.

### 2.2 Canonical Pipeline Loop

1. **Preflight & reset:** Confirm baseline tag/rollback hook and start from a clean tree (prefer pipeline-managed reset over ad-hoc manual checkouts).


2. **Pristine graph & classify:** Generate `graph.json`, run read-only classification, and resolve conflicts before writing.


3. **Telemetry plan & apply:** Dry-run first, apply all-or-nothing, then regenerate the post-apply graph.


4. **IPC detect & rewrite (when enabled):** Preview/curate transports, write backup, apply IPC rewrites, and re-verify syntax/graph.


5. **Convergence gate:** Re-run planner/IPC checks to confirm `0` pending edits and byte-identical source hashes.



### 2.3 Shared Wire & Guardrail Invariants

* **Wire keys & headers:** `appflow.journeyId`, `appflow.callerNodeId`, `X-Appflow-Journey-Id`, `X-Appflow-Caller-Node-Id`.


* **No silent defaults:** Missing `project_id` or `otlp_endpoint` must fail rather than fall back.


* **Failure hygiene:** Check `git status` and stage logs—not exit codes alone—and ignore/archive backup artifacts (`.bak`, `.bak.md`) outside source commits.



---

## Part 3: Language Breakouts

### 3.1 Java / Kotlin

* **Bootstrap & IPC:** Seed `appflow.languages.java` with `exclusions`, `callee_rewrite_exclusions`, and `entrypoints` (`android-startup` + `configure_at` or `jv:` entrypoints); run `ipc_detect.py` (`--dry-run` / `--non-interactive` first).


* **Build wiring:** Manually include `:appflow-telemetry` in `settings.gradle[.kts]`, add `implementation(project(":appflow-telemetry"))`, and ensure `graph.json` is emitted before `run_full_pipeline.sh --mode full --auto`.


* **Watchouts:** Keep `interfaces`, `defaults`, and `foreground_service` under `appflow.languages.java` when normalizing legacy configs; reconcile literal drift (`projectId`, `otlpEndpoint`) across Pass 1 and Pass 2.



### 3.2 JavaScript / TypeScript

* **Bootstrap & IPC:** Seed `appflow.languages.typescript.entrypoints` and `ipc: {}`; run `ipc_detect_js.py` (`--yes` for `D`/`E`/`O`, `--yes-custom` for `C`).


* **Graph & isolation:** Use `graph_generator_js.js` with `tsconfig.json` and language-scoped report names (`graph-typescript.json`, `plan-typescript.json`, `ipc-plan-typescript-{1,2}.json`) in multi-language repos.


* **Watchouts:** Keep a single static `_appflow_execution_id` field per class; reconcile `hierarchy_refused` items against `plan.phases.hierarchy.conflicts` during convergence.



### 3.3 Python

* **Bootstrap & IPC:** Use `CONFIG_TEMPLATE` or seed `appflow.languages.python` (`entrypoints`, `exclusions`, `callee_rewrite_exclusions`, `ipc`); run `ipc_detect_python.py`.


* **Runtime & orchestration:** Mount/install `appflow_telemetry`, verify imports (`AppFlowTelemetry`, `AppFlowExecutionId`), and chain planner, applier, IPC rewriter, and single restart (`--restart`).


* **Watchouts:** Never carry `adb_serial` into Python; exclude `py:appflow_telemetry.` and test/cache globs.



---

## Part 4: Runtime & Environment Addendums

### 4.1 Podman / Docker OTel Proxy

* **Endpoint routing:** Point `environments.<env>.otlp_endpoint` at the reachable collector/proxy URL (e.g., `http://localhost:4318/v1/traces` for local dev or container-networked OTel collector).


* **Container hygiene:** Mount `appflow_telemetry` and instrumented packages into supervisor/worker containers, clear `__pycache__`, and restart once after convergence passes.


* **Verification:** Confirm spans arrive at Tempo/Grafana with `appflow.*` attributes and intact journey chains.



### 4.2 Cloudflare (Workers & Durable Objects)

* **Config & graph:** Scope scans to worker/DO/lib roots (e.g., `src`, `worker/src`, `packages/chesslearn/lib`), exclude `node_modules`/`dist`/`tests`, and record optional `wrangler_config` / `html_entrypoint` hints.


* **Manifest & resets:** Include generated manifests (such as `worker/wrangler.toml`) in baseline reset lists so rollbacks leave zero stray mutations.


* **Runtime:** Install `appflow-telemetry` (`file:` in dev or package registry in prod) and verify sync init before request/queue handlers execute.



### 4.3 Android Apps (ADB Logging)

* **Config & pacing:** Use `android-startup` with `configure_at` (`jv:...onCreate`), set `processor: "pacing"`, and configure `environments.<env>.otlp_endpoint` to `"adb"` (or per-language `"ADB_PROXY"` / `"NONE"` override where supported).


* **Service & exclusion rules:** Keep `foreground_service` (`Service`/`VpnService`, `startForeground`) and `exclusions.path_globs` (`**/src/androidTest/**`, `**/build/**`) aligned.


* **Log capture:** Stream device logcat/ADB telemetry separately from source convergence checks and keep `.bak.md` out of VCS.



---

