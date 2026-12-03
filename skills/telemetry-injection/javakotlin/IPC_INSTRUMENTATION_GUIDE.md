# IPC Instrumentation Onboarding & Reference

## What this document covers

This is the operator's manual for the IPC instrumentation workflow. It assumes you are already familiar with:

- the code graph generator (`graph-generator.gradle.kts`) and the schema of `graph.json`,
- the strict journey instrumentation pass that threads `appflowJourneyId` and `appflowCallerNodeId` through ordinary method calls,
- the telemetry library (`AppFlowTelemetry`) and the downstream visualization system.

It does not repeat any of that. It describes the additional layer that threads the two identifiers **across IPC boundaries** — from a caller in one process to an endpoint in another — and the two scripts that support it.

---

## Part 1 — Concepts

### 1.1 Interprocess Communication (IPC)

**IPC** is the umbrella term for every mechanism by which processes, components, or threads exchange information: local IPC (pipes, Unix sockets, Binder, AIDL), network IPC (REST, gRPC, GraphQL, WebSocket, message brokers), framework-mediated IPC (Android broadcasts, Intents, ContentProviders), and remote procedure calls (gRPC, Java RMI). The acronym is used throughout this document whenever the whole set is meant.

### 1.2 The symmetry rule

The journey identifier must cross the IPC boundary from the caller’s process to the callee’s process. Two directions matter, and they are treated differently:

| Direction | Requirement |
|---|---|
| An **instrumented caller** must be met by an **instrumented endpoint**, or its journey terminates at the boundary with no successor. | **Mandatory.** A caller that reaches an endpoint not covered by any endpoint entry produces a `missing_callee_endpoint` deferred record. |
| An **instrumented endpoint** may be called by an **uninstrumented caller**. The caller passes nothing; the endpoint receives `null`; the endpoint mints a fresh `journey_id` and emits a `journeyStart = true` event. | **Optional.** This is enabled by `= null` defaults on the injected parameters, the same mechanism the strict journey instrumentation uses. The manifest reports the list of uninstrumented callers as a coverage signal, not a failure. |

### 1.3 Family, medium, transport

Every IPC mechanism is described by three attributes, kept separate on purpose:

- **Family** — the interaction pattern. REST, RPC, pub/sub, message queue, event streaming, streaming socket, remote method invocation, local IPC, shared memory.
- **Medium** — the wire or kernel mechanism. HTTP, gRPC, WebSocket, TCP, Binder, Unix socket, shared region, message broker.
- **Transport** — a named catalog entry in this tool. It pairs a family with a medium and supplies the selectors and rewrite strategy that identify the boundary in the code.

A project-specific implementation inherits its family from the mechanism it uses. The mesh broadcast in `BroadcastMessageHandler` is family `pubsub`, medium `mesh`. A WebSocket chat is family `streaming_socket`, medium `websocket`. This separation is what lets the tool ship a stable vocabulary while remaining extensible to transports it has never seen.

### 1.4 Two-script workflow

The workflow is deliberately split into two scripts so a human has a place to intervene.

```
graph.json
   │
   ▼
[ ipc-detect.py ]  ──►  ipc-detected.yaml       (candidate report)
                              │
                              │  ← human reviews, adds custom entries
                              ▼
                        ipc-config.yaml          (final config)
                              │
   graph.json  ──────────────►│
                              ▼
                     [ ipc-instrument.py ]  ──►  ipc-manifest.json
                                                      │
                                                      ▼
                                                (instrumentation rewriter)
```

- **`ipc-detect.py`** reads the graph and the catalog. It emits a candidate report listing every transport it can identify, along with the concrete node ids it matched, the signals it used, and a confidence score. It never edits code.
- **The human** reviews the report, promotes confirmed candidates into a config file, adds custom entries for hand-rolled transports the detector surfaced but could not classify, and adds excludes for candidates that are false positives.
- **`ipc-instrument.py`** reads the graph and the confirmed config. It computes the endpoint and caller closures, applies the symmetry rule, and emits a manifest of instrumentation targets and deferred records.

The separation exists because the detector will always produce both false positives (a `*Handler` class that is not a boundary) and false negatives (a hand-rolled transport with no library trace). A single script that both detects and instruments would either guess wrong and edit the wrong code, or refuse to act on anything and be useless. Two scripts give the human a decision point without adding a special case to the tool.

