# AppFlow MCP Server — Agent Integration Guide

This document describes the MCP server as implemented in `appflow/appflow/mcp_server.py`. It is authoritative for the wire protocol, tool names, argument schemas, aliases, and error semantics.

Companion docs: [README.md](README.md), [PROJECT_ONBOARDING.md](PROJECT_ONBOARDING.md).

---

## 1. What the MCP server is

The AppFlow MCP server exposes graph queries, projections, snapshot editing, project onboarding, and Tempo telemetry over the Model Context Protocol. It is a **line-delimited JSON-RPC 2.0 server on stdio** — one request per line on stdin, one response per line on stdout. No HTTP, no SSE, no streaming.

Tools are grouped into seven functional areas:

| Area | Tools |
|---|---|
| **Graph queries** | `symbol_search`, `callers_get`, `callees_get`, `references_find`, `types_hierarchy`, `path_trace` |
| **Graph projection & inspection** | `filter_graph`, `highlight_neighborhood`, `collect_recursive_call_plan`, `inspect_item` |
| **Telemetry (direct Tempo)** | `find_telemetry`, `get_telemetry_detail`, `telemetry_meta` |
| **Project & config management** | `add_project`, `upload_graph`, `upload_config` |
| **Snapshots & edits** | `create_snapshot`, `list_snapshots`, `read_snapshot`, `get_snapshot_status`, `get_change_list`, `apply_edits`, `release_lock`, `diff_snapshots` |
| **Observability status** | `check_observability_stack` |
| **Device forwarding** | `update_adb_device_ids` |

**Total: 26 registered tools.**

Removed or unexposed tools (do not call): `current_project_id`, `upload_snapshot`, `rebuild_graph`, `start_observability_stack`, `stop_observability_stack`, `enrich_graph`.

---

## 2. Startup behavior — license enforcement

The server fail-closes on license. Before serving any request, `main()` runs:

```python
enforce_license()
start_periodic_checkin()
```

Diagnostics from `enforce_license()` are redirected from `stdout` to `stderr` so JSON-RPC framing is not corrupted:

-   **Check-in status appears on `stderr`**, not `stdout`.
-   A failed initial check-in exits the process before reading MCP traffic.
-   `start_periodic_checkin()` runs background re-checks and can send `SIGTERM` after consecutive misses, terminating long-lived sessions.

Inherit proxy settings (`HTTPS_PROXY`, `ALL_PROXY`, etc.) from the process environment before launching.

## 3\. Wire protocol

### 3.1 Framing

One JSON object per line, no headers or framing prefixes.

```json
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"symbol_search","arguments":{"project_id":"my-project","name_or_pattern":"processMove"}}}
```

### 3.2 Methods

| Method | Behavior |
| --- | --- |
| `initialize` | Returns `protocolVersion: "2024-11-05"`, `capabilities: {tools: {}}`, `serverInfo: {name: "appflow", version: "1.0.0"}` |
| `tools/list` | Returns sorted tool definitions (`name`, `description`, `inputSchema`) using canonical underscore names |
| `tools/call` | Dispatches via `alias_map` + `tool_map`; unknown methods return JSON-RPC error `-32601` |


### 3.3 Failure modes

1.  **Unknown tool (JSON-RPC error):** `{"jsonrpc":"2.0","id":3,"error":{"code":-32601,"message":"Unknown tool: ..."}}`
2.  **Tool exception (`isError: true`):** `result.isError` is `true` and `result.content[0].text` is JSON `{"ok": false, "error": "..."}`.
3.  **Tool-level rejection (`isError: false`, inner `ok: false`):** Always parse `content[0].text` and check both `result.isError` and the inner `ok` field.

## 4\. Tool name aliases

`tools/list` advertises canonical **underscore** names. `tools/call` normalizes dot-separated aliases via `alias_map`:

| Canonical name | Alias | Canonical name | Alias |
| --- | --- | --- | --- |
| `symbol_search` | `symbol.search` | `read_snapshot` | `read.snapshot` |
| `callers_get` | `callers.get` | `get_change_list` | `get.change_list` |
| `callees_get` | `callees.get` | `apply_edits` | `apply.edits` |
| `references_find` | `references.find` | `release_lock` | `release.lock` |
| `types_hierarchy` | `types.hierarchy` | `get_snapshot_status` | `get.snapshot_status` |
| `path_trace` | `path.trace` | `diff_snapshots` | `diff.snapshots` |
| `inspect_item` | `inspect.item` | `create_snapshot` | `create.snapshot` |
| `filter_graph` | `filter.graph` | `add_project` | `add.project` |
| `highlight_neighborhood` | `highlight.neighborhood` | `upload_graph` | `upload.graph` |
| `collect_recursive_call_plan` | `collect.recursive_call_plan` | `upload_config` | `upload.config` |
| `find_telemetry` | `find.telemetry` | `update_adb_device_ids` | `update.adb_device_ids` |
| `get_telemetry_detail` | `get.telemetry_detail` | `check_observability_stack` | `check.observability_stack` |
| `telemetry_meta` | `telemetry.meta` | `list_snapshots` | `list.snapshots` |

