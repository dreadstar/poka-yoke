# AppFlow MCP Server — Agent Integration Guide

This document describes the MCP server as implemented in `appflow/appflow/mcp_server.py`. It is authoritative for the wire protocol, tool names, argument schemas, and error semantics. Where it diverges from previous documentation, this document wins.

Companion docs: [README.md](README.md), [PROJECT_ONBOARDING.md](PROJECT_ONBOARDING.md).

---

## 1. What the MCP server is

The AppFlow MCP server exposes read and mutate operations against AppFlow graph JSON over the Model Context Protocol. It is a **line-delimited JSON-RPC 2.0 server on stdio** — one request per line on stdin, one response per line on stdout. No HTTP, no SSE, no streaming.

Tools are grouped into six functional areas:

| Area | Tools |
|---|---|
| **Graph queries** | `symbol_search`, `callers_get`, `callees_get`, `references_find`, `types_hierarchy`, `path_trace` |
| **Graph projection** | `filter_graph`, `highlight_neighborhood`, `collect_recursive_call_plan` |
| **Project & graph storage** | `upload_graph`, `upload_config`, `rebuild_graph`, `inspect_item` |
| **Snapshots** | `upload_snapshot`, `list_snapshots`, `read_snapshot`, `diff_snapshots`, `apply_edits`, `release_lock`, `get_snapshot_status`, `get_change_list` |
| **Observability stack** | `check_observability_stack`, `start_observability_stack`, `stop_observability_stack` |
| **Device forwarding** | `update_adb_device_ids` |

**Total: 25 tools.**

`current_project_id` appears in the server's internal description map but is **not registered in `tool_map`**. It does not appear in `tools/list` and cannot be called via `tools/call`. Treat it as absent.

---

## 2. Startup behavior — license enforcement

The server fail-closes on license. Before serving any request, `main()` runs:

```python
enforce_license()
start_periodic_checkin()
```

The license check-in emits its own diagnostic lines to stdout. Because MCP is line-delimited JSON-RPC on stdout, the code temporarily redirects `sys.stdout` to `sys.stderr` for the duration of `enforce_license()`. This means:

- **Check-in success or failure is visible in the server's stderr**, not in the JSON-RPC stream.
- If the license check-in fails, the process exits before any MCP traffic is read. The client sees a closed pipe and a stderr message like `[poka-yoke] check-in request failed: … Network is unreachable`.
- `start_periodic_checkin()` spawns a background thread that re-checks hourly. After 2 consecutive misses, the thread sends SIGTERM to the process. **If your MCP session mysteriously dies after hours of idle**, check `/tmp` or your stderr capture — the periodic thread may have terminated it.

Proxy configuration is inherited from the process environment, exactly as described in `PROXY_SUPPORT_ADDENDUM.md`. Set `HTTPS_PROXY` (or `ALL_PROXY`) before launching the server.

---

## 3. Wire protocol

### 3.1 Framing

One JSON object per line, no length prefix, no headers.

```
→ {"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}
← {"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2024-11-05","capabilities":{"tools":{}},"serverInfo":{"name":"appflow","version":"1.0.0"}}}

→ {"jsonrpc":"2.0","id":2,"method":"tools/list"}
← {"jsonrpc":"2.0","id":2,"result":{"tools":[...]}}

→ {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"symbol_search","arguments":{"project_id":"my-project","name_or_pattern":"processMove"}}}
← {"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"{...tool result JSON...}"}],"isError":false}}
```

### 3.2 Methods

| Method | Behavior |
|---|---|
| `initialize` | Returns `protocolVersion: "2024-11-05"`, `capabilities: {tools: {}}`, `serverInfo: {name: "appflow", version: "1.0.0"}` |
| `tools/list` | Returns array of tools, each with `name`, `description`, `inputSchema` |
| `tools/call` | Executes a tool; see §3.3 for the two failure modes |

Unknown methods return a JSON-RPC `error` with code `-32601`.

### 3.3 Tool call responses — two levels of failure