---

## Part 2 — The catalog

The catalog ships with the tool as `catalog/transports.yaml`. It is a list of named transports, each with a family, a medium, default selectors, and a rewrite strategy. A project config may reference catalog entries by name and override any field; it may also define custom entries using the identical schema.

### 2.1 What the catalog ships

The catalog covers the following families and media. Each row is one or more catalog entries; some families have a server entry and a client entry, some have publisher and subscriber entries.

**REST**

- `http_server` — JAX-RS, Spring MVC, Ktor routing, Ktor resources, Micronaut.
- `http_client` — Retrofit, OkHttp, Java 11 `HttpClient`, Ktor client, Apache HttpClient.

**RPC**

- `grpc_server` — Java and Kotlin gRPC service implementations (`*ImplBase`, `@GrpcService`).
- `grpc_client` — gRPC stubs.
- `thrift_server`, `thrift_client` — Apache Thrift.
- `jsonrpc_server`, `jsonrpc_client` — JSON-RPC.
- `soap_server`, `soap_client` — JAX-WS, Apache CXF.

**Pub/Sub**

- `pubsub_publisher` — the send side of any publish/subscribe medium. Recognizes calls to `publish`, `send`, `dispatch`, `emit`, `sendBroadcast`, `sendOrderedBroadcast`, `sendMulticast`.
- `pubsub_subscriber` — the receive side. Recognizes supertypes and annotations of `MqttCallback`, `Consumer` (RabbitMQ), `MessageListener` (JMS), `BroadcastReceiver` (Android), `@Subscribe` (EventBus, Guava).
- `mqtt_publisher`, `mqtt_subscriber` — Eclipse Paho, HiveMQ.
- `rabbitmq_publisher`, `rabbitmq_consumer` — AMQP 0-9-1 via RabbitMQ Java client, Spring AMQP.
- `jms_producer`, `jms_consumer` — JMS 1.1/2.0.
- `nats_publisher`, `nats_subscriber` — NATS Java client.
- `redis_pubsub_publisher`, `redis_pubsub_subscriber` — Jedis, Lettuce.

**Message Queue (point-to-point)**

- `jms_queue_sender`, `jms_queue_receiver`.
- `sqs_sender`, `sqs_receiver` — AWS SDK v2.
- `amqp_direct_sender`, `amqp_direct_receiver`.

**Event Streaming**

- `kafka_producer`, `kafka_consumer` — Kafka clients, Spring Kafka.
- `pulsar_producer`, `pulsar_consumer` — Apache Pulsar.
- `kinesis_producer`, `kinesis_consumer` — AWS Kinesis.

**Streaming Socket**

- `websocket_server` — JSR 356 (`@ServerEndpoint`, `Endpoint`), Spring `WebSocketHandler`, Vert.x `WebSocketBase`.
- `websocket_client` — Tyrus client, OkHttp WebSocket, Ktor client WebSocket.
- `tcp_socket_server`, `tcp_socket_client` — raw `ServerSocket`, `Socket`.
- `unix_socket_server`, `unix_socket_client` — `AF_UNIX` via Java NIO `UnixDomainSocketAddress`.
- `rsocket_requester`, `rsocket_responder`.

**Remote Method Invocation**

- `java_rmi_client`, `java_rmi_server` — `java.rmi.*`.
- `corba_client`, `corba_server` — CORBA.

**Local IPC**

- `aidl_server`, `aidl_client` — Android AIDL.
- `binder_service`, `binder_client` — raw Android Binder.
- `dbus_service`, `dbus_client` — D-Bus via `dbus-java`.
- `content_provider` — Android `ContentProvider`.

**Shared Memory**

- `shared_memory_reader`, `shared_memory_writer` — `FileChannel.map`, `MappedByteBuffer`.

**Remote Execution**

- `webview_bridge` — Android WebView `@JavascriptInterface`.
- `wasm_host` — WASM runtime hosts.

Each catalog entry is a YAML block with the same shape; the full definitions are in `catalog/transports.yaml`. The list above is the coverage summary; if a project uses a mechanism in this list, the detector will find it and the instrumentation will handle it without any project-specific config.

