# Telemetry Helper Library Reference

## Purpose

This document introduces the telemetry helper library used by the telemetry skill and by human implementers when instrumenting Java/Kotlin code. It is intended to be generic and reusable across projects, while still being grounded in the current AppFlow-style helper implementation used in this repository.

The goal is to make the helper library understandable to both humans and agents by using a clear and stable ontology for trace entry points.

---

## Usage model

The helper library should support two complementary ways of working:

1. **Ad hoc subskill usage**
   - A human or agent can use individual entry points such as standalone atomic emit, standalone span emit, strict journey emit, or session journey emit for focused instrumentation tasks.
   - These should feel like small composable tools.

2. **Workflow macro usage**
   - For larger requests, the same lower-level entry points should be composed into a larger plan that covers a file set, a module, or a recursive code path.
   - This is how requests like “add strict journey telemetry across this API implementation” or “add baseline atomic tracing in these service files” should be executed.

This dual mode is important because it keeps the skill usable for both precise actions and larger scoped implementation tasks without changing the underlying model.

## Canonical ontology

The helper library should be described with three core trace classes.

### 1. Standalone traces

Use standalone traces when the instrumentation is meant to represent a self-contained event or checkpoint.

This class has two canonical entry points:

- Standalone atomic emit
  - Use this for localized, atomic event capture.
  - Best for checkpoints, state transitions, branch markers, and small localized telemetry points.
- Standalone span emit
  - Use this for the explicit standalone span entry point when a full standalone span is needed.
  - Best for a standalone workflow that is not part of a larger journey.

### 2. Strict journey traces

Use strict journey traces when a workflow should be tracked as a deterministic multi-step path with meaningful causality.

This is the preferred entry point when a logical workflow spans multiple functions, layers, or modules and should remain connected as one journey.

### 3. Session journey traces

Use session journey traces when the telemetry should be broader or more session-scoped than a single deterministic workflow.

This should be used deliberately and is not the default for ordinary workflow tracing.

---

## Canonical helper entry points

The helper library should be described using the following canonical vocabulary:

- Standalone atomic emit
- Standalone span emit
- Strict journey emit
- Session journey emit

In the current implementation, these concepts may be realized through helper methods such as:

- `newSpan(..., traceKind = KIND_STANDALONE)` for standalone atomic-style use cases
- `newStandaloneSpan(...)` for the explicit standalone span entry point
- `newStrictJourneySpan(...)` for strict journey usage
- `newSessionJourneySpan(...)` for session journey usage

The older wording of “standalone emit” should be treated as legacy terminology and should not be used in new guidance or generated output.

---

## Core concepts

The helper library uses a small set of concepts that should be understood before instrumentation is added.

### Node identity

Use a canonical node identifier that corresponds to the enclosing function or handler boundary whenever possible.

Avoid synthetic node IDs based on internal implementation details such as `.click`, `.trigger`, `.payload`, or `.dialog`.

### Journey context

Use `journeyId` to keep a workflow connected across functions and layers.

Use `callerNodeId` when a downstream trace should explicitly point back to a parent boundary.

### Execution state

Use execution-state metadata to capture the important runtime semantics of the trace.

This should include:

- event context such as `action`, `state`, `source`, `sub_block`, `handler`, and `phase`
- gating state values that determine whether the workflow proceeds, branches, or fails
- any state values that are already meaningful enough to be logged in the code

### Trace kind

The helper library uses a trace-kind distinction so that the same instrumentation model can support:

- standalone atomic traces,
- standalone span traces,
- strict journey traces,
- and session journey traces.

---

## Usage guidance for humans and agents

### 1. Choose the trace class first

Before emitting telemetry, decide whether the instrumentation belongs to:

- a standalone event,
- a strict workflow,
- or a session-scoped workflow.

### 2. Prefer localized atomic traces for local checkpoints

When a block, branch, handler, or conditional path needs telemetry, prefer a separate atomic trace for that block rather than constructing a shared aggregate state object and threading it through complex logic.

This guidance applies to both standalone and journey-based workflows.

### 3. Use strict journey traces for connected workflows

When a workflow spans multiple execution points and needs to stay connected, use a strict journey trace and preserve the `journeyId` across boundaries.

### 4. Capture gating state in execution-state metadata

Do not stop at superficial labels such as `requested` or `completed`.

Capture the state values that explain the branch, the decision, the input conditions, or the blockers.

### 5. Treat existing logging as a cue

If a value is already important enough to be logged in a function, it is often important enough to include in execution-state metadata as well.

### 6. Ask before removing logs

If the implementation plan replaces logged values with execution-state metadata, the agent should ask the user whether those log statements should be removed.

- If the answer is yes, remove the log statements after the relevant state values have been captured in telemetry.
- If the answer is no, leave them in place.

This should be enforced consistently across all touched functions, files, and modules.

---

## Recommended implementation posture

The helper library should be treated as a stable, generic component of the telemetry solution.

The preferred long-term direction is to make the naming and vocabulary consistent with the canonical ontology so that humans and agents can reason about the helper library without ambiguity.

If a refactor is feasible, the implementation should move toward:

- explicit standalone atomic emit naming,
- explicit standalone span emit naming,
- explicit strict journey emit naming,
- and explicit session journey emit naming.

Even if compatibility aliases remain temporarily, the canonical documentation and new guidance should follow the clearer terminology above.