**There are two structurally different ways a `tools/call` can fail.** A client must handle both.

**Level 1 — unknown tool (JSON-RPC error).** The requested name is not in `tool_map` after alias resolution:

```json
{
  "jsonrpc": "2.0",
  "id": 3,
  "error": {"code": -32601, "message": "Unknown tool: foo_bar"}
}
```

The tool does not exist. Fix the name.

**Level 2 — tool exists but the function raised an exception.** The response is a **normal result** with `isError: true`:

```json
{
  "jsonrpc": "2.0",
  "id": 3,
  "result": {
    "content": [{"type": "text", "text": "{\"ok\": false, \"error\": \"project not found: foo\"}"}],
    "isError": true
  }
}
```

The tool exists and ran, but its implementation raised. The `text` field is always a JSON string — `{"ok": false, "error": "<exception message>"}` in this case.

**Success case.** `isError: false` and `text` is the tool's return value serialized as JSON:

```json
{
  "jsonrpc": "2.0",
  "id": 3,
  "result": {
    "content": [{"type": "text", "text": "{\"ok\": true, \"data\": [...], \"meta\": {...}}"}],
    "isError": false
  }
}
```

### 3.4 Inner tool payload

The `content[0].text` string, when parsed, is a tool-specific JSON object. The specific fields differ per tool, but the majority follow this convention:

```json
{
  "ok": true,
  "data": [ ... tool-specific results ... ],
  "meta": {
    "schema_version": "1.3",
    "graph_hash": "sha256:...",
    "execution_ms": 12
  }
}
```

Clients should treat `content[0].text` as an opaque string that happens to be JSON, parse it, and inspect `ok` and/or `data`. The JSON-RPC `isError` flag is authoritative for "did the function throw"; the inner `ok` is what the function itself reports.

---

## 4. Tool name aliases

Every tool can be called by two or three names. `tools/list` reports the **underscore form** as the canonical name. Both `tools/call` naming styles work identically because `MCPServer.alias_map` normalizes before dispatch.

| Canonical name | Alias(es) |
|---|---|
| `symbol_search` | `symbol.search` |
| `callers_get` | `callers.get` |
| `callees_get` | `callees.get` |
| `references_find` | `references.find` |
| `types_hierarchy` | `types.hierarchy` |
| `path_trace` | `path.trace` |
| `rebuild_graph` | `rebuild.graph` |
| `inspect_item` | `inspect.item` |
| `check_observability_stack` | `check.observability_stack` |
| `start_observability_stack` | `start.observability_stack` |
| `stop_observability_stack` | `stop.observability_stack` |
| `update_adb_device_ids` | `update.adb_device_ids` |
| `upload_graph` | `upload.graph` |
| `upload_config` | `upload.config` |
| `list_snapshots` | `list.snapshots` |
| `read_snapshot` | `read.snapshot` |
| `get_change_list` | `get.change_list` |
| `apply_edits` | `apply.edits` |
| `release_lock` | `release.lock` |
| `get_snapshot_status` | `get.snapshot_status` |
| `diff_snapshots` | `diff.snapshots` |
| `upload_snapshot` | `upload.snapshot` |
| `filter_graph` | `filter.graph` |
| `highlight_neighborhood` | `highlight.neighborhood` |
| `collect_recursive_call_plan` | `collect.recursive_call_plan` |

**Practical note:** an agent that inspects `tools/list` sees only the underscore form and should call by that name. Dot aliases are useful for hand-written clients or when migrating from older docs.

---

## 5. Tool reference

Argument columns: **R** = required by JSON schema, **O** = optional. Schema-enforced requirements are noted; tools with prose-only "required" semantics (e.g., one-of-two arguments) are flagged explicitly.

### 5.1 Graph queries

#### `symbol_search`
Search nodes by pattern against node IDs. Case-insensitive substring match.