### 2.2 Catalog entry shape

Every catalog entry has this shape. Custom entries use the same shape.

```yaml
http_server:
  source: catalog
  family: rest
  medium: http
  description: "HTTP endpoint on the server side."
  selectors:
    annotations: [GET, POST, PUT, DELETE, PATCH,
                  Path, RequestMapping, GetMapping,
                  PostMapping, PutMapping, DeleteMapping]
    supertypes:  ["javax.ws.rs.core.Application"]
  strategy: signature_params
  declaration_defaults: true
  interface_defaults: true
  instrument_call_sites: false
  params:
    journey_id: appflowJourneyId
    caller_node_id: appflowCallerNodeId
```

Fields at the entry level:

| Field | Meaning |
|---|---|
| `source` | `catalog` or `custom`. Metadata; the resolver does not branch on it. |
| `inherits` | Optional. Names another entry (catalog or custom). Unstated fields are inherited. |
| `family` | Interaction pattern. |
| `medium` | Wire or kernel mechanism. |
| `description` | Human-readable. |
| `selectors` | The graph predicates that identify the boundary. See Part 4. |
| `strategy` | `signature_params` or `call_site_wrap`. |
| `declaration_defaults` | Whether concrete declarations carry `= null` defaults. |
| `interface_defaults` | Whether interface declarations carry the same defaults. |
| `instrument_call_sites` | Whether the call site itself is instrumented. |
| `wrapper_fqn` | Required when `strategy: call_site_wrap`. |
| `params` | The names of the injected parameters. |

---

## Part 3 — Onboarding walkthrough

This section walks a new user through their first IPC instrumentation pass on a real project.

### Step 1 — Generate the graph

```bash
./gradlew generateGraph
```

Produces `build/reports/graph/graph.json`. Confirm it is well-formed:

```bash
jq -r '.meta.schema_version, (.meta.resolved_nodes|tostring)' build/reports/graph/graph.json
```

### Step 2 — Run the detector

```bash
telemetry-inject-detect \
  --graph build/reports/graph/graph.json \
  --catalog catalog/transports.yaml \
  --out ipc-detected.yaml
```

The detector emits a report with three sections.

```yaml
# ipc-detected.yaml

# Transports the detector recognized by library marker.
detected:
  - transport: http_server
    family: rest
    medium: http
    confidence: 0.98
    signals:
      - "annotation @GET on 9 methods"
      - "annotation @POST on 5 methods"
      - "annotation @Path on 3 methods"
    matched_nodes:
      - "org.torproject.android.ui.v3onionservice.OnionServiceStatusController.getStatus.a8b4c9d1"
      - "org.torproject.android.ui.v3onionservice.OnionServiceStatusController.postStatus.f2c4e5a7"
      # ...
    suggested_entry:
      use: http_server
      match:
        parent_class_prefixes:
          - "org.torproject.android.ui.v3onionservice."

  - transport: aidl_server
    family: local_ipc
    medium: binder
    confidence: 0.99
    signals:
      - "supertype IMeshrabiyaService.Stub on 12 methods"
    matched_nodes:
      - "com.ustadmobile.meshrabiya.api.IMeshrabiyaService.Stub.getNodeInfo.9a3f72b1"
      # ...
    suggested_entry:
      use: aidl_server
      match:
        parent_class_prefixes:
          - "com.ustadmobile.meshrabiya."

# Candidates with no library trace.  Human review required.
candidates:
  - class: "com.ustadmobile.meshrabiya.vnet.broadcast.BroadcastMessageHandler"
    hints:
      - "class suffix *Handler"
      - "methods matching /^(send|receive|dispatch|publish)/ on 4 methods"
      - "receiver type VirtualNode (project-local, not in catalog)"
      - "18 methods total; 4 match the IPC verb pattern"
    suggested_boundary:
      send: "com.ustadmobile.meshrabiya.vnet.broadcast.BroadcastMessageHandler.sendBroadcast"
      receive: "com.ustadmobile.meshrabiya.vnet.broadcast.BroadcastMessageHandler.onReceiveBroadcastPacket"

# Transports in the catalog with no signals on this project.
silent:
  - grpc_server
  - grpc_client
  - websocket_server
  - websocket_client
  - kafka_producer
  # ...

# Summary
summary:
  detected_transports: 2
  candidate_classes: 1
  silent_catalog_entries: 22
  catalog_entries_total: 46
```

