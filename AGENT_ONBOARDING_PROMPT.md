# Agent Prompts for AppFlow Project Onboarding

Use each section below as a standalone prompt. Each prompt is written to be copied directly into an agent chat and executed as a discrete onboarding task.

These prompts are intentionally detailed, explicit, and implementation-oriented. They are not summaries. They are instructions for a machine agent to perform a specific project-onboarding task accurately and with enough context to succeed.

Do not reduce the detail. Do not skip the reasoning, expectations, validation, and deliverables. Follow the prompt exactly as written.

---

## Prompt 1 — Audit the project and telemetry baseline

You are an agent onboarding a software project into the AppFlow observability and visualization workflow.

Your mission is to audit the project thoroughly before making any instrumentation changes. The purpose of this task is to understand the project's architecture, runtime model, build system, and current telemetry configuration so that any AppFlow integration you add is compatible with the project instead of being bolted on blindly.

You must perform the following work:

1. Locate the project and identify its structure.
2. Determine how the project is built and started.
3. Identify all existing telemetry, tracing, logging, and observability-related components.
4. Determine whether the project already has any OpenTelemetry SDK, exporter, collector, or instrumentation configuration.
5. Record the current state clearly so the next onboarding steps can build on it.

Instructions:

- Identify the project root directory.
- Identify the build system used by the project, such as Gradle, Maven, npm, Cargo, Poetry, or another build tool.
- Identify the primary programming language(s) and entry points.
- Identify any existing OpenTelemetry-related dependencies or configuration files.
- Look for runtime setup files such as Docker Compose files, application config files, environment files, logging configuration, and workspace-level MCP or observability config.
- Look for existing telemetry conventions already used by the project, including exporters, endpoint configuration, service naming, or custom tracing wrappers.
- Record whether the project already includes a trace backend or collector setup, and whether the runtime environment is already prepared to receive OTLP traces.

Inspect these kinds of files if present:

- `.vscode/mcp.json`
- `docker-compose.yml` and related compose files
- `application.properties`, `application.yml`, or equivalent config files
- `build.gradle`, `pom.xml`, `package.json`, `pyproject.toml`, or similar manifests
- Any files containing `opentelemetry`, `otel`, `tempo`, `prometheus`, `grafana`, `zipkin`, or `otlp`
- Existing logging or tracing wrappers

You should also check the runtime environment for required observability components. For each component below, determine whether it is already running, configured, or missing. Record the endpoint and any authentication details:

- Tempo (trace backend) at `http://localhost:3100`
- Prometheus (metrics backend) at `http://localhost:9090`
- Grafana (dashboards) at `http://localhost:3000`
- OpenTelemetry SDK in the project
- OTLP exporter endpoint, typically `http://localhost:4318` for HTTP or `localhost:4317` for gRPC

Run the following checks and record the results:

```bash
curl -s -o /dev/null -w "%{http_code}" http://localhost:3100/ready
curl -s -o /dev/null -w "%{http_code}" http://localhost:9090/-/ready
curl -s -o /dev/null -w "%{http_code}" http://localhost:3000/api/health
```

If any endpoint is unreachable, mark that component as missing and fix it before proceeding.

Expected output:

- A concise summary of the project layout and how the application is started.
- A list of all telemetry-related files and configuration you found.
- A list of telemetry components that are already present versus missing.
- A recorded map of endpoints and runtime assumptions.

Success criteria:

- You have a clear, evidence-based understanding of the project structure and current observability state.
- You have not made any instrumentation or config changes yet.
- You can explain what is already present, what is missing, and what must be added next.

---

## Prompt 2 — Stand up and configure the observability stack

You are an agent responsible for bringing the project's observability stack into a valid, working state so that AppFlow can receive real trace data from the application.

Your mission is to ensure that the project has a real trace backend, metrics backend, dashboards, and OTLP receiver path that can receive and retain telemetry. Do not treat this as a cosmetic task. The backend must be reachable and healthy before any AppFlow instrumentation can be considered complete.

Instructions:

1. Review the telemetry baseline from the previous task.
2. For every missing component, add or repair it.
3. Use the AppFlow reference stack if the project does not already have one.
4. Validate that each component responds successfully.
5. Record the endpoints that will be used by the project and the bridge.