| Arg | Kind | Notes |
|---|---|---|
| `name_or_pattern` | R (string) | Pattern to match |
| `project_id` | R (string) | Project context |
| `snapshot_id` | O (string) | Query a snapshot instead of live graph |
| `kind` | O (string \| null) | Filter by node type (`CLASS`, `SYNC_FN`, `ASYNC_FN`, `PACKAGE`, `INTERFACE`) |

#### `callers_get`
Nodes that call the given node (backward traversal of `CALLS` edges).

| Arg | Kind | Notes |
|---|---|---|
| `symbol_or_node` | R (string) | Node ID or fuzzy pattern |
| `project_id` | R (string) | |
| `snapshot_id` | O (string) | |
| `depth` | O (integer, default 1) | `>1` enables transitive walk |
| `include_indirect` | O (boolean, default false) | |

#### `callees_get`
Nodes called by the given node (forward traversal of `CALLS` edges). Same argument shape as `callers_get`.

#### `references_find`
Return edges where the given node is the target, with source node and edge type.

| Arg | Kind |
|---|---|
| `symbol` | R (string) |
| `project_id` | R (string) |
| `snapshot_id` | O (string) |

#### `types_hierarchy`
Inheritance / implementation traversal.

| Arg | Kind | Notes |
|---|---|---|
| `type_symbol` | R (string) | |
| `project_id` | R (string) | |
| `snapshot_id` | O (string) | |
| `direction` | O (enum: `up` \| `down` \| `both`, default `both`) | |
| `max_depth` | O (integer, default 3) | |

#### `path_trace`
BFS shortest path between two nodes.

| Arg | Kind | Notes |
|---|---|---|
| `source` | R (string) | |
| `target` | R (string) | |
| `project_id` | R (string) | |
| `snapshot_id` | O (string) | |
| `relation` | O (string, default `CALLS`) | |
| `max_hops` | O (integer, default 8) | |

### 5.2 Graph projection

#### `filter_graph`
Filter and project a project's live (or snapshot) graph to a smaller subgraph.

| Arg | Kind | Notes |
|---|---|---|
| `project_id` | R (string) | |
| `level` | O (enum: `method` \| `class` \| `file` \| `package` \| `fullgraph`, default `method`) | |
| `lanes` | O (array\<string\>) | |
| `phases` | O (array\<string\>) | |
| `relations` | O (array\<string\>) | |
| `selection_tree_selections` | O (array\<object\>) | **Not in older docs** — include if you are filtering via the UI's selection tree |
| `files` | O (array\<string\>) | |
| `packages` | O (array\<string\>) | |
| `show_external` | O (boolean, default `true`) | |
| `snapshot_id` | O (string) | |

#### `highlight_neighborhood`
Union of neighborhoods around a set of anchor nodes.

| Arg | Kind | Notes |
|---|---|---|
| `project_id` | R (string) | |
| `node_ids` | R (array\<string\>) | |
| `snapshot_id` | O (string) | |
| `radius` | O (integer, default 1) | |
| `level` | O (enum, default `method`) | |

#### `collect_recursive_call_plan`
Build a recursive instrumentation plan starting from an entry node.

| Arg | Kind | Notes |
|---|---|---|
| `start_node_id` | — (alias) | Alias for `entry_node_id` |
| `entry_node_id` | one-of group | Required if `entry_file_path` is not provided |
| `entry_file_path` | one-of group | Required if `entry_node_id` is not provided |
| `project_id` | one-of group | Required unless `graph_path` is provided |
| `graph_path` | one-of group | Explicit graph JSON path |
| `max_depth` | O (integer) | |
| `include_unresolved_calls` | O (boolean, default `false`) | |
| `include_ambiguous_calls` | O (boolean, default `false`) | |
| `include_inheritance` | O (boolean, default `false`) | |
| `scope_filter` | O (string) | |

**Schema note:** the JSON schema does not enumerate a `required` array. The one-of semantics above are runtime requirements enforced by the underlying function. This is the **only** tool in the server that accepts `graph_path` — all other tools resolve the graph from `project_id` (and optionally `snapshot_id`).