Read the report carefully.

### Step 3 — Review and confirm

Open `ipc-detected.yaml`. For each entry in `detected`, decide whether to accept the suggestion, narrow it, or exclude it.

- The `http_server` entry matched every Retrofit-annotated method in the `v3onionservice` package. Accept it, but add an `exclude` for the controller lifecycle methods.

For each entry in `candidates`, decide whether the class is a genuine IPC boundary.

- `BroadcastMessageHandler` is a boundary — the mesh broadcast. It gets a custom entry.
- A `NotificationHandler` that only formats notification text is not a boundary — it is ignored.

Build the final config file by copying `suggested_entry` blocks into the project's `ipc:` section and editing.

### Step 4 — Write the final config

```yaml
# telemetry-injection.yaml  (the ipc: section)

ipc:
  use:
    - name: onion-service-endpoints
      use: http_server
      match:
        parent_class_prefixes:
          - "org.torproject.android.ui.v3onionservice."
      exclude:
        names: [onCreate, onDestroy, getView, onViewCreated]

    - name: onion-service-callers
      use: http_client
      match:
        calls_endpoints_of:
          - onion-service-endpoints

    - name: meshrabiya-aidl-endpoints
      use: aidl_server
      match:
        parent_class_prefixes:
          - "com.ustadmobile.meshrabiya."

    - name: meshrabiya-aidl-callers
      use: aidl_client
      match:
        calls_endpoints_of:
          - meshrabiya-aidl-endpoints
      match_any:
        - has_external_calls_to:
            target_fqn_prefixes:
              - "com.ustadmobile.meshrabiya.api.IMeshrabiyaService"

  custom:
    - name: meshrabiya-broadcast
      source: custom
      family: pubsub
      medium: mesh
      description: "Meshrabiya hand-rolled broadcast over the mesh socket."
      strategy: signature_params
      declaration_defaults: true
      interface_defaults: false
      instrument_call_sites: false
      boundary:
        sender:
          fqn: "com.ustadmobile.meshrabiya.vnet.broadcast.BroadcastMessageHandler.sendBroadcast"
        receiver:
          fqn: "com.ustadmobile.meshrabiya.vnet.broadcast.BroadcastMessageHandler.onReceiveBroadcastPacket"
      # The pubsub family's default selectors do not apply here because
      # the boundary methods are stated by FQN.  But the family still
      # informs the strategy and the parameter policy.

  origins:
    - name: android-lifecycle
      match:
        parent_class_prefixes:
          - "android.app.Service"
          - "android.app.Activity"
          - "android.content.BroadcastReceiver"
          - "android.app.Application"
        names:
          - onCreate
          - onStartCommand
          - onResume
          - onNewIntent
          - onReceive
```

### Step 5 — Run the instrumentation planner

```bash
telemetry-inject-plan \
  --graph build/reports/graph/graph.json \
  --config telemetry-injection.yaml \
  --out ipc-manifest.json
```

The manifest has four sections.

```json
{
  "run": {
    "graph_generated_at": 1760000000000,
    "schema_version": "1.1-call-sites"
  },
  "certain": {
    "nodes": [
      {
        "id": "org.torproject.android.ui.v3onionservice.OnionServiceStatusController.getStatus.a8b4c9d1",
        "file": "/path/to/OnionServiceStatusController.java",
        "entry": "onion-service-endpoints",
        "source": "catalog",
        "family": "rest",
        "medium": "http",
        "intent": "add_param",
        "param": {"name": "appflowJourneyId", "type": "String", "default": "null"}
      }
    ],
    "origins": [
      {
        "id": "org.torproject.android.service.OrbotService.onCreate.e3b0c442",
        "entry": "android-lifecycle",
        "intent": "materialize_journey_id",
        "source": "context_provider"
      }
    ]
  },
  "uninstrumented_callers": [
    {
      "endpoint": "org.torproject.android.ui.v3onionservice.OnionServiceStatusController.getStatus.a8b4c9d1",
      "caller": "org.torproject.android.ui.v3onionservice.V3OnionServiceController.refreshStatus.7c31d2e0",
      "reason": "not_in_caller_entry"
    }
  ],
  "deferred": [
    {
      "entry": "meshrabiya-broadcast",
      "node": "com.ustadmobile.meshrabiya.vnet.VirtualNode.dispatchBroadcastPacket.d4a1c5b9",
      "reason": "no_origin_path",
      "detail": "receiver boundary has no covered caller and no origin match"
    }
  ],
  "meta": {
    "total_targets": 34,
    "certain_count": 31,
    "uninstrumented_caller_count": 12,
    "deferred_count": 1
  }
}
```

