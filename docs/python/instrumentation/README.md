# appflow-telemetry (Python)

Python port of the Kotlin/JVM AppFlowTelemetry library.

Sends OpenTelemetry spans via **standard OTLP/HTTP** — no base64 encoding,
no ADB logcat transport. All three trace modalities are preserved.

## Install

```bash
pip install -e ".[dev]"
```

Or add to an existing project:

```bash
pip install opentelemetry-api opentelemetry-sdk opentelemetry-exporter-otlp-proto-http
```

Then copy `appflow_telemetry/` into your source tree.

## Quick Start

```python
from appflow_telemetry import AppFlowTelemetry

# Initialize once at startup
AppFlowTelemetry.initialize(
    project_name="my-python-service",
    otlp_endpoint="http://localhost:4318/v1/traces",
    device_id="my-machine-001",        # optional; defaults to UUID
    start_default_session=False,       # set True for session-journey mode
)

# ── Standalone trace (one-off, no caller) ────────────────────────────────
AppFlowTelemetry.emit_atomic_trace(
    name="handleRequest",
    node_id="myapp.server.handleRequest",
    lane="SERVER",
    phase="active",
    entry_point="http_inbound",
)

# ── Strict journey (caller → callee graph) ───────────────────────────────
journey_id = AppFlowTelemetry.create_journey_id()

AppFlowTelemetry.emit_strict_journey_trace(
    name="processOrder.root",
    node_id="myapp.orders.processOrder",
    lane="SERVER",
    phase="active",
    entry_point="rest_api",
    journey_id=journey_id,
    journey_start=True,                 # root of the journey
)

AppFlowTelemetry.emit_strict_journey_trace(
    name="validatePayment",
    node_id="myapp.payments.validate",
    lane="SERVER",
    phase="active",
    entry_point="",
    journey_id=journey_id,
    caller_node_id="myapp.orders.processOrder",
)

# ── Session journey (session-scoped) ─────────────────────────────────────
AppFlowTelemetry.start_session()        # generates session_id automatically

AppFlowTelemetry.emit_session_trace(
    name="user.click",
    node_id="myapp.ui.buttonClick",
    lane="UI",
    phase="active",
    entry_point="button_tap",
)

AppFlowTelemetry.end_session()          # clear session

# ── Cleanup ──────────────────────────────────────────────────────────────
AppFlowTelemetry.flush()
AppFlowTelemetry.shutdown()
```

## Explicit Span Lifecycle

For spans that need to remain open while work is in progress:

```python
span = AppFlowTelemetry.new_strict_journey_span(
    name="longRunningTask",
    node_id="myapp.worker.run",
    journey_id=journey_id,
    caller_node_id="myapp.orders.processOrder",
)
try:
    do_work()
    span.set_attribute("result", "ok")
except Exception as exc:
    AppFlowTelemetry.record_exception(span, exc)
finally:
    span.end()
```

## Context Propagation

Inject W3C trace context + AppFlow metadata into a dict (HTTP headers):

```python
carrier: dict[str, str] = {}
AppFlowTelemetry.inject_current_context(
    carrier,
    span=active_span,
    journey_id=journey_id,
    caller_node_id="myapp.orders.processOrder",
)
# carrier now contains: traceparent, tracestate, appflow.journey_id, etc.
requests.get("http://next-service/api", headers=carrier)
```

## Execution State

Attach rich execution state to a span:

```python
span = AppFlowTelemetry.emit_atomic_trace(
    name="processItem",
    node_id="myapp.worker.processItem",
    lane="WORKER",
    phase="active",
    entry_point="",
    execution_id=execution_id,
    execution_state_json='{"itemsProcessed": 42}',
    execution_state_schema="worker.metrics",
    execution_state_version="1.0",
)
```

## Attribute Keys

All `appflow.*` attribute keys are exported as module-level constants:

```python
from appflow_telemetry import APPFLOW_JOURNEY_ID, APPFLOW_NODE_ID
# e.g. APPFLOW_JOURNEY_ID == "appflow.journey_id"
```

## Three Modality Architecture

| Modality | Span Processor | Session | Caller |
|---|---|---|---|
| Standalone | `SimpleSpanProcessor` | none | none |
| Strict Journey | `SimpleSpanProcessor` | none | explicit `caller_node_id` |
| Session Journey | `BatchSpanProcessor` (1 s) | auto-managed `session_id` | none |

Each modality gets its own `TracerProvider` so batching and flush behaviour
are isolated.

## Differences from the Kotlin Library

| Feature | Kotlin | Python |
|---|---|---|
| **Transport** | ADB logcat via `AppflowOtlpTransport` (base64 chunking) | Direct OTLP/HTTP via `OTLPSpanExporter` |
| **Base64 encoding** | Yes (for logcat safety) | Not needed |
| **Android Context** | Required for `ANDROID_ID` | Not applicable; `device_id` is a config param |
| **Span export observer** | `setSpanExportObserversForTesting` | Not included (use OTel SDK's built-in testing) |
| **OTLP JSON serialization** | Manual (StringBuilder) | Handled by `OTLPSpanExporter` |

All other features (attribute contract, journey metadata resolution,
execution state, context propagation, remote links, exception recording)
are fully preserved.