### 5.3 Project & graph storage

#### `upload_graph`
Upload a graph JSON payload directly into project storage.

| Arg | Kind | Notes |
|---|---|---|
| `project_id` | R (string) | |
| `content` | R (string) | **Full graph JSON as a string**, not a file path |

#### `upload_config`
Upload a project's `appflow.yml` into bridge storage.

| Arg | Kind | Notes |
|---|---|---|
| `project_id` | R (string) | |
| `content` | R (string) | **Full YAML as a string** |

#### `rebuild_graph`
Rebuild a project's graph artifact.

| Arg | Kind | Notes |
|---|---|---|
| `project_id` | R (string) | |
| `graph_path` | O (string) | Accepted by the schema but consult §5.2 note — this tool takes `graph_path` for direct invocation |
| `restart` | O (boolean) | Restart the bridge after rebuild |

#### `inspect_item`
Inspect a visualizer or semantic item by stable ID.

| Arg | Kind | Notes |
|---|---|---|
| `item_id` | R (string) | Accepts `node-<id>`, `symbol-<id>`, `journey-<id>`, `state-<id>` |
| `project_id` | R (string) | |

### 5.4 Snapshots

All snapshot tools require `project_id` (except where noted). Snapshot storage is under `$POKAYOKE_DATA_DIR/snapshots/`.

#### `upload_snapshot`
Import a local graph JSON file into snapshot storage.

| Arg | Kind | Notes |
|---|---|---|
| `project_id` | R (string) | |
| `file_path` | R (string) | **Local path on the machine running the MCP server**, not a remote path |
| `description` | O (string) | |

#### `list_snapshots`
| Arg | Kind |
|---|---|
| `project_id` | R (string) |

#### `read_snapshot`
| Arg | Kind |
|---|---|
| `project_id` | R (string) |
| `snapshot_id` | R (string) |

#### `diff_snapshots`
| Arg | Kind |
|---|---|
| `project_id` | R (string) |
| `snapshot_a` | R (string) |
| `snapshot_b` | R (string) |

#### `apply_edits`
Apply a list of graph mutation operations to a snapshot, producing a new snapshot.

| Arg | Kind | Notes |
|---|---|---|
| `project_id` | R (string) | |
| `snapshot_id` | R (string) | Source snapshot |
| `operations` | R (array\<object\>) | Operation objects |
| `author` | O (string, default `"agent"`) | Recorded in the change log |
| `ttl_seconds` | O (integer, default `300`) | Lock TTL |

Operation shapes are documented in `PROJECT_CONTEXT.md` (once published) and in the `apply_edits` implementation. The change log records the `author` value; use it to distinguish automated agents.

#### `release_lock`
| Arg | Kind | Notes |
|---|---|---|
| `project_id` | R (string) | |
| `snapshot_id` | R (string) | |
| `owner` | O (string, default `"agent"`) | Must match the author that acquired the lock |

#### `get_snapshot_status`
| Arg | Kind |
|---|---|
| `project_id` | R (string) |
| `snapshot_id` | R (string) |

#### `get_change_list`
| Arg | Kind |
|---|---|
| `project_id` | R (string) |
| `snapshot_id` | R (string) |

### 5.5 Observability stack

#### `check_observability_stack`
No arguments. Returns readiness of Tempo, Prometheus, Grafana.

#### `start_observability_stack`
| Arg | Kind | Notes |
|---|---|---|
| `force` | O (boolean) | Restart even if running |

#### `stop_observability_stack`
No arguments.

### 5.6 Device forwarding

#### `update_adb_device_ids`
Update the bridge's configured ADB serials for a project.

| Arg | Kind | Notes |
|---|---|---|
| `project_id` | R (string) | |
| `device_ids` | O (array\<string\>) | **Argument is `device_ids`, not `adb_device_ids`**. The tool updates the project entry in the bridge config and restarts forwarding. |

---

## 6. Client integration

### 6.1 Direct Python usage (in-process)

