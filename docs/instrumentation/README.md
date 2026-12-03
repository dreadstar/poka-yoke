# Instrumentation Libraries

Multi-language ports of the Kotlin/JVM AppFlowTelemetry library.

Each port sends OpenTelemetry spans via **standard OTLP/HTTP** — the ADB
logcat transport and base64 encoding used by the original Kotlin library are
replaced by the native OTLP exporter in each language's OpenTelemetry SDK.

## Structure

```
instrumentation_libraries/
├── python/
│   ├── appflow_telemetry/
│   │   ├── __init__.py
│   │   └── telemetry.py          ← main implementation
│   ├── pyproject.toml
│   └── README.md
└── javascript/
    ├── appflow-telemetry/
    │   ├── index.js              ← main implementation (ESM)
    │   └── package.json
    └── README.md
```

## Three Trace Modalities

Both ports preserve the three original modalities:

| Modality | Span Processor | Session | Caller | Use Case |
|---|---|---|---|---|
| **Standalone** | Simple (immediate) | none | none | One-off diagnostic traces |
| **Strict Journey** | Simple (immediate) | none | explicit `callerNodeId` | Execution-graph reconstruction |
| **Session Journey** | Batch (1 s flush) | auto-managed | none | User-session-scoped journeys |

## Common API Surface

Both ports expose the same logical API:

- `initialize(...)` / `shutdown()` / `flush()`
- `startSession()` / `endSession()` / `currentSessionId()`
- `createSessionId()` / `createJourneyId()` / `createExecutionId()`
- `newStandaloneSpan(...)` / `newStrictJourneySpan(...)` / `newSessionJourneySpan(...)`
- `emitAtomicTrace(...)` / `emitStrictJourneyTrace(...)` / `emitSessionTrace(...)`
- `addRemoteLink(...)` / `recordExecutionState(...)` / `recordException(...)`
- `injectCurrentContext(...)`
- `buildExecutionStateAttributes(...)`

All 27 `appflow.*` attribute keys are exported as constants.

## Differences from the Kotlin Original

| Feature | Kotlin Original | Python / JS Ports |
|---|---|---|
| Transport | ADB logcat + base64 chunking | Direct OTLP/HTTP |
| OTLP serialization | Manual StringBuilder JSON | Handled by SDK exporter |
| Android Context | Required (`ANDROID_ID`) | Config params (`deviceId`) |
| Base64 encoding | Required for logcat safety | Not needed |
| Span export observer | `setSpanExportObserversForTesting` | Use SDK testing utilities |

## Quick Start

### Python

```bash
cd python && pip install -e .
```
```python
from appflow_telemetry import AppFlowTelemetry
AppFlowTelemetry.initialize(project_name="my-project")
AppFlowTelemetry.emitAtomicTrace(name="test", node_id="a", lane="L", phase="p", entry_point="e")
AppFlowTelemetry.shutdown()
```

### JavaScript

```bash
cd javascript/appflow-telemetry && npm install
```
```js
import { AppFlowTelemetry } from 'appflow-telemetry';
AppFlowTelemetry.initialize({ projectName: 'my-project' });
AppFlowTelemetry.emitAtomicTrace({ name: 'test', nodeId: 'a', lane: 'L', phase: 'p', entryPoint: 'e' });
await AppFlowTelemetry.shutdown();
```
