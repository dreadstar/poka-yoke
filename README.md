# AppFlow — Code Flow Visualizer

AppFlow turns source code into interactive, navigable flow diagrams and overlays live distributed traces on top of those diagrams. It targets polyglot codebases (Python, Kotlin, Java, AIDL, JavaScript / TypeScript / Node.js) and systems whose runtime behavior is captured in Tempo traces and Prometheus metrics.

The current viewer experience adds a trace-first live journey pane: incoming traces are streamed over WebSocket, grouped into journey and trace rows, and rendered alongside the existing graph and inspector views so live telemetry can be explored without losing the historical chain view.

The workspace contains two coordinated packages:

| Package | What it does | Key outputs |
|---|---|---|
| `appflow` | Static parser, IR, mapper, and renderer pipeline | JSON, Mermaid, Graphviz DOT, HTML/Cytoscape graphs |
| `appflow-bridge` | Live ingestion, session assembly, metrics annotation, and browser viewer | Live heatmaps, journey replay, snapshot save/compare, WebSocket dashboard |

> **Naming note:** `appflow-bridge` refers to both the directory and the CLI command installed from it. When a code block says `cd appflow-bridge` it means the directory; when it says `appflow-bridge --config ...` it means the **console-script entry point** that `pip install -e ".[dev]"` registers from `cli()` in `appflow_bridge/main.py`. They're not the same thing, even though they share a name.

---

## Table of contents