```python
from appflow.mcp import tools, snapshot

result = tools.callers_get(
    symbol_or_node="com.example.GameActivity.onClick",
    project_id="my-project",
    depth=2,
    include_indirect=True,
)
print(result["data"])
```

The tool functions return plain Python dicts. They do not go through the JSON-RPC envelope. This is the fastest path for a script that already runs inside the AppFlow virtualenv — no MCP transport is involved.

### 6.2 Stdio MCP client (VS Code)

The repository ships `.vscode/mcp.json`:

```json
{
  "servers": {
    "appflow": {
      "type": "stdio",
      "command": "/home/d8rkl3ft/workspace/code-visualizer/appflow-bridge/.venv/bin/python",
      "args": ["-m", "appflow.mcp_server"],
      "cwd": "/home/d8rkl3ft/workspace/code-visualizer/appflow",
      "env": {
        "PYTHONPATH": "/home/d8rkl3ft/workspace/code-visualizer/appflow"
      }
    }
  }
}
```

The same `.vscode/settings.json` registers it with VS Code's Copilot Chat. Copy both files, adjust paths to your workspace, and the server appears in Copilot's tool list.

### 6.3 Running it manually

```bash
cd appflow
source .venv/bin/activate
python -m appflow.mcp_server
```

Or, if the package is installed:

```bash
appflow-mcp
```

Both are equivalent. The stdin/stdout behavior is identical.

---

## 7. Snapshot editing workflow

The standard apply-diff-release pattern:

```python
from appflow.mcp import snapshot

# 1. Import a baseline graph as a snapshot
base = snapshot.upload_snapshot(
    project_id="my-project",
    file_path="/tmp/my-project-graph.json",
    description="post-generation baseline",
)
print(base["snapshot_id"])

# 2. Propose edits
result = snapshot.apply_edits(
    project_id="my-project",
    snapshot_id=base["snapshot_id"],
    operations=[
        {"op": "ADD_CLASS", "packageName": "com.example", "className": "PaymentService"},
        {"op": "ADD_METHOD", "className": "PaymentService", "methodName": "processCharge"},
    ],
    author="my-agent-v1",
)

# 3. Read what changed
print(snapshot.get_change_list(
    project_id="my-project",
    snapshot_id=result["new_snapshot_id"],
))

# 4. Compare
print(snapshot.diff_snapshots(
    project_id="my-project",
    snapshot_a=base["snapshot_id"],
    snapshot_b=result["new_snapshot_id"],
))

# 5. Release the lock if the session is done
snapshot.release_lock(
    project_id="my-project",
    snapshot_id=result["new_snapshot_id"],
    owner="my-agent-v1",
)
```

Note the parallel structure: the change log attributes edits to the `author`, and `release_lock` requires the matching `owner`. Use the same string for both.

---

## 8. Validation checklist

Before trusting an agent's MCP session end-to-end:

- [ ] `appflow generate --format json` produced a graph with `schema_version: 1.3` (visible via `read_snapshot` or file inspection)
- [ ] The graph contains a `semantic` block (populated by `enrich-graph`)
- [ ] `symbol_search` returns at least one match for a known method name
- [ ] `callers_get` / `callees_get` return non-empty for a well-known method
- [ ] `filter_graph` returns a smaller graph than `read_snapshot` on the same project
- [ ] The license check-in line appears in the server's **stderr** at startup, not stdout
- [ ] `upload_snapshot` followed by `list_snapshots` shows the uploaded snapshot
- [ ] A deliberate call to a non-existent tool (`tools/call` with `name: "foo"`) returns JSON-RPC `error: -32601`
- [ ] A deliberate call with a bad argument returns a normal result with `isError: true`

---

## 9. Operational notes

### 9.1 Stdout is sacred

Never add debug `print()` calls to the MCP server code that write to stdout after `main()` returns from `enforce_license()`. The stdout stream is the JSON-RPC transport. Even a single stray line corrupts framing and the client disconnects. The existing `enforce_license()` call wraps its own output with the stdout-to-stderr redirection shown in §2; follow the same pattern for any new diagnostics.

