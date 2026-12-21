
## Java/Kotlin Telemetry Injection Setup Guide

### 1. Prerequisites & Repo Layout

* **Source & graph input:** A Gradle-built Java/Kotlin project that can produce `build/reports/graph/graph.json` (`schema_version 1.1-call-sites` with `CALLS`, `EXTERNAL_CALLS`, `EXTERNAL_INHERITS`, `_parameter_types`, `_declared_type`, and `_source_preview`).
* **Telemetry module:** `appflow-telemetry/appflow-telemetry` available in the workspace.
* **Tooling scripts:** `ipc_detect.py`, `instrumentation_tool.py`, and `run_full_pipeline.sh` (plus `catalog/transports.yaml` and `catalog/detection_hints.yaml`).

### 2. Step 1 — Bootstrap Config (For IPC Detection)

Create a minimal YAML config (defaulting to `<skill_dir>/telemetry_injection_config.yml`) with enough structure for `ipc_detect.py` to scan and splice without failing on missing instrumentation fields:

```yaml
appflow:
  project_id: "<your-project-id>"
  environments:
    dev:
      otlp_endpoint: "http://localhost:4318"
  languages:
    java:
      exclusions:
        fqn_prefixes: []
        path_globs: []
      callee_rewrite_exclusions: []
      entrypoints: []

```

### 3. Step 2 — Detect & Curate IPC Transports (`ipc_detect.py`)

1. Run detection against `graph.json` (preview first with `--dry-run` or `--json` in CI/headless runs):
* Interactive TUI (`curses` on TTY; numbered `input()` fallback in non-TTY): `python3 ipc_detect.py --graph build/reports/graph/graph.json`
* Headless / CI check: `python3 ipc_detect.py --graph build/reports/graph/graph.json --non-interactive --dry-run`


2. Review both **catalog transports** (`ipc.use`, filtered by `--min-confidence`, default `0.60`) and **custom candidates** (`ipc.custom`, conservative defaults: `family: pubsub`, `medium: custom`, `instrument_call_sites: false`).
3. Verify the generated diff and note that a backup is written to `<config>.bak.md` before overwrite.

### 4. Step 3 — Complete Full Config (Before Pass 1)

`instrumentation_tool.py` enforces the full schema on `load_config()` and will fail if required keys are missing:

* `appflow.project_id` (non-empty string)
* `appflow.environments.<env>.otlp_endpoint` (non-empty for `--environment`, default `dev`)
* `appflow.pacing` (`queueCapacity`, `maxExportBatchSize`, `scheduleDelayMs`, `exportTimeoutMs`, `retryBackoffMs`, `retryMaxAttempts`)
* `appflow.languages.java.entrypoints` (`fqn: "android-startup"` requires non-empty `configure_at` entries with `fqn: "jv:..."` and optional `anchor_callee_fqn`)
* `appflow.languages.java.callee_rewrite_exclusions`
* Optional policy blocks: `interfaces.instrument_declarations`, `interfaces.sam_label_fallback`, `defaults.on_declarations`, `foreground_service`

### 5. Step 4 — Manual Build Wiring (Outside `instrumentation_tool.py`)

Because `wire_gradle_dependencies()` is currently commented out in `instrumentation_tool.py` Phase 6b (and targets `:appflow-telemetry` at `appflow-telemetry/appflow-telemetry`), document and apply these manually:

* Include `:appflow-telemetry` in `settings.gradle[.kts]`.
* Add `implementation(project(":appflow-telemetry"))` to compiling Java/Kotlin modules.
* Confirm the Gradle task/plugin that emits `build/reports/graph/graph.json` is wired before running the pipeline.

### 6. Step 5 — Two-Pass Pipeline Execution (`run_full_pipeline.sh`)

Run `run_full_pipeline.sh` (`--mode full --auto`):

* **Pass 1** uses `APPFLOW_ENV` to generate the graph, inject instrumentation, and build.
* **Pass 2** uses `APPFLOW_ENV_PASS2` (falling back to `APPFLOW_ENV`) after `generateGraph` re-hashes instrumented code—reconciling predicted/post-hash IDs and verifying idempotency.

### 7. Known Gotchas & Tech Debt Callouts

* **Tech debt — `ipc:` splicing location:** `ipc_detect.py` searches for `ipc:` at column 0; if your config nests `ipc` under `appflow.languages.java.ipc`, writes append a second top-level `ipc:` block at EOF instead of merging.
* **Custom candidate noise:** `find_custom_candidates()` in `main()` runs without `config`, so `exclusions.fqn_prefixes` does not suppress library/noise classes during wizard discovery.
* **Literal drift reconciliation:** On already-instrumented functions, `instrumentation_tool.py` can rewrite source literals (`projectId`, `otlpEndpoint`) when they drift from config.
* **Repo hygiene:** Add `*.bak.md` (or `<config>.bak.md`) to `.gitignore` / review checklists.

---

## Series Blueprint (Next Deliverables)

| Stage | Deliverable | Key Sections to Mirror |
| --- | --- | --- |
| **2** | **Python Setup Guide** | Runtime/AST-or-graph input, config bootstrap, IPC/RPC detection, dependency wiring, single vs. multi-pass execution, gotchas |
| **3** | **JavaScript/TS Setup Guide** | Bundler/graph input, config bootstrap, IPC/event detection, package wiring, build/re-hash pass behavior, gotchas |
| **4** | **Comparison + Unified Guide** | Schema & splice-engine matrix, mandatory vs. optional config contract, manual build-wiring hooks, tech-debt backlog (including `ipc:` AST/path resolution) |

Want to draft the **Python** setup guide next—and if you already have target paths/env vars for Python (e.g., `APPFLOW_ENV` equivalents or graph output path), drop them in so they aren't left as placeholders.