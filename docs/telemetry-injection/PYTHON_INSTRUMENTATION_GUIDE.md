## Python Telemetry Injection Setup Guide

### 1. Prerequisites & Repo Layout

* **Tooling environment:** Python venv with `PyYAML` installed (`instrumentation_tool_python.py` also imports `poka_yoke_licensing` and `ipc_detect_python.py` imports `_rewriter_common_python`).
* **Graph generator:** `graph_generator_python.py` producing `graph.json` (`meta.schema_version: "2.0-prefixed-ids"`, `meta.language: "python"`, `meta.offset_unit: "codepoint"`, with `CALLS` edges carrying `call_site_start_offset`/`call_site_end_offset` and `external_edges` for IPC detection).
* **Catalogs:** `catalog/transports_python.yaml`, `catalog/detection_hints_python.yaml`, and optional `catalog/origins_python.yaml`.
* **Pipeline scripts (external to the two files provided):** `instrumentation_planner_python.py`, `instrumentation_applier_python.py`, `ipc_plan_python.py`, `ipc_rewriter_python.py`, and optional rollback helper (`rollback_ndchess.sh`).
* **Runtime telemetry package:** `appflow_telemetry` importable in target Python runtimes/containers (`AppFlowTelemetry`, `AppFlowExecutionId`).



### 2. Step 1 — Bootstrap or Seed Config

`ipc_detect_python.py` defaults to `./telemetry_injection_config.yml` and embeds a canonical multi-language `CONFIG_TEMPLATE` (used when creating a fresh config if `--config` does not yet exist). Seed or bootstrap under `appflow.languages.python`:

```yaml
appflow:
  project_id: "REPLACE_ME"
  environments:
    dev:
      otlp_endpoint: "http://localhost:4318/v1/traces"
  pacing:
    queueCapacity: 8192
    maxExportBatchSize: 64
    scheduleDelayMs: 500
    exportTimeoutMs: 30000
    retryBackoffMs: 500
    retryMaxAttempts: 3
  languages:
    python:
      entrypoints:
        - fqn: "py:REPLACE_ME.module_name"
          device_id: "REPLACE_ME"
          client_id: ""
          lane: ""
          phase: ""
          processor: "batch"
      exclusions:
        fqn_prefixes:
          - "py:appflow_telemetry."
        path_globs:
          - "**/tests/**"
          - "**/__pycache__/**"
      callee_rewrite_exclusions:
        - create_journey_id
        - create_execution_id
        - emit_strict_journey_trace
      ipc:
        use: []
        custom: []
        origins: []
        threshold: 0.60

```



### 3. Step 2 — Validate Graph & Classify Nodes (`instrumentation_tool_python.py`)

Run Phase 1 (read-only) before planning or applying edits:

* **Locate graph:** `--graph <path>` (otherwise walks up from CWD looking for `build/reports/graph/graph.json` or `graph.json`).
* **Execute:** `python3 instrumentation_tool_python.py --graph <path> [--json] [--verbose]`
* **Exit codes:** `0` clean, `1` conflicts present, `2` input/load error, `3` graph validation failed, `4` internal error.
* **Built-in guardrails:** Hardcodes `HARDCODED_FQN_PREFIXES = ("py:appflow_telemetry.",)` to prevent self-recursion, skips `SKIP_DECORATORS` (FastAPI/Click/Typer/Pydantic), checks `codepoint` offsets and `def` header alignment, and flags `needs_hash_update` when only the 8-hex tail changed.



### 4. Step 3 — Detect & Splice IPC Config (`ipc_detect_python.py`)

1. **Preview / CI:** `python3 ipc_detect_python.py --graph <path> --config <cfg> --dry-run` or `--non-interactive` (writes `ipc_manifest.yml` without modifying config; `--json` prints manifest and exits).
2. **Interactive / auto-accept:** Run TUI (`curses` with automatic plain-text fallback on non-TTY or `--force-text`) or `--yes` (`D`, `E`, `O` groups; add `--yes-custom` for `C`).
3. **Python-specific groups:**
* `[D]` Catalog transports (`ipc.use`, skipping `MANUAL_ONLY_TRANSPORTS` such as `python_websocket_server`).
* `[E]` Cross-language external endpoints (`ipc.custom` with `role: endpoint_external`; excludes in-process queues).
* `[C]` Custom candidates (requires class suffix **and** 2+ IPC-verb methods; respects `exclusions.fqn_prefixes`).
* `[O]` Origin candidates (distance-1 callers of boundaries lacking an origin path -> `ipc.origins`).
* `[S]` Silent catalog entries (reference only).


4. **Backup & recovery:** Existing configs are backed up to `<config>.bak` before splicing; `--restore-backup` checks `<config>.bak` then legacy `<config>.bak.md` and moves the current file to `<config>.restored-original`.



### 5. Step 4 — Manual Runtime & Repo Wiring (Outside the Two Tools)

* **Source baseline & rollback:** Tag/backup target packages (e.g., `git checkout <tag> -- <paths>` and clear `__pycache__`).
* **Container/runtime mounts & imports:** Ensure `appflow_telemetry` and instrumented packages are mounted and importable before running import checks (`from appflow_telemetry import AppFlowTelemetry, AppFlowExecutionId`).
* **Multi-layer orchestration:** Wire `instrumentation_planner_python.py`, `instrumentation_applier_python.py`, `ipc_plan_python.py`, and `ipc_rewriter_python.py` into your runner.



### 6. Step 5 — Staged Pipeline & Convergence Execution

Follow the canonical sequence (modeled by `run_pipeline_ndchess.sh`):

1. Rollback/verify pristine -> generate `pristine` graph.
2. Telemetry `plan` -> `dry-run` -> `apply` -> compile/import verify -> regenerate `post` graph.
3. IPC `detect` (`--yes` in automation) -> `plan` -> `dry-run` -> `apply` -> compile/import verify -> regenerate `post` graph.
4. Convergence checks (planners return 0 edits) + full second-pass idempotency check (asserting source and config SHA-256 hashes are unchanged).
5. Single service/container restart at the end (`--restart`).


