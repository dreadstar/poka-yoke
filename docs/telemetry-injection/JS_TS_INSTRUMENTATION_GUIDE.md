## JavaScript/TypeScript Telemetry Injection Setup Guide

### 1. Prerequisites & Repo Layout

* **Tooling runtime:** Node.js (for `graph_generator_js.js` and `node --check`) plus the Python venv (`PyYAML`, `poka_yoke_licensing`, `_rewriter_common_js`) for the classifier and IPC detector.
* **Graph generator:** `graph_generator_js.js` emitting `graph.json` (`meta.schema_version: "2.0-prefixed-ids"`, `meta.language: "typescript"`, `meta.offset_unit: "utf16"`, `CALLS` edges with `call_site_start_offset`/`call_site_end_offset`, and `external_edges` / `EXTERNAL_INHERITS` / `EXTERNAL_IMPLEMENTS`).
* **Catalogs:** `catalog/transports_js.yaml`, `catalog/detection_hints_js.yaml`, and `catalog/origins_js.yaml`.
* **External pipeline stages:** `instrumentation_planner_js.py`, `instrumentation_applier_js.py`, `ipc_plan_js.py`, `ipc_rewriter_js.py`, and repo rollback helpers (such as `rollback_openclaw_podman_js.sh`).
* **Config & TypeScript baseline:** `telemetry_injection_config.yml` with `appflow.languages.typescript.entrypoints` and `ipc: {}`, plus `tsconfig.json`.



### 2. Step 1 — Seed Config (`appflow.languages.typescript`)

Ensure `telemetry_injection_config.yml` declares the TypeScript entrypoints and an `ipc: {}` block (required by `ipc_detect_js.py`'s nested splicer):

```yaml
appflow:
  project_id: "REPLACE_ME"
  environments:
    dev:
      otlp_endpoint: "http://localhost:4318/v1/traces"
  languages:
    typescript:
      entrypoints:
        - fqn: "ts:REPLACE_ME.entrypoint"
      ipc: {}

```

### 3. Step 2 — Generate & Validate Graph (`instrumentation_tool_js.py`)

1. Run `graph_generator_js.js --root <repo> --tsconfig <tsconfig> --out <graph.json> --scan <root> --exclude <glob>`.
2. Run Phase 1 classification (read-only):
`python3 instrumentation_tool_js.py --graph <path> [--json] [--verbose]`
3. Exit codes: `0` clean, `1` conflicts present, `2` input error, `3` validation failed, `4` internal error.
4. Key JS/TS guardrails:
* Enforces `ts:` prefix, `language: "typescript"`, `offset_unit: "utf16"`, UTF-16 span bounds, and `CALLS` target/call-site checks (allowing `super` -> `constructor`).
* Hardcodes `ts:appflow_telemetry.` exclusion and `localLogPrefix` skip.
* Skips `accessor`, `constructor`, `declare`, `overload_stub`, `field_arrow_no_signature`, `arguments_object`, `jsx_component` (TSX/JSX PascalCase), and NestJS/TypeORM/GraphQL decorators.
* Classifies `instrument`, `already_instrumented`, `needs_hash_update` (8-hex tail reconciliation), and `conflict` using `appflowJourneyId` and `appflowCallerNodeId`.





### 4. Step 3 — Detect & Splice IPC Config (`ipc_detect_js.py`)

1. **Dry-run / CI:** `--dry-run` or `--non-interactive` writes `ipc_manifest_js.yml` without modifying the config (`--json` prints the manifest to stdout).
2. **Interactive / auto-accept:** Uses `curses` when TTY + size (`>=15x60`) allow, with automatic fallback to paginated text (`--force-text` to force). Use `--yes` for `D`, `E`, `O` groups (`--yes-custom` to include `C`).
3. **Candidate groups:**
* `[D]` Catalog transports (`ipc.use`).
* `[E]` External endpoints (`ipc.custom` with `role: endpoint_external`, excluding in-process queues/channels).
* `[O]` Origins (distance-1 callers lacking an origin path, using transitive `INHERITS`/`IMPLEMENTS` and `EXTERNAL_*` supertypes).
* `[C]` Custom transport candidates (class suffix + 2+ verb-matched methods).


4. **Backup:** Writes `<config>.bak` before splicing into `appflow.languages.typescript.ipc`.



### 5. Step 4 — Repo Wiring & Rollback Baseline

* **Baseline tag discipline:** Tag clean pre-instrumentation states (`pre-instrumentation-js-*` or repo-specific rollback script) and keep extra mutated manifests (e.g., `worker/wrangler.toml`) in your reset list.
* **Artifact isolation:** In multi-language repos, write `graph-typescript.json`, `plan-typescript.json`, and `ipc-plan-typescript-{1,2}.json` so JS/TS runs do not collide with Python artifacts.



### 6. Step 5 — Staged Pipeline & Convergence Execution

* **Single-pass / telemetry-focused repos (`run_pipeline_ndchess_js.sh`):** Reset to baseline tag -> `graph` (pristine) -> `classifier` -> `plan` -> `applier` dry-run -> `[--apply]` -> `graph` (publish) -> convergence (`classifier` + empty `plan` + hierarchy-refusal cross-check + applier dry-run + source SHA-256 identity).


* **Telemetry + two-pass IPC repos (`run_pipeline_openclaw_js.sh`):** Optional `--reset` -> verify pristine -> telemetry `graph`/`classifier`/`plan`/`dry-run`/`apply`/`publish` -> IPC pass 1 (`detect` -> `plan` -> `rewriter`) -> `node --check` + `post-ipc-1` graph -> IPC pass 2 idempotency check (`0` rewriter writes) -> `node --check` + `final` graph -> telemetry & IPC convergence.



### 7. Operational Gotchas

* **All-or-nothing applier & traps:** Failed runs can leave the tree either clean (validation gate refused) or dirty (mid/post-write failure); rely on `git status` and log files rather than exit flags alone.


* **Hierarchy refusals:** Incomplete hierarchies remain `INSTRUMENT` in the classifier and must match `plan.phases.hierarchy.conflicts[].instrumented` during convergence.


* **Nested `ipc` key requirement:** `update_config_text()` refuses to auto-create `appflow.languages.typescript.ipc`—seed it before splicing.