- [Architecture at a glance](#architecture-at-a-glance)
- [Repository layout](#repository-layout)
- [Installation](#installation)
- [CLI and MCP quick reference](#cli-and-mcp-quick-reference)
- [Running the stack](#running-the-stack)
- [Static graph generation](#static-graph-generation)
- [Testing](#testing)
- [Configuration](#configuration)
- [Deployment](#deployment)
- [Adding languages](#adding-languages)
- [Tips](#tips)
- [Project onboarding](#project-onboarding)
- [Agent integration (MCP)](#agent-integration-mcp)

---

## Architecture at a glance

- **Static graph generation** (`appflow` package): pipeline starts in [appflow/appflow/cli.py](appflow/appflow/cli.py), runs source parsers from [appflow/appflow/parser](appflow/appflow/parser), builds a normalized IR in [appflow/appflow/ir](appflow/appflow/ir), maps it through [appflow/appflow/mapper](appflow/appflow/mapper), and renders JSON / Mermaid / Graphviz / HTML output from [appflow/appflow/renderer](appflow/appflow/renderer).
- **Semantic and MCP integration**: implemented in [appflow/appflow/mcp](appflow/appflow/mcp), with the stdio MCP entrypoint in [appflow/appflow/mcp_server.py](appflow/appflow/mcp_server.py) and the viewer-facing semantic bridge in [appflow/appflow/viewer/semantic_api.py](appflow/appflow/viewer/semantic_api.py).
- **Live telemetry overlay** (`appflow-bridge` package): FastAPI app and routes in [appflow-bridge/appflow_bridge/bridge](appflow-bridge/appflow_bridge/bridge), ingestion and pollers in [appflow-bridge/appflow_bridge/ingestion](appflow-bridge/appflow_bridge/ingestion), session reconstruction in [appflow-bridge/appflow_bridge/session](appflow-bridge/appflow_bridge/session), metrics/heatmap support in [appflow-bridge/appflow_bridge/metrics](appflow-bridge/appflow_bridge/metrics), and dashboard assets in [appflow-bridge/appflow_bridge/viewer](appflow-bridge/appflow_bridge/viewer).
- **Project-level runtime config and ADB forwarding**: [appflow-bridge/appflow_bridge/config.py](appflow-bridge/appflow_bridge/config.py) and [appflow-bridge/deploy/adb-forward-setup.sh](appflow-bridge/deploy/adb-forward-setup.sh).
- **Process orchestration**: [visualizer-control.sh](visualizer-control.sh) at the repo root wraps the bridge stack, bridge service, static-graph HTTP server, and ADB OTLP transport into a single `start` / `stop` / `status` interface.

A compact architecture view of the current flow looks like this:

```mermaid
flowchart LR
    subgraph Source
        P[Parsers + IR + mapper]
        G[Static graph JSON]
    end

    subgraph Runtime
        T[Tempo / Prometheus / ADB OTLP]
        B[Bridge: ingestion + session assembler + routes + WebSocket]
        V[Viewer: graph / live / journey pane / inspector]
    end

    P --> G
    G --> B
    T --> B
    B --> V
    V --> B
```

## Repository layout



code-visualizer/  
├── appflow/ # Static graph generator + semantic MCP layer  
│ ├── appflow/  
│ │ ├── cli.py # CLI entry point  
│ │ ├── config.py # Config + workspace loader  
│ │ ├── mcp_server.py # MCP stdio entrypoint  
│ │ ├── mcp/ # Semantic query tools and response helpers  
│ │ ├── parser/ # Language parsers + parser registry  
│ │ ├── mapper/ # IR -> graph mapping and grouping  
│ │ ├── renderer/ # JSON / Mermaid / DOT / HTML renderers  
│ │ └── viewer/ # Semantic viewer bridge helpers  
│ ├── appflow.yml # Example single-project config  
│ ├── appflow-abhaya.yml # Mesh / Android-style config  
│ ├── appflow.workspace.yml # Multi-project workspace config  
│ ├── appflow_bridge.yml # AppFlow-side bridge config shim  
│ ├── projects/ # Generated graphs and project artifacts  
│ └── pyproject.toml  
│  
├── appflow-bridge/ # Live telemetry bridge + viewer  
│ ├── appflow_bridge/  
│ │ ├── bridge/ # FastAPI routes, websocket, graph loader  
│ │ ├── ingestion/ # Tempo / Prometheus / ADB forwarding integration  
│ │ ├── session/ # Session assembly and journey reconstruction  
│ │ ├── metrics/ # Metric annotator / heatmap models  
│ │ ├── snapshot/ # Snapshot persistence and replay helpers  
│ │ └── viewer/ # HTML / JS / CSS viewer assets  
│ ├── appflow_bridge.yml # Bridge runtime configuration  
│ ├── deploy/ # Podman Compose stack + provisioning helpers  
│ └── pyproject.toml  
│  
├── visualizer-control.sh # start/stop/status wrapper for the whole stack  
├── PROJECT_ONBOARDING.md # End-to-end project setup guide  
├── MCP_SERVER.md # MCP server and tool usage guide  
├── README.md # This file  
└── plan_\*.md, GAP_ANALYSIS.md, etc. # Planning and backlog documents

---

## Installation

Each package manages its own virtual environment.

```bash
# 1. appflow (static pipeline)
cd appflow
python3 -m venv .venv
source .venv/bin/activate
pip install -e ".[dev]"

# 2. appflow-bridge (live pipeline) — in a second terminal
cd appflow-bridge
python3 -m venv .venv
source .venv/bin/activate
pip install -e ".[dev]"
```

Installing `appflow-bridge` in editable mode registers the `appflow-bridge` console-script command used below. `visualizer-control.sh` (see next section) assumes this venv already exists at `appflow-bridge/.venv` — it will install the package into it automatically if the `appflow-bridge` command isn't found yet.

---

## CLI and MCP quick reference

AppFlow exposes two complementary interfaces:

- The CLI in [appflow/appflow/cli.py](appflow/appflow/cli.py) is the main entrypoint for generating and publishing graphs. Common commands include:
  - `appflow generate --config appflow.yml --format html --out docs/appflow/index.html`
  - `appflow generate --workspace appflow.workspace.yml --project mesh`
  - `appflow enrich-graph --config appflow.yml`
  - `appflow upload-config <project_id> <config_file>`
  - `appflow upload-graph <project_id> <graph_file>`
  - `appflow snapshot-apply-edits --project <project_id> --snapshot-id <snapshot_id> --operations-file <operations.json>`

- The MCP server in [appflow/appflow/mcp_server.py](appflow/appflow/mcp_server.py) exposes semantic and snapshot tools over stdio. Typical tool names include:
  - semantic queries: `symbol_search`, `callers_get`, `callees_get`, `references_find`, `types_hierarchy`, `path_trace`, `inspect_item`
  - project and bridge operations: `current_project_id`, `rebuild_graph`, `update_adb_device_ids`, `start_observability_stack`, `stop_observability_stack`
  - snapshot management: `upload_snapshot`, `list_snapshots`, `read_snapshot`, `apply_edits`, `diff_snapshots`, `get_change_list`

For the detailed MCP contract, examples, and VS Code configuration, see [MCP_SERVER.md](MCP_SERVER.md).

---

## Running the stack

### Recommended: `visualizer-control.sh`

The repo root includes a control script that starts and stops every piece of the live stack together, instead of juggling multiple terminals. It's idempotent — `start` restarts a service if it's already running, rather than erroring out.

```bash
./visualizer-control.sh start    # start everything (or restart if already up)
./visualizer-control.sh stop     # stop everything
./visualizer-control.sh status   # show what's running, PIDs, ports, log tails
```

`start` brings services up in this order:

1. **Bridge stack** (Podman Compose — Tempo, Prometheus, Grafana), via `docker-compose.appflow.yml` in `appflow-bridge/deploy/`, followed by `validate-stack.sh` if present.
2. **Bridge service** (`appflow-bridge --config appflow_bridge.yml`), run from `appflow-bridge/.venv`, logged to `appflow_bridge.log`, tracked via `appflow_bridge.pid`.
3. **Static HTML viewer's HTTP server** (`python3 -m http.server 8090`) serving `docs/appflow/`, logged to `http_server.log`.
4. **ADB OTLP transport**, delegated to `restart_adb_otlp_transport.sh start` if that script is present at the repo root.

`stop` tears them down in reverse order (ADB transport → bridge service → HTTP server → bridge stack), and `status` reports each service's running state, PID, port/URL, and — for the bridge service — the last 3 log lines.

If a step fails (missing venv, missing config, script not found), the script logs a clear `[ERROR]` for that step and keeps going, then reports a nonzero total error count at the end rather than aborting the whole sequence.

Run it with no arguments (or an unrecognized one) to see the same usage summary shown by `./visualizer-control.sh` alone.

### Manual / step-by-step

Useful if you want to run pieces individually, debug a specific step, or don't want Podman Compose managing things for you. This is what `visualizer-control.sh` is doing under the hood.

#### 1. Get a graph JSON for the bridge to load

The bridge needs a base graph produced by `appflow`, at the path configured in [appflow-bridge/appflow_bridge.yml](appflow-bridge/appflow_bridge.yml) (`base_graph_path`). For the default project setup that path is [appflow-bridge/projects/orbot-abhaya-android/appflow_graph.json](appflow-bridge/projects/orbot-abhaya-android/appflow_graph.json).

```bash
cd appflow
source .venv/bin/activate
appflow generate --config appflow-abhaya.yml --format json --out ./appflow_graph.json
cp ./appflow_graph.json ../appflow-bridge/projects/orbot-abhaya-android/appflow_graph.json
```

If a project already owns a graph artifact, leave it in its project-scoped location and just point the bridge config at it.

#### 2. Start the observability stack (Tempo, Prometheus, Grafana)

```bash
cd appflow-bridge/deploy
podman compose -f docker-compose.appflow.yml up -d
./validate-stack.sh

ex. appflow generate --config appflow-abhaya.yml  --format json --out ./appflow_graph.json --force-regex-fallback | tee generate.log 
```

#### 3. Start the bridge

```bash
cd appflow-bridge
source .venv/bin/activate
appflow-bridge --config appflow_bridge.yml
```

Open **http://localhost:8080**. On startup, the bridge automatically:

- verifies Tempo and Prometheus are reachable
- starts the Tempo and Prometheus pollers
- starts the session assembler and metric annotator services
- serves the viewer
- attempts to launch the ADB forwarding helper, but only if the loaded config has at least one project with `requires_adb_forwarding: true` and one or more `adb_device_ids` — otherwise it logs that forwarding was skipped rather than failing startup

The **Graph** tab shows the static graph; **Live** / **Journey** / **Heatmap** / **Snapshots** consume runtime data.

#### Full clean restart (manual path)

Needed after changing the graph, bridge config, or ADB mapping — or just run `./visualizer-control.sh start`, which does this restart logic for you.

```bash
# stop the bridge
cd appflow-bridge
source .venv/bin/activate
pkill -f 'python -m appflow_bridge.main' || true

# recreate the observability stack
cd deploy
podman compose -f docker-compose.appflow.yml down --remove-orphans
podman compose -f docker-compose.appflow.yml up -d
./validate-stack.sh

# start the bridge again
cd ..
appflow-bridge --config appflow_bridge.yml
```

### Driving it via MCP instead

The MCP layer can run the same operations from the workspace — these execute the real bridge/compose/forwarding commands rather than returning a synthetic success payload:

```text
start_observability_stack
stop_observability_stack
rebuild_graph
update_adb_device_ids
```

---

## Static graph generation

If you only need the standalone HTML/JSON diagram (no live telemetry), you don't need the bridge, `visualizer-control.sh`, or the observability stack at all:

```bash
cd appflow
source .venv/bin/activate

# Optional one-time Kotlin grammar build
python -m appflow.parser.build_grammars

# Generate a standalone HTML viewer
appflow generate --config appflow.yml --format html --out docs/appflow/index.html --verbose

# Or generate every project in a workspace
appflow generate --workspace appflow.workspace.yml

# Or generate a single project from a workspace
appflow generate --workspace appflow.workspace.yml --project mesh --verbose
```

The HTML output is self-contained — open it directly, or serve it locally:

```bash
python3 -m http.server 8090 --directory docs/appflow
```

(This is the same server `visualizer-control.sh start` manages for you automatically, on the same port, reading from the same `docs/appflow/` directory.)

### Generate schema docs from a graph file

The schema generator can target a different graph JSON file instead of the default [appflow/graph.json](appflow/graph.json):

```bash
./tools/generate_graph_schema.sh
./tools/generate_graph_schema.sh appflow/graph.json
./tools/generate_graph_schema.sh /path/to/another/graph.json /tmp/schema.md /tmp/schema.json
```

By default the script writes [graph-schema.md](graph-schema.md) and [appflow/graph-schema.json](appflow/graph-schema.json).
### Capability reference

| Capability | How to use it |
|---|---|
| Generate a local HTML diagram | `appflow generate --config appflow.yml --format html --out docs/appflow/index.html` |
| Generate all projects in a workspace | `appflow generate --workspace appflow.workspace.yml` |
| Generate one workspace project | `appflow generate --workspace appflow.workspace.yml --project mesh` |
| Start/stop/check the whole live stack | `./visualizer-control.sh {start\|stop\|status}` |
| Run just the bridge viewer manually | `appflow-bridge --config appflow_bridge.yml`, then open `http://localhost:8080` |
| View live sessions | Open the **Live** tab; sessions appear as WebSocket events arrive |
| Explore trace-driven journeys | Open the **Journey** pane; it hydrates from a compact live-pane payload and updates as traces arrive over WebSocket |
| Discover execution chains | Open the **Chains** tab; filter by entry node and select a chain |
| Replay a journey | Switch to **Journey**, pick an execution chain from the dropdown, scrub the timeline |
| Pulse a new trace node | Toggle **✨ Fireworks** in the live toolbar to briefly highlight the incoming trace node without clearing the existing overlay highlights |
| Save a snapshot | In **Journey** or **Snapshots** mode, click **Save current session**, or **Save clip** for just the current telemetry window |
| Compare snapshots | In **Snapshots** mode, check two snapshots and click **Run comparison** |
| Agent journey package | `GET /api/journeys/{journey_id}` — structured, debug-oriented payload |
| Time-clipped snapshot | `POST /api/snapshots/clipped?session_id=...&start_ms=...&end_ms=...&journey_id=...` |
| Map ADB devices | Add entries under `adb.device_project_map` in `appflow_bridge.yml` |
| Update ADB device IDs from MCP | `update_adb_device_ids` — changes configured serials for a project in the bridge config |
| Rebuild a graph and restart the bridge | `rebuild_graph` — regenerates the graph and optionally restarts the bridge process |
| Manage graph snapshots from MCP | `upload_snapshot`, `list_snapshots`, `read_snapshot`, `apply_edits`, `diff_snapshots`, and `get_change_list` — create, inspect, mutate, and compare graph snapshots |

### Feature notes

- **Multi-language parsing** — Python, Kotlin, Java, AIDL, JS/TS/Node (`.js`, `.ts`, `.mjs`, `.jsx`, `.tsx`) via a plugin-style parser registry.
- **Call-graph resolution** — cross-file edge resolution with deterministic tie-breaking and graduated confidence scoring.
- **Type-hierarchy edges** — inheritance/implementation extraction for Python, Kotlin, and Java.
- **Structural enrichment** — automatic detection of `PAR` (parallel) groups, `CONDITIONAL` decision boundaries, and class-method cluster groups.
- **Session assembly** — multi-client journey reconstruction from OpenTelemetry spans, including phase transitions, shared server/gamespace steps, and concurrency windows.
- **Heatmap overlay** — p95 latency / error-rate node coloring with threshold-based health colors and per-client filtering.
- **Execution-chain discovery** — `SessionAssembler` builds project-agnostic `ExecutionChain`s from configured entry-point rules; each chain gets a stable, filename-safe journey ID (`{project}-{entry_node}-{hash}`) indexed for fast lookup. The **Chains** tab replaces the legacy `game_id` input.
- **Project-aware multi-graph** — multiple base graphs, each with service patterns and session/client ID attributes, selectable by URL or viewer dropdown.
- **Browser viewer** — semantic relation filter rail, symbol detail drawer, path explorer for source→target hops; unresolved edges render red-dotted with per-edge confidence shown; selected node/project/filters/mode are all serialized to the URL and restored on load, across Graph, Journey, Chains, Heatmap, Live, and Snapshots tabs.
- **Trace-first live journey pane** — the bridge emits live trace events that the viewer hydrates into a compact pane state, renders journey and standalone trace rows, and switches the inspector between journey and trace detail views without waiting for a full chain reload.
- **Live overlay and fireworks co-exist** — per-item journey overlays remain active until toggled off, while a separate fireworks toggle can briefly pulse the exact incoming trace node for the current project without resetting the existing highlight state.

---

## Testing

```bash
# appflow static pipeline
cd appflow
source .venv/bin/activate
python -m pytest -q

# appflow-bridge live pipeline + viewer APIs
cd appflow-bridge
source .venv/bin/activate
python -m pytest -q
```

Targeted suites:

```bash
cd appflow-bridge
python -m pytest tests/test_snapshots.py -q
python -m pytest tests/test_snapshot_viewer.py -q
python -m pytest tests/test_adb_mapper.py tests/test_tempo_poller.py -q
```

Module sanity:

```bash
cd appflow && python3 -m compileall .
cd ../appflow-bridge && python3 -m compileall .
```

Backend readiness (with Tempo/Prometheus running, or after `./visualizer-control.sh start`):

```bash
curl -s http://localhost:3100/ready
curl -s http://localhost:9090/-/ready
```

---

## Configuration

### `appflow.yml` — static generator

- `project.name` / `project.root` — what to parse
- `lanes` — file-path → lane assignment (CLIENT, SERVER, DEVICE, etc.)
- `phases` — phase decorators / comment tags
- `events` — emit/listen bindings for event edges
- `inference` — patterns that mark model-inference nodes
- `ignore` — glob patterns to skip
- `output.default_format` / `output.out_dir`

See `appflow/appflow.yml` and `appflow/appflow-abhaya.yml` for examples.

### `appflow.workspace.yml` — multi-project orchestration

```yaml
projects:
  default:
    config_path: "./appflow.yml"
  mesh:
    config_path: "./appflow-abhaya.yml"
```

### `appflow_bridge.yml` — live bridge

- `tempo_url`, `prom_url` — observability backends
- `base_graph_path` — path to the JSON graph produced by `appflow`
- `default` / `projects` — project name, service pattern, graph path, span attribute names, plus `requires_adb_forwarding` / `adb_device_ids`
- `entry_points` — rules defining what span starts an execution chain:
  - `span_attributes` — exact attribute → value matches (e.g. `appflow.entry_point: "true"`)
  - `operation_name_patterns` — regexes matched against the span operation name
  - `node_id_patterns` — regexes matched against `appflow.node_id`
  - `chain_idle_timeout_ms` — inactivity after which a chain is marked ended
  - Rules are OR'd together, and the span's `node_id` must exist in the project graph.
- `adb.device_project_map` — static ADB serial → project mapping used by `AdbMapper`
- `heatmap` — latency / error-rate thresholds
- `session` — TTL and eviction settings, including `session.snapshot_dir` (default `./appflow_snapshots`)

See `appflow-bridge/appflow_bridge.yml`.

### `visualizer-control.sh` — internal paths and ports

These are set as variables near the top of the script; edit the script directly to change them (there's no separate config file for it):

- `HTTP_PORT` — port for the static viewer's HTTP server (default `8090`)
- `COMPOSE_FILE` — Podman Compose file name (`docker-compose.appflow.yml`)
- `BRIDGE_CONFIG` — path to `appflow_bridge.yml` used when launching the bridge service
- Log files: `http_server.log`, `appflow_bridge.log`, `adb_otlp_transport.log` (repo root)
- PID files: `appflow_bridge.pid`, `adb_otlp_transport.pid` (repo root)
- `ADB_TRANSPORT_SCRIPT` — expects `restart_adb_otlp_transport.sh` at the repo root, invoked with `start` / `stop` / `status`

---

## Deployment

Scaffolding lives in `appflow-bridge/deploy/`:

- `docker-compose.appflow.yml` — Tempo, Prometheus, and Grafana stack
- `grafana-provisioning/` — datasource + dashboard auto-provisioning
- `adb-forward-setup.sh` — Android OTLP port-forward helper; reads project-level ADB config and allocates host ports dynamically (no hard-coded serials)
- `validate-stack.sh` — readiness checks

Bring the stack up with `./visualizer-control.sh start`, or manually with the two commands under [Running the stack](#running-the-stack).

---

## Adding languages

AppFlow discovers source files by extension and routes each file through a `ParserRegistry`. Adding a language means implementing one parser class and registering it.

### The parser contract

Every parser lives in `appflow/appflow/parser/` and exposes a `parse_file` class method:

```python
from ..ir.models import IRNode, IREdge
from ..config import AppFlowConfig

class MyParser:
    @classmethod
    def parse_file(cls, file_path: str, cfg: AppFlowConfig) -> tuple[dict[str, IRNode], list[IREdge]]:
        ...
```

Return values:

- `nodes` — mapping from node `id` to `IRNode`. The `id` should match the `appflow.node_id` values emitted by the project's telemetry.
- `edges` — list of `IREdge` representing calls, events, inheritance, etc.

Each `IRNode` should include `id`, `label`, `node_type`, `lane`, `language`, a `source_ref` (`file_path`, `line_start`, `line_end`, `class_name`, `module`), and `badges` (e.g., `Badge(BadgeType.LANGUAGE, "go")`).

### Registering a parser

Edit `appflow/appflow/parser/__init__.py`:

```python
def _import_my_parser(file_path: str, cfg: AppFlowConfig) -> tuple[dict[str, IRNode], list[IREdge]]:
    from .my_parser import MyParser
    return MyParser.parse_file(file_path, cfg)

DEFAULT_REGISTRY.register(
    ParserPlugin(name="my_lang", extensions=(".myext",), parse=_import_my_parser)
)
```

Use lazy imports inside the wrapper so the CLI stays fast and doesn't import parsers for files it never sees.

The registry maps file extensions to plugins (`appflow/cli.py` builds `SOURCE_EXTENSIONS` from `DEFAULT_REGISTRY.extensions()` and calls `DEFAULT_REGISTRY.parse_file(f, cfg)` for every matching file). Extensions are stored lowercase with a leading dot; multiple extensions can map to one parser (e.g. the JS/TS plugin handles `.js`, `.mjs`, `.jsx`, `.ts`, `.tsx`, `.mts`, `.cts`).

### Design tips for new parsers

- Start with a robust AST library if one exists for the language; fall back to regex only when no AST is available.
- Reuse `extract_annotations()` from `annotation_parser.py` to let `// @appflow:` comments override lane, node type, label, or phase.
- Use `cfg.lane_for_path(file_path)` to map file paths to lanes from `appflow.yml`.
- Keep node IDs deterministic and stable across runs — AppFlow matches telemetry spans to these IDs.
- Add unit tests in `appflow/tests/` that run `ParserRegistry.parse_file()` on sample source files and assert node counts, edge counts, and key IDs.

---

## Tips

- Use `appflow-abhaya.yml` for mesh-focused Android repository layouts (Orbot/Abhaya style).
- The HTML viewer is self-contained and works offline once generated.
- Journey IDs are stable for the same entry context and safe to use in filenames/URLs; clipped snapshots embed the journey ID so agents can reload a specific chain.
- The bridge supports project switching from the toolbar dropdown; the selected project, node, filters, and mode are all encoded in the URL for sharing.
- Prefer `./visualizer-control.sh status` over manually checking `podman compose ps` / `ps -p $(cat appflow_bridge.pid)` / port scans — it checks all four services and shows PIDs, ports, and recent log lines in one shot.
- `visualizer-control.sh start` is safe to run repeatedly — it detects and restarts anything already up rather than erroring, so it doubles as a one-command "reset everything" during development.

---

## Project onboarding

For a step-by-step guide to setting up a project so AppFlow can visualize its code and overlay telemetry, see [`PROJECT_ONBOARDING.md`](PROJECT_ONBOARDING.md). It covers writing `appflow.yml` and source annotations, generating HTML/JSON graphs, configuring `appflow_bridge.yml` and the observability stack, instrumenting applications and cross-device span links, and workspace mode for multi-project repositories.

---

## Agent integration (MCP)

For details on using AppFlow's semantic tools through an MCP server, see [`MCP_SERVER.md`](MCP_SERVER.md).

The workspace includes a VS Code MCP configuration in [.vscode/mcp.json](.vscode/mcp.json) and [.vscode/settings.json](.vscode/settings.json), so Copilot Chat in VS Code can discover the local AppFlow MCP server from this repository.

The MCP contract prefers `project_id` for project-scoped operations. `graph_path` is only an explicit override for a specific JSON file, and `update_adb_device_ids` uses the `device_ids` argument. The bridge config path is resolved internally by the tool, so callers don't need to pass `config_path`.

Implemented tools:

- `symbol.search`
- `callers.get`
- `callees.get`
- `references.find`
- `types.hierarchy`
- `path.trace`
- `inspect.item`
- `current_project_id`
- `rebuild_graph`
- `update_adb_device_ids`

`MCP_SERVER.md` covers generating the required JSON graph, wrapping the tools for stdio/SSE MCP transports, client configuration and example queries, and reusing the workspace MCP setup in future sessions.

## Graph generation via Gradle (`generateGraph`)

For Android/Kotlin/Java projects, AppFlow includes a Gradle‑based graph generator that produces a detailed JSON graph of the code structure directly from your Android build environment. This task is useful when you want to generate the graph during a Gradle build, using the same Kotlin compiler infrastructure as your project.

### When to use it

-   Your project is an Android app or a Kotlin/Java multi‑module project.
-   You want the graph to be generated as part of your CI/CD pipeline or as a build artifact.
-   You need fine‑grained control over source directories and imports, and you want to avoid setting up a separate Python environment for the initial extraction.

### How it works

The graph generator is a custom Gradle task defined in `graph-generator.gradle.kts`. It:

1.  Scans your source directories (both `java` and `kotlin`).
2.  Uses the Kotlin compiler’s PSI (Program Structure Interface) to parse each file.
3.  Collects all declarations (packages, classes, methods, properties) and their source locations.
4.  Builds a call graph by resolving calls across files, using a deterministic heuristic (name matching, parameter counts, import resolution).
5.  Writes a JSON file to `build/reports/graph/graph.json` containing nodes (packages, classes, methods, properties) and edges (CALLS, INHERITS, IMPLEMENTS).

### Usage

To run the generator, from your project root:

bash

Copy

Download

./gradlew generateGraph --rerun-tasks

If you have already generated a graph and want to force a fresh run (ignoring Gradle’s up‑to‑date checks), always include `--rerun-tasks`.

The JSON file will be written to `build/reports/graph/graph.json`. You can then copy it to your AppFlow workspace (e.g., `projects/<project-id>/appflow_graph.json`) for further enrichment and visualization.

### Output structure

The generated JSON contains:

-   `nodes`: list of nodes with `id`, `label`, `type`, `shape`, `color`, `popup` (source file, lines, class, module, docstring, badges), `definitions`, `references`, `supertypes`, `subtypes`, and `semantic_labels`.
-   `edges`: list of edges with `source`, `target`, `type` (CALLS, INHERITS, IMPLEMENTS), `semantic_type`, and `confidence`.
-   `unresolved_calls` and `ambiguous_calls`: arrays describing calls that could not be resolved uniquely, with file, line, and reason.
-   `skipped_files`: files that were skipped during parsing (e.g., due to missing Kotlin module) with a reason.
-   `meta`: generation timestamp, schema version, resolution stats.

### Skipped files

The generator logs a warning for each file it cannot parse (e.g., Java files that reference Kotlin types without a module context). These files appear in the `skipped_files` array. This does **not** stop the graph generation; the remaining files are still processed.

### Dependencies

The generator uses the Kotlin compiler (K1 API) and Gson. It is self‑contained in `graph-generator.gradle.kts` and is applied automatically when you run the `generateGraph` task. No additional Python environment is required.

* * *

## Graph Enrichment (`appflow enrich-graph`)

After you have a base JSON graph from either the Gradle generator or the Python parser, you can run the enrichment step to add semantic annotations that are essential for the visualizer and live telemetry overlay. This step is part of the `appflow` CLI and is normally invoked automatically by the bridge, but you can also run it manually.

### What enrichment adds

The enrichment process:

-   Runs a **semantic resolver** that computes full definitions, references, supertypes, and subtypes for each node.
-   Adds **caller/callee lists** to every node – sorted lists of node IDs that call (or are called by) that node.
-   Enhances the `popup` object with extra fields useful for tooltips:
    
    -   `callers_count`, `callees_count`
    -   `semantic_labels`
    -   `language`, `shape`, `color`
    -   `metadata` containing any underscore‑prefixed annotation fields (e.g., `_return_type`, `_parameters`).
-   Builds a top‑level **`semantic`** summary containing:
    
    -   `stats`: total symbols, semantic edges, etc. (from the resolver)
    -   `relations`: full lists of `call`, `inherit`, `implement`, and other relation types
    -   `node_type_counts`: breakdown of node types in the graph
    -   `total_nodes` and `total_edges`

### How to run it

The enrichment is integrated into the `appflow` CLI. Typically, you run it after generating a base graph, and it modifies the graph file in place (or writes a new one, depending on your pipeline). The command:

```bash


cd appflow
source .venv/bin/activate
appflow enrich-graph --config appflow-abhaya.yml --debug

```

The `--debug` flag prints detailed logs about the enrichment process. The enriched graph is written back to the project’s `appflow_graph.json` (overwriting the base graph), ready for use by the bridge and viewer.

### When to run it

-   After any change to the source code that affects the call graph or class hierarchy.
-   Before starting the bridge, because the bridge loads the enriched graph to serve live data.
-   As part of your CI pipeline, after the graph generation step.

### Integration with the bridge

The bridge service (`appflow-bridge`) automatically loads the enriched graph from the path configured in `appflow_bridge.yml` (`base_graph_path`). If you run `appflow enrich-graph` manually, ensure the output path matches the one the bridge expects. The enrichment step does not require the bridge to be running; it can be run independently.

### Example output snippet (enriched popup)

```json

{
  "id": "com.example.MyClass.method",
  "popup": {
    "source_file": "app/src/main/java/com/example/MyClass.java",
    "class": "MyClass",
    "callers_count": 3,
    "callees_count": 5,
    "semantic_labels": ["sync_fn"],
    "language": "java",
    "shape": "rect",
    "color": "#E67E22",
    "metadata": {
      "return_type": "void",
      "parameters": ["String arg1", "int arg2"]
    }
  }
}
```

### Why it matters

The enriched graph is the backbone of the interactive visualizer: it powers the **Graph** tab’s search, filtering, and detail drawer, the **Callers/Callees** panels, the **Path explorer**, and the **Semantic** filter rail. Without enrichment, the graph remains raw and lacks the semantic context needed for effective navigation and live overlay.

### Third Party Python parser

Using codemap (`https://github.com/kogriv/codemap`) as third party pythong graph generator `pip install codmap`

`~/workspace/code-graph-generator/codemap build /home/d8rkl3ft/workspace/code-visualizer/appflow-bridge -o code-visualizer-appflow-bridge-python-graph.json`

`~/workspace/code-graph-generator/codemap build ../code-visualizer/appflow -o code-visualizer-graph.json`

`tools/python_codemap_converter.py` converts json graphs from codemap to code-visuallizer graph format (FastAPI)
`python python_codemap_converter.py /home/d8rkl3ft/workspace/codemap_analysis/code-visualizer-appflow-bridge-python-graph.json`

### Third Party Jvascript/TS/React parsers
testing with https://github.com/yassinekrika/cli-node-graph 
`npm install -g cli-node-graph`  only works with projects with tsconfig

trying code-graph-generator `https://github.com/Aman-s12345/code-graph-generator`
`npm i code-graph-generator`

`npx code-graph-generator /home/d8rkl3ft/workspace/code-visualizer/appflow-bridge/appflow_bridge/viewer -o ./visualizer-js.json`

### schema generator
genson `https://pypi.org/project/genson/`
`pip install genson`
`genson -i 2 /home/d8rkl3ft/workspace/code-graph-generator/visualizer-js.json > code-graph-generator-schema.json`
`genson -i 2 /home/d8rkl3ft/workspace/code-visualizer/appflow-bridge/projects/orbot-abhaya-android/appflow_graph.json > visualizer-schema.json`


## Our generator setup

```
cd /home/d8rkl3ft/workspace/code-visualizer
source .venv/bin/activate
pip install "jedi>=0.19"
python -c "import jedi; print('jedi', jedi.__version__)"
```


## Licensing

**appflow** and **appflow-bridge** are **dual-licensed**:

- **AGPL-3.0-or-later** — the default open-source license. See [`LICENSE`](./LICENSE).
- **Commercial License** — available for users who cannot comply with the AGPL. See [`COMMERCIAL-LICENSE.md`](./COMMERCIAL-LICENSE.md).

For commercial licensing inquiries, contact: [your-email@yourdomain.com]

### Contributing

By contributing to this project, you agree to the terms of our [Contributor License Agreement (CLA)](./CLA.md). This allows us to maintain the dual-licensing model and protects both you and the project.