### 9.2 Graph caching and `graph_hash`

The tools cache the graph by file path plus mtime. Every tool response includes `meta.graph_hash`. If you need to confirm which graph answered a query (e.g., after `rebuild_graph`), compare the hash across calls.

### 9.3 Snapshot storage layout

Snapshots live under `$POKAYOKE_DATA_DIR/snapshots/<project_id>/<snapshot_id>/`. The exact file names inside that directory are implementation details. `list_snapshots` is the authoritative listing.

### 9.4 Tool surface stability

Two things can change between releases without notice:

- Aliases may be added. Always call by canonical (underscore) name.
- Tool descriptions may be refined; argument names and semantics are stable.

If a tool is removed, `tools/list` is the source of truth — always re-fetch it when reconnecting, do not cache the tool list across upgrades.

### 9.5 Missing tools

If `current_project_id` appears in older docs but not in `tools/list`, that is expected — it is not registered in the server. Use `project_id` explicitly in every project-scoped call.

---

## 10. Next steps

- **Project setup** — see [PROJECT_ONBOARDING.md](PROJECT_ONBOARDING.md) for `appflow.yml`, telemetry configuration, and graph generation.
- **Binary distribution** — see [README.md](README.md) for license setup, artifact extraction, and wrapper invocation.
- **Proxy support** — see [PROXY_SUPPORT_ADDENDUM.md](docs/PROXY_SUPPORT_ADDENDUM.md) for `HTTPS_PROXY` / SOCKS5 configuration when `poka-yoke.app` is not directly reachable.

---

*Aligned to `appflow/appflow/mcp_server.py` as of build `ca03031-20261210T212910Z` (2026-12-11).*

---

## Change summary vs. the previous MCP_SERVER.md

For reviewers: this refresh corrected the following. Each item is a factual error in the prior document against the code you provided.

| Prior doc claim | Reality |
|---|---|
| Response envelope is `{"ok":…, "tool":…, "query":…, "data":…, "meta":…}` at the JSON-RPC level | That shape is the *inner* tool payload. The JSON-RPC response is `{"result":{"content":[{"type":"text","text":"<json>"}],"isError":false}}` (§3.3) |
| Tools errors are not described; implied single failure mode | There are **two** failure modes: JSON-RPC `error: -32601` for unknown tool, `result.isError: true` for tool exception (§3.3) |
| `symbol_search` optional args include `graph_path` | Schema has no `graph_path`; only `snapshot_id` and `kind` |
| `callers_get` / `callees_get` optional args include `graph_path` | Same — no `graph_path` |
| `references_find` / `types_hierarchy` / `path_trace` optional args include `graph_path` | Same — no `graph_path` |
| `filter_graph` optional list omits `selection_tree_selections` | Schema has it |
| `collect_recursive_call_plan` takes `entry_node_id` or `entry_file_path` | Also accepts `start_node_id` as an alias for entry |
| `current_project_id` is "described in server metadata" | It is in the internal `_tool_description` dict only; not in `tool_map`, not in `tools/list`, not callable. Effectively absent (§1) |
| Alias table implied aliases are for `tools/list` display | `tools/list` reports canonical underscore names only; aliases are call-time normalization only (§4) |
| `upload_snapshot.file_path` is a path | It is a **local file path on the MCP server host**. Clients on another machine cannot use it (§5.4) |
| License enforcement not mentioned | `main()` runs `enforce_license()` + `start_periodic_checkin()` before serving; redirects license diagnostics to stderr so JSON-RPC stdout stays clean (§2) |
| Protocol version not stated | `2024-11-05`, serverInfo `appflow / 1.0.0` (§3.2) |
| Total tool count not stated | 25 (§1) |
| Snapshot tools needed `project_id` but was noted as a caveat | Enforced by every snapshot schema's `required` array — not a caveat, a fact (§5.4) |