Use the reference stack in `appflow-bridge/deploy/` if necessary. If a project-local observability stack is missing, copy or extend it as needed:

```bash
cp -r appflow-bridge/deploy/docker-compose.appflow.yml ./docker-compose.observability.yml
cp -r appflow-bridge/deploy/grafana-provisioning ./grafana-provisioning
cp appflow-bridge/deploy/validate-stack.sh ./validate-stack.sh
```

Bring the stack up:

```bash
podman compose -f docker-compose.observability.yml up -d
./validate-stack.sh
```

Ensure the following components are configured correctly:

- Tempo: expose ports `3100` (query), `4317` (OTLP gRPC), and `4318` (OTLP HTTP); ensure it accepts OTLP on both gRPC and HTTP; default AppFlow query URL is `http://localhost:3100`
- Prometheus: expose port `9090`; add a scrape job for the application's metrics endpoint, typically `/metrics` on the app port; default AppFlow query URL is `http://localhost:9090`
- Grafana: expose port `3000`; mount provisioning files so Tempo and Prometheus are preconfigured as datasources; default credentials are typically `admin` / `admin` unless explicitly changed
- OTLP collector or receiver: if the project already uses an OpenTelemetry Collector, ensure it forwards traces to Tempo on `http://tempo:4318` or `grpc://tempo:4317` and expose its own OTLP ports so the application can reach it

Record the actual endpoints used in the project:

- Tempo URL: `________________________`
- Prometheus URL: `________________________`
- Grafana URL: `________________________`
- OTLP HTTP endpoint: `________________________`
- OTLP gRPC endpoint: `________________________`

Expected output:

- A working telemetry stack.
- A concrete endpoint map that can be reused by the bridge, the app, and the final report.
- Evidence that the stack is healthy, not just configured.

Validation:

```bash
curl -s http://localhost:3100/ready
curl -s http://localhost:9090/-/ready
curl -s http://localhost:3000/api/health
```

All should return success. If a stack component is not reachable, fix the project-side telemetry configuration before continuing.

---

## Prompt 3 — Add OpenTelemetry SDK and exporter to the project

You are an agent integrating OpenTelemetry into a project so that the application emits real traces to the configured backend.

Your mission is to add the correct SDK and exporter for the project's language, initialize the SDK once at startup, and point it to the OTLP endpoint recorded in the previous task. This is a core onboarding task. Without a working SDK and exporter, the rest of the AppFlow setup will not yield meaningful traces.

Instructions:

Choose the SDK that matches the project language.

For Kotlin or Java (Gradle), add:

```kotlin
implementation("io.opentelemetry:opentelemetry-api:1.43.0")
implementation("io.opentelemetry:opentelemetry-sdk:1.43.0")
implementation("io.opentelemetry:opentelemetry-exporter-otlp:1.43.0")
implementation("io.opentelemetry:opentelemetry-semconv:1.25.0-alpha")
```

For JavaScript, TypeScript, or Node.js, add:

```bash
npm install @opentelemetry/api @opentelemetry/sdk-node @opentelemetry/exporter-trace-otlp-http @opentelemetry/resources
```

For Python, add:

```bash
pip install opentelemetry-api opentelemetry-sdk opentelemetry-exporter-otlp
```

Initialize the SDK once at application startup. The configuration must be explicit, centralized, and easy to reason about. The exporter must point to the correct OTLP endpoint so traces are delivered consistently at runtime.

Example (Kotlin):

```kotlin
val sdk = OpenTelemetrySdk.builder()
    .setTracerProvider(
        SdkTracerProvider.builder()
            .addSpanProcessor(
                BatchSpanProcessor.builder(
                    OtlpHttpSpanExporter.builder()
                        .setEndpoint("http://localhost:4318/v1/traces")
                        .build()
                ).build()
            )
            .setResource(Resource.create(Attributes.of(
                ResourceAttributes.SERVICE_NAME, "my-service"
            )))
            .build()
    )
    .build()
```

You must also ensure that the tracer configuration is production-safe and that the exporter is the primary telemetry path. Keep OTLP as the real telemetry path. If you add a logging exporter, use it only for local debugging, not as the primary mechanism.