### Step 6 — Resolve the deferred list

Open `ipc-manifest.json` and read `deferred[]`. Each record names an entry, a node, a reason code, and a human-readable detail. Resolve each one before applying the manifest.

| Reason | Resolution |
|---|---|
| `no_origin_path` | A method on a closure has no covered caller and no origin match. Either add a `match` clause to an origin entry so it matches, or accept the method as a non-instrumentable boundary by adding it to an `exclude` block with a comment. |
| `missing_callee_endpoint` | A caller reaches an endpoint not covered by an endpoint entry. Either add an endpoint entry or exclude the caller. |
| `unknown_call_kind` | A CALLS edge on the closure has `call_kind: "unknown"`. Resolve the call manually. |
| `unresolved_hop` | An `unresolved_calls` record names a callee on the closure. Resolve the call manually. |
| `ambiguous_hop` | An `ambiguous_calls` record on the closure. Pick one candidate. |
| `external_impl` | An `IMPLEMENTS` target is not in `nodes`. The interface has an implementation outside the source tree; the boundary cannot be threaded beyond it. |

After edits, re-run `telemetry-inject-plan`. Iterate until `deferred[]` is empty. A manifest with a non-empty `deferred` list is not safe to apply.

### Step 7 — Apply

```bash
telemetry-inject-apply \
  --graph build/reports/graph/graph.json \
  --manifest ipc-manifest.json \
  --rewriter ./instrumentation-rewriter
```

The rewriter consumes the manifest and edits the source. It is idempotent: running twice produces the same output.

### Step 8 — Verify

Regenerate the graph and confirm the changes took effect.

```bash
./gradlew generateGraph

# Endpoint methods now carry the injected params
jq '[.nodes[] | select(.popup.annotations._injected == "true")] | length' \
  build/reports/graph/graph.json

# Every endpoint has at least one caller
jq '[.edges[] | select(.type == "CALLS")
             | select(.target as $t | $endpoints | index($t))]
     | length' build/reports/graph/graph.json

# The previously empty deferred list is now empty
jq '.deferred | length' ipc-manifest.json
```

The `verify-graph.jq` checks described in the earlier sessions should still pass. Any new failure indicates the rewriter produced a state the graph invariant does not accept.

---

## Part 4 — Selector vocabulary

Every entry has a `match:` block. Fields are AND‑ed. A list-valued field is OR‑ed within itself. An optional `match_any:` list adds an OR across blocks. An optional `exclude:` block names fields to remove from the result.

| Field | Graph field matched | Semantics |
|---|---|---|
| `fqn_prefixes` | `.id` | `startswith` any |
| `fqn` | `.id` | exact |
| `names` | `.label` | exact any |
| `parent_class_prefixes` | `.parent_class` | `startswith` any |
| `parent_class` | `.parent_class` | exact |
| `modules` | `.module` | exact any |
| `language` | `.language` | exact any |
| `path_globs` | `.popup.source_file` | `fnmatch` any |
| `annotations` | keys of `.popup.annotations` | present any |
| `supertypes` | any `INHERITS`/`IMPLEMENTS` target | matches any |
| `has_calls_to` | any `CALLS` target | matches sub‑selector |
| `has_external_calls_to` | any `EXTERNAL_CALLS` record | matches sub‑selector |
| `calls_endpoints_of` | any `CALLS`/`EXTERNAL_CALLS` target | is a member of a named entry set |

Sub‑selectors for `has_calls_to` and `has_external_calls_to` use the same vocabulary minus the cross‑references, plus:

| Sub‑selector field | Meaning |
|---|---|
| `method_names` | exact any on callee short name |
| `target_fqn_prefixes` | `startswith` any on target FQN |
| `receiver_text_globs` | `fnmatch` any on `external_edges[].receiver_text` |