Agents should prefer canonical underscore names.

## 5\. Tool reference

### 5.1 Graph queries & traversal

-   `symbol_search`: Required `project_id`, `name_or_pattern`. Optional `snapshot_id`, `kind`.
-   `callers_get` / `callees_get`: Required `project_id`, `symbol_or_node`. Optional `snapshot_id`, `depth` (default `1`), `include_indirect` (default `false`).
-   `references_find`: Required `project_id`, `symbol`. Optional `snapshot_id`.
-   `types_hierarchy`: Required `project_id`, `type_symbol`. Optional `snapshot_id`, `direction` (`up` | `down` | `both`, default `both`), `max_depth` (default `3`).
-   `path_trace`: Required `project_id`, `source`, `target`. Optional `snapshot_id`, `relation` (default `CALLS`), `max_hops` (default `8`).

### 5.2 Projection, neighborhood & inspection

-   `filter_graph`: Required `project_id`. Optional `snapshot_id`, `level` (`method` | `class` | `file` | `package` | `fullgraph`), `lanes`, `phases`, `relations`, `selection_tree_selections`, `files`, `packages`, `show_external` (default `true`).
-   `highlight_neighborhood`: Required `project_id`, `node_ids`. Optional `snapshot_id`, `radius` (default `1`), `level`, `include_telemetry` (default `false`; primary graph only), `start_time`, `end_time`.
-   `collect_recursive_call_plan`: Required `project_id`. Optional `snapshot_id`, `start_node_id`, `entry_node_id`, `entry_file_path`, `max_depth`, `include_unresolved_calls`, `include_ambiguous_calls`, `include_inheritance`, `scope_filter`.
-   `inspect_item`: Required `project_id`, `item_id`. Optional `snapshot_id`, `include_telemetry` (default `false`; primary graph only), `start_time`, `end_time`.

### 5.3 Telemetry (Tempo)

-   `find_telemetry`: Required `project_id`. Optional `start_time`, `end_time`, `node_filter`, `type` (`journey` | `trace` | `all`, default `journey`).
-   `get_telemetry_detail`: Required `project_id` plus one of `journey_id` or `trace_id`. Optional `format` (`list` | `graph`, default `list`), `snapshot_id` (graph branch only).
-   `telemetry_meta`: Required `project_id`. Optional `start_time` (default `last_1h`), `end_time` (default `now`).

### 5.4 Project onboarding & storage

-   `add_project`: Required `project_id`, `root`. Registers in `POKAYOKE_CONFIG_FILE` and generates `appflow.yml`.
-   `upload_graph`: Required `project_id`, `content` (JSON string with `nodes` and `edges`). Requires an existing registered project.
-   `upload_config`: Required `project_id`, `content` (YAML string for `appflow.yml`).

### 5.5 Snapshots & edits

-   `create_snapshot`: Required `project_id`. Optional `name`.
-   `list_snapshots`: Required `project_id`.
-   `read_snapshot`: Required `project_id`, `snapshot_id`. Optional `materialize` (default `false`).
-   `get_snapshot_status` / `get_change_list`: Required `project_id`, `snapshot_id`.
-   `apply_edits`: Required `project_id`, `snapshot_id`, `operations`. Optional `author` (default `"agent"`), `ttl_seconds` (default `300`). Returns confirmation without a materialized graph payload; verify with `inspect_item` or `highlight_neighborhood`.
-   `release_lock`: Required `project_id`, `snapshot_id`. Optional `owner` (default `"agent"`).
-   `diff_snapshots`: Required `project_id`, `snapshot_a`, `snapshot_b` (each a snapshot ID or `"primary"`, not both `"primary"`).

### 5.6 Observability & ADB

-   `check_observability_stack`: No required arguments.
-   `update_adb_device_ids`: Required `project_id`. Optional `device_ids` (array of serial strings).

## 6\. Agent workflow & operational rules

1.  **Prefer primary graph for telemetry:** Pass `include_telemetry: true` only when `snapshot_id` is omitted.
2.  **Edit-then-verify loop:** Call `create_snapshot` → `apply_edits` → `diff_snapshots` / `get_change_list` → `inspect_item` or `highlight_neighborhood` → `release_lock` (if still held).
3.  **Never write to `stdout`:** Keep all diagnostics on `stderr` so JSON-RPC framing remains valid.
4.  **Re-read `tools/list` on reconnect:** Treat `tools/list` as authoritative after server upgrades.