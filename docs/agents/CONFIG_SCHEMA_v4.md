# telemetry_injection_config.yml — Canonical Schema v3.1 (Draft)
appflow:
  project_id: "<project-id>"              # required non-empty string
  default_environment: "dev"              # optional; runners typically default to "dev"

  environments:                           # required mapping; <env> must match --environment
    dev:
      otlp_endpoint: "http://localhost:4318/v1/traces" # URL | "none" | "adb" (JVM)
      # Optional per-language overrides (check target loader support; not universal):
      #   java: "adb" | "ADB_PROXY" | "NONE" | "<url>"
      #   typescript: "<url>" | "none"
      #   python: "<url>" | "none"

  pacing:                                 # required for Java/JVM; optional/extended in TS/PY
    queueCapacity: 2048
    maxExportBatchSize: 512
    scheduleDelayMs: 500
    exportTimeoutMs: 30000
    retryBackoffMs: 500
    retryMaxAttempts: 3
    # Extended TS/batch tuning (optional):
    maxQueueBytes: 31457280
    chunkMaxBytes: 131072
    flushBudgetMs: 5000
    sendBackoffMs: 0
    overflowPolicy: "drop_newest"
    pressureSignaling: true
    pressureWarnAtDepth: 6144
    pressureClearAtDepth: 4096

  languages:                              # populate each active language family
    python:
      entrypoints:
        - fqn: "py:<module>.<func>"
          device_id: "<literal-or-${expr}>"
          processor: "batch"              # "batch" | "simple"
          client_id: ""                   # optional
          lane: ""                        # optional
          phase: ""                       # optional
          anchor_callee_fqn: "py:<module>.<helper>" # optional
      exclusions:
        fqn_prefixes: ["py:appflow_telemetry."]
        path_globs: ["**/tests/**", "**/__pycache__/**"]
      callee_rewrite_exclusions:
        - create_journey_id
        - emit_strict_journey_trace
      ipc:
        use: []                           # catalog ID strings OR {name, use, match, exclude?}
        custom: []                        # endpoint_external | inherits caller | payload
        origins: []                       # {name, description?, match: {fqn|names}}
        threshold: 0.60                   # optional float

    typescript:
      entrypoints:
        - fqn: "ts:<pkg>.<entry>"
          device_id: "<literal-or-${expr}>"
          processor: "batch"              # optional / runtime-specific
          client_id: ""                   # optional
          lane: ""                        # optional
          phase: ""                       # optional
          anchor_callee_fqn: "ts:<pkg>.<helper>" # optional
          wrangler_config: "<path>"       # optional (Cloudflare/Wrangler)
          html_entrypoint: "<path>"       # optional
      exclusions:
        fqn_prefixes: []                  # optional (alignment target)
        path_globs: ["**/node_modules/**", "**/dist/**", "**/tests/**"]
      callee_rewrite_exclusions: []       # optional (alignment target)
      ipc:
        use: []                           # keep `exclude` as a sibling of `match`, not inside it
        custom: []
        origins: []
        threshold: 0.60

    java:
      entrypoints:
        - fqn: "android-startup"          # or "jv:<pkg>.<Class>.<method>"
          processor: "pacing"             # "pacing" | "simple" | "batch" (pacing for adb)
          configure_at:                   # required when fqn == "android-startup"
            - fqn: "jv:<pkg>.<AppOrActivity>.onCreate"
              anchor_callee_fqn: "jv:<pkg>.<Helper>.init" # optional
      exclusions:
        fqn_prefixes: ["jv:<telemetry_pkg>."]
        path_globs: ["**/build/**", "**/src/test/**", "**/src/androidTest/**"]
      callee_rewrite_exclusions:
        - emitStrictJourneyTrace
        - createJourneyId
      interfaces:                         # canonical under languages.java (legacy top-level unwrapped)
        instrument_declarations: true
        sam_label_fallback: true
      defaults:                           # canonical under languages.java
        on_declarations: true
      foreground_service:                 # canonical under languages.java
        service_class_simple_names: ["Service", "VpnService"]
        contract_callees: ["startForeground"]
        placement:
          allow_loops: false
          allow_lambdas: false
      ipc:                                # canonical splice target for javakotlin/scripts/ipc_detect.py
        use: []
        custom: []                        # supports JVM `payload:` descriptors in addition to markers
        origins: []
        threshold: 0.60
```[cite: 2, 3, 4, 5, 7, 8]

### Field-Level Accuracy Notes
* **Java `entrypoints` (`load_config` vs. template):** In `instrumentation_tool.py`, `android-startup` requires non-empty `configure_at` entries with `jv:` FQNs, whereas non-Android `jv:` entrypoints are the `device_id`-bearing alternative[cite: 3, 8].
* **Config-file `ipc` seeding:** Java's refactored `ipc_detect.py` can scaffold `appflow.languages.java.ipc` on missing blocks, TS expects `ipc: {}` seeded before splicing, and Python bootstraps from `CONFIG_TEMPLATE` when the file does not exist[cite: 2, 4, 5].
* **FQN matching:** `fqn` / `fqn_prefixes` values may appear bare (`py:...`, `ts:...`, `jv:...`) or with an 8-hex tail depending on the graph stage that emitted them[cite: 5, 6, 7, 8].