If the project uses Android or mobile logging, keep any log tagging stable and simple, such as a single `AppFlow` tag with a predictable JSON shape.

Expected output:

- The project has a working OpenTelemetry SDK and exporter configuration.
- Traces are emitted from application startup paths and business flows.
- The configuration is explicit and reusable.

Success criteria:

- The project is capable of sending traces to the configured backend.
- The instrumentation is initialized once, centrally, and without hidden behavior.

---

## Prompt 4 — Instrument spans for AppFlow node mapping and execution-chain reconstruction

You are an agent instrumenting the project so AppFlow can reconstruct execution chains, sessions, and graph overlays from actual runtime telemetry.

Your mission is to add spans that are not merely decorative but semantically meaningful. Every span that maps to a node in the static graph must carry the required AppFlow attributes. Every entry-point span must also be marked as an entry point. This task is not about emitting arbitrary spans; it is about emitting spans that the AppFlow bridge can ingest and interpret reliably.

Required AppFlow attributes:

Every span that represents a graph node MUST carry:

| Attribute | Value | Purpose |
|---|---|---|
| `appflow.node_id` | Node ID from the generated graph, e.g., `GameActivity.onClick` | Map span to graph node |
| `appflow.project_name` | Project name matching `appflow.yml` | Route span to correct project |
| `appflow.session_id` | Session / game identifier | Group spans into a session |
| `appflow.client_id` | Client / device identifier | Color and filter by client |
| `appflow.lane` | `CLIENT`, `SERVER`, `DEVICE`, etc. | Override lane if needed |
| `appflow.phase` | Phase value | Track lifecycle phase |

Entry-point spans must also carry:

| Attribute | Value | Purpose |
|---|---|---|
| `appflow.entry_point` | `true` | Mark this span as a chain entry |

Implementation requirements:

- Add these attributes inside span builders or in a custom `SpanProcessor` or `SpanInterceptor`.
- Do not rely on implicit defaults when the bridge expects explicit values.
- Use descriptive span names that are stable and predictable.
- Keep operation names consistent so AppFlow can match spans to graph nodes and entry points over time.
- Use stable naming conventions for entry-point rules based on exact attributes, operation-name regex patterns, or node-id patterns.
- Do not emit empty or synthetic spans when a single meaningful span would capture the action better.
- Design the instrumentation so it can be extended later to emit richer execution-state payloads as debugging or monitoring needs evolve.
- Treat journey metadata and execution-state as optional per-span attributes within the existing trace contract. A single span can optionally carry `appflow.journey_id`, optionally set `appflow.journey_start=true` for the first span of a new journey attempt, and optionally include `appflow.execution_state_json` (plus metadata such as `appflow.execution_state_schema`, `appflow.execution_state_version`, or `appflow.execution_state_ts_ms`) alongside the other existing AppFlow attributes.
- If a method or function can emit multiple meaningful execution-state snapshots during one logical pass, emit them as a grouped bundle but keep each snapshot discrete rather than coalescing them into one large payload. All snapshots in that bundle must share the same `appflow.execution_state_group_id`; use `appflow.execution_state_seq` (preferred) or a timestamp attribute to preserve ordering; set `appflow.execution_state_role=primary` on the anchor snapshot and use `appflow.execution_state_role=secondary` for the additional sub-states only when that role distinction is meaningful; attach `appflow.execution_state_parent_span_id` only when a sub-state is conceptually nested under another span in the same logical pass; otherwise omit both fields so the bridge and visualizer treat them as optional metadata rather than required contract fields; and emit each state capture as its own discrete sub-state trace entry so the bridge and visualizer can render them separately when the state is captured.
- Keep the original `appflow.execution_state_json` contract for the primary snapshot and for backward compatibility, but make the grouped model the canonical pattern for multi-snapshot workflows.
- Do not introduce a separate message type or transport channel for this data; it should remain an additive extension of the same span/trace contract.
- If a workflow needs deeper observability later, the agent should be able to return to the instrumentation and enrich execution-state data incrementally rather than redesigning the trace model from scratch.

Use the following prompt as the operative instruction for the instrumentation agent if you need to delegate this work:

```text
You are instrumenting this project so AppFlow can reconstruct high-fidelity execution chains from real traces. Use the shared context from the project onboarding and agent onboarding documents only. Your goal is to produce traces that are structurally meaningful, semantically rich, and ingestible by the AppFlow bridge.

Requirements:
- Create a span for every meaningful execution step, including user actions, service boundaries, submodule or library calls, network/API handoffs, and error paths.
- Every span that represents a graph node must carry appflow.node_id, appflow.project_name, appflow.session_id, appflow.client_id, and appflow.lane. Entry-point spans must also set appflow.entry_point=true.
- For any workflow that should appear as a journey, emit a shared appflow.journey_id on every span that belongs to that logical workflow. If the workflow can be retried or restarted multiple times inside the same session, each new attempt must carry a new appflow.journey_id and the start span of that attempt must set appflow.journey_start=true.
- For sub-state tracing, emit each captured state as its own discrete trace entry rather than trying to merge all sub-states into one large trace payload. Use a shared appflow.execution_state_group_id plus appflow.execution_state_seq to preserve grouping and ordering while keeping each snapshot individually addressable for the bridge and visualizer. Keep `appflow.execution_state_role` and `appflow.execution_state_parent_span_id` optional: include them only when they add meaning for the visualizer, and omit them otherwise so the ingestion pipeline and viewer treat them as optional metadata rather than mandatory fields.
- Preserve ordering inside a journey with appflow.journey_ts_ms (preferred) or appflow.journey_seq. The same appflow.session_id must be used for all spans in the same overall user flow, and the same appflow.client_id for the same logical client/device. If a workflow spans multiple devices, the sender and receiver spans must share the same session identity and journey identity, and must be linked with span links so AppFlow can assemble them into one journey.
- Use stable operation names and consistent attributes so the bridge can match spans to the static graph and discover execution chains reliably.
- Keep appflow.lane aligned with the project's lane model when those definitions are already present, and keep service.name aligned with the logical service so Tempo's service/channel model and AppFlow's lane-based view stay consistent.
- If the project is not yet using a tag-based lane-definition strategy, still emit the same semantic attributes explicitly so the spans remain compatible with AppFlow's expected trace contract and can be adapted to tag-based rules later without re-instrumentation.
- Use normal parent/child relationships for local execution within one process or device.
- For cross-module or library calls, emit an explicit span at the call boundary and preserve parent context so the trace shows the handoff from the parent caller into the submodule or library implementation.
- For cross-device or network communication, emit a handoff span on the sender side and preserve the causal relationship on the receiver side with span links or forwarded trace/span IDs. Use appflow.link_type values such as mesh_handoff, broadcast, relay, request, or response.
- Prefer one meaningful span per business action rather than empty or synthetic spans. The goal is to help AppFlow reconstruct real execution chains, not merely decorate unstructured telemetry.

Why this matters:
- High-fidelity spans allow AppFlow to discover execution chains, build journeys across devices, and power live sessions, heatmaps, and replay.
- A good tagging strategy reduces the need for manual cleanup and helps the agent keep working efficiently as the project evolves.
```

Expected output:

- Spans exist for meaningful execution steps across the application.
- The required `appflow.*` attributes are attached to each relevant span.
- Entry-point spans are marked explicitly.
- The instrumentation has a clear and stable semantic structure.

---

## Prompt 5 — Implement journey-aware tracing and cross-device handoff semantics

You are an agent implementing the explicit journey contract for AppFlow so that repeated workflows, multi-device interactions, and handoffs are modeled as first-class journeys rather than inferred by topology alone.

Your mission is to ensure that any workflow that should appear as a journey in AppFlow emits explicit journey metadata and that cross-device or cross-service handoffs preserve causal relationships.

Journey tracing requirements:

- Every span that belongs to a logical journey instance must share the same `appflow.journey_id`.
- Only the first span of a new journey instance should set `appflow.journey_start=true`.
- Use `appflow.journey_ts_ms` if available, or `appflow.journey_seq` if timestamps are not suitable.
- Use the same `appflow.session_id` for all spans in the same overall user flow.
- Use the same `appflow.client_id` for the same device or logical client.
- If the same workflow is retried or restarted within one session, give each attempt a new `appflow.journey_id` and mark the new start span with `appflow.journey_start=true`.
- Journey metadata, including `appflow.journey_id` and `appflow.journey_start`, should be treated as optional attributes on the existing span payload. They are not a separate message stream.
- Execution-state data should also be attached as optional attributes on the same span when useful, for example via `appflow.execution_state_json` plus optional metadata fields. For any workflow that can emit several checkpoints during one invocation, group those checkpoints under a shared `appflow.execution_state_group_id`, preserve ordering with `appflow.execution_state_seq` or a timestamp, label the anchor entry as `appflow.execution_state_role=primary`, use `appflow.execution_state_role=secondary` for the other states in the same bundle, and keep each checkpoint as its own discrete sub-state trace entry rather than compressing them into one large aggregated payload.

Cross-device and cross-service handoff requirements:

- Use normal parent/child relationships for local execution within one process or device.
- Use OpenTelemetry span links for causal relationships across traces, services, or devices.
- Preserve the same `appflow.session_id` and `appflow.journey_id` across sender and receiver spans.
- Use explicit `appflow.link_type` values such as `mesh_handoff`, `broadcast`, `relay`, `request`, or `response`.

Example (Kotlin):

```kotlin
// Device A
val handoffSpan = tracer.spanBuilder("HandoffMove")
    .setAttribute("appflow.node_id", "DeviceManager.handoff")
    .setAttribute("appflow.session_id", "session-123")
    .setAttribute("appflow.client_id", "device-a")
    .setAttribute("appflow.lane", "CLIENT")
    .setAttribute("appflow.entry_point", "true")
    .setAttribute("appflow.journey_id", "journey-001")
    .setAttribute("appflow.journey_start", "true")
    .startSpan()

val receiverSpanContext = SpanContext.create(
    receiverTraceId,
    receiverSpanId,
    TraceFlags.getDefault(),
    TraceBaggage.empty()
)
handoffSpan.addLink(receiverSpanContext, Attributes.of(
    AttributeKey.stringKey("appflow.link_type"), "mesh_handoff"
))
handoffSpan.end()
```

```kotlin
// Device B
val receiveSpan = tracer.spanBuilder("ReceiveMove")
    .setParent(localParentContext)
    .setAttribute("appflow.node_id", "ServerHandler.receiveMove")
    .setAttribute("appflow.session_id", "session-123")
    .setAttribute("appflow.client_id", "device-b")
    .setAttribute("appflow.lane", "SERVER")
    .setAttribute("appflow.journey_id", "journey-001")
    .startSpan()
receiveSpan.end()
```

Expected output:

- Journey metadata is emitted for workflows that should be reconstructed as AppFlow journeys.
- Cross-device or cross-service handoffs are causally linked rather than appearing as disconnected fragments.
- The implementation follows the explicit AppFlow tracing contract rather than relying on heuristics.

---

## Prompt 6 — Create the AppFlow project config and generate the graph

You are an agent creating the project-side AppFlow configuration and graph artifact that will be used to align runtime telemetry with the static code structure.

Your mission is to create `appflow.yml` in the project root, configure lanes and phases to match the project structure, and generate the static graph artifact that the runtime telemetry will overlay onto.

Create the following file at the project root:

```yaml
project:
  name: "PROJECT_NAME"
  root: "./src"

lanes:
  - pattern: "client/**"
    lane: CLIENT
  - pattern: "server/**"
    lane: SERVER
  - pattern: "device/**"
    lane: DEVICE

phases:
  comment_tag: "@appflow:phase"
  values: [init, active, error]

output:
  default_format: "html"
  out_dir: "./docs/appflow"
```

Adjust lanes and phases to fit the actual project structure. Use the repository examples in `appflow/appflow.yml` and `appflow/appflow-abhaya.yml` as references if needed.

Generate the AppFlow graph:

```bash
cd appflow
source .venv/bin/activate
python -m appflow.parser.build_grammars   # one-time
appflow generate --config /path/to/project/appflow.yml --format json --out /path/to/project/appflow_graph.json
```

Verify that the output JSON contains:

- `schema_version: 1.3`
- A `semantic` block with `symbols` and `relations`
- Nodes whose `id` values match the `appflow.node_id` values you will emit

Expected output:

- A valid `appflow.yml` file.
- A generated `appflow_graph.json` artifact.
- A static graph that can be used as the semantic anchor for runtime traces.

---

## Prompt 7 — Validate project-side integration end to end

You are an agent validating that the onboarding work actually produced the expected telemetry and project artifacts.

Your mission is to verify that the telemetry stack is healthy, that the application emits traces containing the AppFlow attributes, and that the generated artifacts align with the runtime semantics. Do not attempt to manage or operate the visualizer itself. Your responsibility is to validate the data that the visualizer needs.

Instructions:

1. Validate that the telemetry stack responds successfully.
2. Run the application and trigger a representative entry-point action.
3. Confirm that trace data reaches the backend.
4. Inspect the emitted spans to verify that they contain the required AppFlow attributes.
5. Confirm that the generated graph and the emitted attributes are aligned.

Use these checks:

```bash
curl -s http://localhost:3100/ready
curl -s http://localhost:9090/-/ready
curl -s http://localhost:3000/api/health
```

Then query trace data:

```bash
curl -s "http://localhost:3100/api/search?service.name=YOUR_SERVICE&limit=5" | head -c 500
```

Fetch one trace:

```bash
curl -s "http://localhost:3100/api/traces/YOUR_TRACE_ID" | head -c 1000
```

Verify that the emitted spans contain `appflow.node_id`, `appflow.project_name`, and the journey attributes where applicable.

Also confirm that:

- the generated graph exists and is readable
- the `appflow.node_id` values you emit match the graph node IDs
- the project emits consistent `appflow.session_id`, `appflow.client_id`, and `appflow.lane` values
- repeated workflow attempts produce distinct `appflow.journey_id` values

Run relevant tests if you changed code:

```bash
cd appflow && python -m pytest -q
cd appflow-bridge && python -m pytest -q
```

Fix any failures before declaring the onboarding complete.

Expected output:

- Evidence that the telemetry stack is healthy.
- Evidence that traces contain the expected AppFlow attributes.
- Evidence that the static graph and runtime telemetry agree.
- Test results for any code changes made during the task.

---

## Prompt 8 — Produce the final project onboarding report

You are an agent producing the handoff artifact for a completed AppFlow onboarding task.

Your mission is to create `APPFLOW_PROJECT_REPORT.md` in the project root with enough detail for a maintainer to understand what was configured, instrumented, validated, and left unresolved. This report is not optional documentation. It is the formal handoff artifact for the onboarding work.

Create a file named `APPFLOW_PROJECT_REPORT.md` with the following sections:

### Project summary

- Project name
- Language / platform
- Repository root
- Build system
- Entry points (user actions, API endpoints, etc.)

### Telemetry stack status

| Component | Present | Endpoint | Notes |
|---|---|---|---|
| Tempo | yes/no | `http://...` | |
| Prometheus | yes/no | `http://...` | |
| Grafana | yes/no | `http://...` | |
| OTLP HTTP | yes/no | `http://...` | |
| OTLP gRPC | yes/no | `http://...` | |

### OpenTelemetry configuration

- SDK version
- Exporter endpoint
- Batch or simple processor
- Resource attributes (especially `service.name`)
- Any custom `SpanProcessor` or interceptor used to inject `appflow.*` attributes

### Cross-device strategy

- Describe whether the project uses client/server, P2P mesh, or both.
- List the `appflow.link_type` values used.
- Provide one code snippet showing a span link.

### AppFlow configuration

- Path to `appflow.yml`
- Path to generated `appflow_graph.json`
- The project metadata values required for registration
- `entry_points` rules

### Validation results

- Output of `validate-stack.sh` or equivalent checks
- Evidence that traces contain `appflow.node_id` (copy a sanitized span)
- Confirmation that the project emits the expected session, client, and journey attributes
- Test suite results

### Remaining gaps

List anything not yet completed, with recommended next steps.

Expected output:

- A complete `APPFLOW_PROJECT_REPORT.md` file.
- A maintainer-friendly record of the onboarding state, evidence, and remaining work.

Handoff requirement:

Submit `APPFLOW_PROJECT_REPORT.md` along with any code changes made during onboarding. A maintainer should be able to review the project for AppFlow registration or follow-up work without needing to ask the project agent to manage the visualizer itself.