---

## Part 5 — Strategy vocabulary

### `signature_params`

The planner edits the method declaration to add the two parameters. Any caller that reaches the method through a covered path is likewise edited to pass them. Callers that are not covered pass nothing; the injected `= null` default is what lets the code compile and the endpoint start a new journey.

Use this for endpoint declarations (the receiving side of a boundary) and for interface declarations whose implementors must change together. AIDL, gRPC, and Android `Service` bindings all require this strategy, because the interface declaration and every implementor must agree on the method signature.

### `call_site_wrap`

The planner wraps the call expression in a helper function. The endpoint declaration is not edited. The wrapper function is project-supplied; the config names it via `wrapper_fqn`.

Use this for callers (the sending side of a boundary) when the endpoint is outside the project or when a framework interceptor already handles the receiving side. HTTP client calls, message broker produces, and broadcast sends are the common cases.

---

## Part 6 — Custom entries, in full

A custom entry is a catalog entry in everything but where it lives. Every field a catalog entry uses, a custom entry may use. Every field a custom entry uses, the catalog may use. The two are the same schema.

### 6.1 A hand-rolled transport

When the detector surfaces a `custom` candidate and the human confirms it, the custom entry states the boundary methods by FQN and states the family so the tool knows which strategy to apply.

```yaml
custom:
  - name: meshrabiya-broadcast
    source: custom
    family: pubsub
    medium: mesh
    description: "Meshrabiya hand-rolled broadcast over the mesh socket."
    strategy: signature_params
    declaration_defaults: true
    interface_defaults: false
    instrument_call_sites: false
    boundary:
      sender:
        fqn: "com.ustadmobile.meshrabiya.vnet.broadcast.BroadcastMessageHandler.sendBroadcast"
      receiver:
        fqn: "com.ustadmobile.meshrabiya.vnet.broadcast.BroadcastMessageHandler.onReceiveBroadcastPacket"
```

The `boundary:` block is a convenience for transports whose two sides are single methods rather than sets. It is equivalent to two entries with `match: { fqn: [...] }` and the appropriate roles. The abbreviated form is what a user writes when they know the boundary exactly; the expanded form is what the detector emits when it does not.

### 6.2 A not-yet-integrated transport

When a project uses a transport the catalog has not yet shipped — a new NATS client, or an internal RPC framework — the custom entry states the same selectors a catalog entry would have used.

```yaml
custom:
  - name: my-co-nats-publisher
    source: custom
    family: pubsub
    medium: nats
    description: "Project-local NATS publisher."
    selectors:
      has_external_calls_to:
        target_fqn_prefixes:
          - "io.nats.client.Connection.publish"
          - "io.nats.client.Connection.publishAsync"
    strategy: call_site_wrap
    wrapper_fqn: "com.example.telemetry.Telemetry.wrapNatsPublish"

  - name: my-co-nats-subscriber
    source: custom
    family: pubsub
    medium: nats
    selectors:
      supertypes:
        - "io.nats.client.MessageHandler"
      annotations:
        - NatsListener
    strategy: signature_params
    declaration_defaults: true
```

Everything that a shipped NATS entry would provide is provided here. If the tool later ships a NATS entry, the project replaces these two blocks with `use: nats_publisher` and `use: nats_subscriber` and removes the custom entries. The runtime behavior does not change.

### 6.3 Refinement via inheritance

When the catalog ships an entry that nearly fits but a project needs to scope it, the custom entry inherits from the catalog and overrides only the fields it changes.

```yaml
use:
  - name: onion-service-endpoints
    inherits: http_server
    match:
      parent_class_prefixes:
        - "org.torproject.android.ui.v3onionservice."
    exclude:
      names: [onCreate, onDestroy, getView, onViewCreated]
```

`inherits: http_server` brings in the catalog entry's annotations list, its strategy, and its parameter policy. The project entry restates only `match` and `exclude`. Fields not restated are inherited. This is the mechanism that keeps project configs short: a project that uses ten catalog transports has a config with ten short entries, not ten full definitions.

### 6.4 Field precedence

When an entry uses `inherits`, fields are resolved in this order:

1. The entry's own fields.
2. The inherited entry's fields.
3. The family default (if the entry or its ancestor names a family but does not state a strategy).

`selectors` blocks are merged field‑by‑field, not replaced wholesale. If the parent has `annotations: [GET, POST]` and the child has `annotations: [GET]`, the child's list replaces the parent's, because a list is an atomic value in this context. If the child wants to add to the parent's list, it restates both.

---

## Part 7 — Detection heuristics

`ipc-detect.py` uses three categories of signal, in decreasing order of confidence.

**Library markers.** The strongest signal. The graph's `imports` field on each node records every import the source file declared. The detector matches the imported FQNs against a table of known library prefixes. When the source imports `retrofit2.Retrofit`, the file uses Retrofit. When it imports `io.grpc.stub.AbstractStub`, the file uses gRPC. The detector also scans `external_edges[].target_fqn` for the same prefixes and matches the called methods against known call signatures.

**Framework supertypes and annotations.** Every class that extends `android.content.BroadcastReceiver` is a broadcast receiver. Every method annotated `@GET`, `@POST`, or `@Path` is an HTTP endpoint. The detector scans `supertypes` and `popup.annotations` against a table of framework markers.

**Naming conventions.** The weakest signal. Used only for candidate reporting, never for automatic application. A class named `*Handler`, `*Service`, `*Client`, `*Endpoint`, `*Receiver`, or `*Controller` whose methods use `send*`, `receive*`, `publish*`, `subscribe*`, or `dispatch*` verbs is reported as a candidate. A human decides.

The detector never edits code and never emits a config. It writes a report. The user reads the report, promotes the entries they agree with, and ignores the rest.

### 7.1 Confidence scores

Each detected entry carries a confidence value between 0.0 and 1.0.

| Score | Meaning |
|---|---|
| 0.95 – 1.00 | Library marker present and matched against a framework supertype or annotation. Very likely correct. |
| 0.80 – 0.95 | Library marker present, no framework marker. Likely correct. |
| 0.60 – 0.80 | Framework marker present, no library. Correct more often than not but worth reviewing. |
| 0.40 – 0.60 | Two weak signals. Review carefully. |
| 0.00 – 0.40 | Single weak signal. Reported only when the user sets `--min-confidence 0.4` or lower. |

The default `--min-confidence` is 0.6. Users who want more sensitivity set it lower; users who want less noise set it higher.

### 7.2 Rejecting detections

A detected entry that is a false positive is silenced by adding an `ignore` clause to the project config.

```yaml
ipc:
  ignore:
    - transport: pubsub_publisher
      reason: "Project uses a custom event bus that matches the verb pattern but is not IPC."
```

The ignore list does not affect instrumentation; it only suppresses the detection report's entry. The next run of the detector will not print it.

---

## Part 8 — Reference: catalog coverage summary

The catalog ships entries for the following transports. Each entry is a full definition in `catalog/transports.yaml`; the summary below lists the family and medium for each so a reader can see at a glance what is covered.

| Transport name | Family | Medium |
|---|---|---|
| `http_server` | rest | http |
| `http_client` | rest | http |
| `grpc_server` | rpc | grpc |
| `grpc_client` | rpc | grpc |
| `thrift_server` | rpc | thrift |
| `thrift_client` | rpc | thrift |
| `jsonrpc_server` | rpc | jsonrpc |
| `jsonrpc_client` | rpc | jsonrpc |
| `soap_server` | rpc | soap |
| `soap_client` | rpc | soap |
| `pubsub_publisher` | pubsub | generic |
| `pubsub_subscriber` | pubsub | generic |
| `mqtt_publisher` | pubsub | mqtt |
| `mqtt_subscriber` | pubsub | mqtt |
| `rabbitmq_publisher` | pubsub | amqp |
| `rabbitmq_consumer` | pubsub | amqp |
| `jms_producer` | pubsub | jms |
| `jms_consumer` | pubsub | jms |
| `nats_publisher` | pubsub | nats |
| `nats_subscriber` | pubsub | nats |
| `redis_pubsub_publisher` | pubsub | redis |
| `redis_pubsub_subscriber` | pubsub | redis |
| `jms_queue_sender` | message_queue | jms |
| `jms_queue_receiver` | message_queue | jms |
| `sqs_sender` | message_queue | sqs |
| `sqs_receiver` | message_queue | sqs |
| `amqp_direct_sender` | message_queue | amqp |
| `amqp_direct_receiver` | message_queue | amqp |
| `kafka_producer` | event_streaming | kafka |
| `kafka_consumer` | event_streaming | kafka |
| `pulsar_producer` | event_streaming | pulsar |
| `pulsar_consumer` | event_streaming | pulsar |
| `kinesis_producer` | event_streaming | kinesis |
| `kinesis_consumer` | event_streaming | kinesis |
| `websocket_server` | streaming_socket | websocket |
| `websocket_client` | streaming_socket | websocket |
| `tcp_socket_server` | streaming_socket | tcp |
| `tcp_socket_client` | streaming_socket | tcp |
| `unix_socket_server` | streaming_socket | unix |
| `unix_socket_client` | streaming_socket | unix |
| `rsocket_requester` | streaming_socket | rsocket |
| `rsocket_responder` | streaming_socket | rsocket |
| `java_rmi_client` | remote_method_invocation | rmi |
| `java_rmi_server` | remote_method_invocation | rmi |
| `corba_client` | remote_method_invocation | corba |
| `corba_server` | remote_method_invocation | corba |
| `aidl_server` | local_ipc | binder |
| `aidl_client` | local_ipc | binder |
| `binder_service` | local_ipc | binder |
| `binder_client` | local_ipc | binder |
| `dbus_service` | local_ipc | dbus |
| `dbus_client` | local_ipc | dbus |
| `content_provider` | local_ipc | content_provider |
| `shared_memory_reader` | shared_memory | mmap |
| `shared_memory_writer` | shared_memory | mmap |
| `webview_bridge` | remote_execution | webview |
| `wasm_host` | remote_execution | wasm |

The list is bounded but not closed. New entries ship as projects contribute them. A project that uses a transport not in this list writes a custom entry, and if the entry proves useful it can be proposed for inclusion in the catalog.

---

## Part 9 — Troubleshooting

### The detector reports zero transports

The project uses only hand-rolled transports, or the graph is missing the fields the detector reads. Verify:

```bash
jq '[.nodes[] | select(.imports | length > 0)] | length' build/reports/graph/graph.json
jq '[.external_edges[] | select(.target_fqn != "")] | length' build/reports/graph/graph.json
```

If either count is zero, the graph generator did not populate the fields the detector needs. Fix the generator first.

### The detector reports a transport but the plan says `missing_callee_endpoint`

The caller entry matched a method that reaches an endpoint not covered by any endpoint entry. Add an endpoint entry or add an `exclude` block to the caller entry with a comment explaining why the caller’s telemetry has no successor.

### The plan says `no_origin_path` for a method that looks like an origin

The method is not matched by any origin entry. Add a `match` clause to an origin entry that covers it, or add the method to an `exclude` block on the transport that reached it.

### The plan succeeds but the build fails after applying

The rewriter produced a state the compiler does not accept. Common causes:

- An override that was not covered by the OVERRIDES closure. Verify the interface declaration was edited in the same pass.
- A call site that the graph did not have a CALLS edge for. Check the graph’s `unresolved_calls` list for the caller.
- A SAM conversion. The `interfaces.sam_label_fallback` setting in the strict journey config should have caught this, but a single-member interface added after the last run may need a re-run of the strict journey pass first.

### The build succeeds but the trace shows a broken journey

Run the visualization tool on the telemetry output. Look for events with `journeyStart = true` that should have continued a caller’s journey. Each such event is a boundary where the sender side is instrumented but the receiver side was not, or vice versa. Check the `uninstrumented_callers` list in the manifest — those are the methods whose uninstrumented calls produced the fresh journey starts.

---

## Revision history

| Version | Date | Change |
|---|---|---|
| 1.0 | 2026‑10‑09 | Initial onboarding and reference document. Defines the two‑script workflow, the family/medium/transport vocabulary, the shipped catalog, and the custom‑entry model. |
| 1.1 | 2026‑10‑09 | Corrected the symmetry rule to make the caller → endpoint direction mandatory and the endpoint ← caller direction optional via `= null` defaults. Added custom‑entry equality with catalog entries and the `source` and `inherits` fields. |