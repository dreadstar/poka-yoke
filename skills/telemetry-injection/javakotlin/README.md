# Telemetry Injection Tool

`instrumentation_tool.py` adds AppFlowTelemetry strict-journey tracing to
a Kotlin or Java codebase in a single deterministic pass. It reads the
project's canonical graph, builds a worklist of function nodes, and edits
the corresponding source files in place.

This document explains what the tool does, why it is designed the way it
is, and how to operate it safely.

---

## Goals

1. **Ubiquitous, correct tracing.** Every function selected for
   instrumentation emits a strict-journey span carrying its canonical
   graph node id. Calls into other instrumented functions propagate
   journey context.

2. **No side-channel carriers.** Journey context flows through two
   explicit parameters — `journeyId` and `callerNodeId` — appended to
   every instrumented function signature. There is no
   `Map<String, String>` carrier, no thread-local, and no context
   registry.

3. **Deterministic, idempotent.** Running the tool twice produces the
   same result as running it once. Already-instrumented functions are
   detected and skipped. There are no overloads, no synthetic symbols,
   and no drift across runs.

4. **Graph-driven.** The graph is the single source of truth for node
   identity, call edges, source file locations, and top-level
   classification. The tool never guesses where a function lives or
   which calls target which callee.

5. **No templates, no runtime helpers.** The instrumentation block is
   constructed inline in Python and written to the source file as
   literal text. There is no Jinja environment, no template-loading
   step, and no runtime reflection on the graph.

---

## What the tool does

For every function node in the finalized worklist:

1. Locates the function in its source file using a pattern match on the
   function's short name.
2. Skips the function if it is already instrumented (both `journeyId`
   and `callerNodeId` present in the signature, and
   `emitStrictJourneyTrace` present in the body).
3. Appends `journeyId: String?, callerNodeId: String?` (Kotlin) or
   `String journeyId, String callerNodeId` (Java) to the signature. An
   interface declaration receives the Kotlin form *with* `= null`
   defaults and is never body-instrumented, because an abstract member has
   no body and an interface has no class instance.
4. Ensures the function body is multi-line.
5. Inserts the strict-journey emit block as the first statement in the
   body.
6. Rewrites calls to other worklist members to thread `journeyId` and
   `callerNodeId` into the callee. Calls that dispatch through an
   interface are deliberately left alone — the defaults keep them
   compiling and they start a new journey.
7. Inserts the class helper block if absent:
   ```kotlin
   private val _appflowExecutionId = AppFlowTelemetry.createExecutionId()
   ```
8. Adds the telemetry imports to the file if absent.

Top-level Kotlin functions receive a variant that creates a fresh
execution id per call, since there is no enclosing class instance to
hold one.

---

## Modes

The `--mode` flag selects the worklist construction strategy.

| Mode | Worklist |
|---|---|
| `non-recursive` | Seed nodes + their transitive upstream callers |
| `recursive` | Seed nodes + full downstream call closure + transitive upstream callers |
| `full` | Every non-excluded function node in the graph |

Seeds are resolved from:

- `--node-ids` — explicit full graph node IDs
- `--target-files` — source file paths (suffix match)
- `--target-packages` — package prefixes

In `full` mode, seed inputs are ignored.

### Why three modes

`non-recursive` and `recursive` correspond to the two useful scope
definitions for a targeted instrumentation pass. They differ in whether
the call graph is expanded **downstream** from the seeds.

All three modes expand **upstream** — they add every caller of every
node already in the worklist, transitively, until the set converges.
This is what makes the call-site rewrite safe without overloads or
optional parameters: by the time instrumentation is applied, every
caller of every instrumented function is itself in the worklist and
will be signature-updated, so the rewritten call sites all compile.

`full` mode is a single-pass alternative that ignores scope entirely.
It is what you run when you want the entire codebase instrumented and
you do not want to reason about which functions are reachable from
which seeds.

---

## Exclusions

Exclusions are read from `telemetry_injection_config.yml`. They apply
in every mode.

An excluded node is:

- never added to the worklist,
- never signature-modified,
- never body-instrumented,
- never targeted by a rewritten call site.

This holds even if the node id is supplied explicitly via `--node-ids`.
The user is never able to force instrumentation onto an excluded node.

Two categories of exclusion exist:

**Worklist exclusions** — `exclusions.fqn_prefixes` and
`exclusions.path_globs`. These filter the candidate set before the
worklist is finalized. Common entries: the telemetry library itself,
test source sets, generated code, third-party prefixes.

Every test folder in the project is excluded, including the ones that a
`src/test` pattern alone would miss:

| excluded | why the obvious pattern misses it |
|---|---|
| `app/src/test`, `app/src/androidTest` | covered by `**/src/test/**` |
| `orbotservice/src/test`, `Meshrabiya/src/test` | module without an `androidTest` set |
| `Meshrabiya/lib-meshrabiya/src/test/.../meshrabiya/test/**` | test *package* nested inside the test set |
| `Meshrabiya/test-app/src/main/**` | test-only module whose sources live in `src/main` |
| `Meshrabiya/test-shared/src/main/**` | same, and its production-looking packages too |
| any `build/generated`, `build/tmp`, `build/intermediates`, `build/outputs` | covered by `**/build/**` |

Matching is `fnmatch`, in which `*` also matches `/`. A pattern therefore
has to keep its `**/` prefix (`**/test/**` means "a `test` path segment
followed by anything" and still matches absolute paths), and `**/build/**`
excludes every Gradle output tree in one rule. Verified against this
graph: 468 test/build nodes, all excluded; the only non-test exclusions
are the 111 nodes of the telemetry library itself.

**Callee-rewrite exclusions** — `callee_rewrite_exclusions`. These
prevent the call-rewrite scanner from matching the instrumentation's own
helper calls. The default list covers `emitStrictJourneyTrace`,
`createJourneyId`, `createExecutionId`, and the rest of the
`AppFlowTelemetry` surface used by the generated code.

---

## Instrumentation shape

### Function signature

Kotlin:
```kotlin
fun startMesh(
    context: Context,
    appflowJourneyId: String?,
    appflowCallerNodeId: String?,
): Boolean
```

Java:
```java
public boolean startMesh(Context context, String appflowJourneyId, String appflowCallerNodeId)
```

No overloads. Concrete (class / object) members are appended *without*
defaults, and every caller is instrumented and updated, so every call
site passes the two arguments explicitly.

Interface declarations are the one exception: they are appended *with*
`= null` defaults.

```kotlin
interface MeshrabiyaApi {
    fun startMesh(
        callback: (Result<Unit>) -> Unit,
        appflowJourneyId: String? = null,
        appflowCallerNodeId: String? = null,
    )
}

class MeshrabiyaApiImpl : MeshrabiyaApi {
    // An override repeats the parameters and may not re-declare the
    // defaults — the Kotlin compiler rejects that.
    override fun startMesh(
        callback: (Result<Unit>) -> Unit,
        appflowJourneyId: String?,
        appflowCallerNodeId: String?,
    ) { /* full prologue */ }
}
```

Call sites through the interface then stay untouched and still compile:

```kotlin
meshrabiyaApi.startMesh(callback = { result -> … })   // unchanged
```

The caller passes nothing, the callee receives `null`, and the prologue
starts a new journey — recorded on the emitted event as
`journeyStart = true`, so the boundary is visible in the data instead of
silent. Call sites through an interface are never rewritten; see
"Why interface declarations carry defaults" below.

### Function body prologue

Kotlin (class method):
```kotlin
val __appflownodeId = telemetryNodeId("startMesh")
val __appflowJourneyId = journeyId ?: AppFlowTelemetry.createJourneyId()
val __appflowCallerNodeId = callerNodeId ?: __appflownodeId
AppFlowTelemetry.emitStrictJourneyTrace(
    name = "MeshApi.startMesh",
    nodeId = __appflownodeId,
    lane = "",
    phase = "",
    entryPoint = "MeshApi.startMesh",
    executionId = _appflowExecutionId,
    journeyId = __appflowJourneyId,
    journeyStart = appflowJourneyId.isNullOrBlank(),
    callerNodeId = __appflowCallerNodeId,
)
```

Java (`emitStrictJourneyTrace` is positional from Java, and `callerNodeId`
is its 15th parameter, so the execution-state parameters are passed as
explicit nulls):
```java
final String __appflownodeId = telemetryNodeId("startMesh");
final String __appflowJourneyId = appflowJourneyId != null ? appflowJourneyId : AppFlowTelemetry.createJourneyId();
final String __appflowCallerNodeId = appflowCallerNodeId != null ? appflowCallerNodeId : __appflownodeId;
AppFlowTelemetry.emitStrictJourneyTrace(
    "MeshApi.startMesh",
    __appflownodeId,
    "",
    "",
    "MeshApi.startMesh",
    _appflowExecutionId,
    __appflowJourneyId,
    appflowJourneyId == null || appflowJourneyId.isEmpty(),
    null, null, null, null, null, null,
    __appflowCallerNodeId
);
```

The `journeyId =` / `callerNodeId =` labels inside the emit call are
`AppFlowTelemetry`'s own parameter names and are never renamed. Everything
the tool *creates* carries the `appflow` prefix — the parameters
`appflowJourneyId` / `appflowCallerNodeId` and the locals
`__appflowJourneyId` / `__appflowCallerNodeId` / `__appflownodeId` — so an
injected name cannot collide with a name the instrumented codebase already
uses.

Top-level Kotlin functions are identical except that `executionId` becomes
`AppFlowTelemetry.createExecutionId()` (there is no class instance to hold
one), and `journeyStart` is true when no journey id was supplied.

`lane` and `phase` are written as empty strings: lane/phase assignment is a
backend concern performed during ingestion, so the injection does not invent
values for them. `name` and `entryPoint` are `<ParentClass>.<label>`, derived
from the graph node.

### Event handlers and async bodies

Lambdas — click listeners, coroutine bodies, Flow collectors, Compose
effects — are instrumented inside the body, with no signature change:

```kotlin
Button.setOnClickListener {
    val __appflowHandlerNodeId_91d2c8f3 = telemetryNodeId("lambda_91d2c8f3...")
    AppFlowTelemetry.emitStrictJourneyTrace(
        name = "Fragment.lambda_91d2c8f3...",
        nodeId = __appflowHandlerNodeId_91d2c8f3,
        lane = "",
        phase = "",
        entryPoint = "Fragment.lambda_91d2c8f3...",
        executionId = _appflowExecutionId,
        journeyId = __appflowJourneyId,
        journeyStart = false,
        callerNodeId = __appflownodeId,
    )
    doWork()
}
```

`__appflowJourneyId` / `__appflownodeId` are the *enclosing function's*
values, which are lexically in scope. When the enclosing function is not
part of the run, the handler block instead creates its own journey id and
uses its own node id as the caller (`journeyStart = true`).

The graph labels every lambda `<lambda>`, so the handler's runtime node id
uses the graph's unique `_hash_id` (`telemetryNodeId("lambda_<hash_id>")`)
rather than the label, which would collide for every handler in a class.

### Call-site rewrites

Calls are rewritten using the exact `call_site_start_offset` /
`call_site_end_offset` recorded on each `CALLS` edge, so qualified
receivers, overloads and calls inside handlers are all reachable:

Kotlin:
```kotlin
Registry.register("a", appflowJourneyId = __appflowJourneyId, appflowCallerNodeId = __appflownodeId)
```

Java:
```java
int y = inner(x, __appflowJourneyId, __appflownodeId);
```

The `appflowCallerNodeId` passed to callees is always the current function's
`__appflownodeId` — never the incoming `appflowCallerNodeId`. This is what
makes the journey's caller chain correct at each hop.

Only calls to *concrete* targets are rewritten. A call that dispatches
through an interface is left exactly as written: the interface member is
not a signature target, because its parameters carry `= null` defaults, so
the call keeps compiling and simply starts a new journey at the callee.

---

## Design decisions

### Why a function-local node-id constant

The graph node id for a function ends with an 8-character signature
hash derived from the function's parameter types. That hash cannot be
reconstructed at runtime — the JVM erases generics, so the runtime type
of a parameter is not the same as the PSI type the graph generator saw.

Instead, each instrumented function declares a local
`val __appflowNodeId = "<full node id>"` at the top of its body. The id
is a compile-time constant. If a function's signature changes, its node
id changes, and the tool re-syncs the constant on the next run.

The constant is function-local, not class-level, so:

- No collision between overloaded methods in the same class.
- No collision between override chains.
- No file-scope naming problem for top-level functions.
- The name `__appflowNodeId` is invariant everywhere.

### Why interface declarations carry defaults, and nothing else does

For a concrete method, adding `journeyId: String? = null` would let every
un-rewritten call site compile — but the callee would receive `null` and
the journey would reset mid-flight. Concrete members therefore get no
defaults: every caller is instrumented and its call sites are rewritten to
pass the current function's `__appflowJourneyId` and `__appflowNodeId`,
so the journey threads through every hop without interruption. Java gets
the same behavior — Java has no default parameters anyway, so the uniform
approach keeps both languages consistent.

Interfaces are handled the other way round, because an interface member
cannot be instrumented like a concrete method:

- it has no body, so only its signature can be edited;
- its implementor set cannot always be enumerated (implementations live in
  other modules, in generated code, or in lambdas the graph does not
  attribute to a type);
- an implementor must match the declaration exactly, so leaving the
  declaration alone while editing implementors does not compile at all —
  a Kotlin override carrying two extra parameters overrides nothing, and
  the class then fails to implement the abstract member.

So the declaration gains the parameters *with* `= null` defaults:

- implementors get `journeyId: String?, callerNodeId: String?` (no
  defaults — an override may not re-declare them) and a full prologue;
- any call site through the interface keeps compiling untouched, and
  becomes a journey root, recorded as `journeyStart = true`;
- a call site the graph does know about is still rewritten when a concrete
  target is visible, so the chain continues there.

The trade is deliberate: a missed caller costs a journey step that is
visible in the telemetry, instead of a build that does not compile.

### Which interfaces may be touched at all

An interface with fewer than two abstract members can be implemented by a
lambda. A lambda's parameter list is fixed by the method it implements,
and the graph never records which interface a lambda converts to — so
there is no way to repair a lambda site after changing the declaration.
Such an interface is left completely untouched, and so is every member
whose name matches one of its methods, because Kotlin and Java both
require an implementor to keep the declared name. Both sides are skipped
together, which is what keeps the overrides matching.

Measured on this project: 40 interfaces, of which 19 have two or more
abstract members (196 of 213 declarations, including all 109 of
`MeshrabiyaApi`) and are safe to touch, while 21 have fewer than two. The
label fallback adds about 1% of methods to the skip set. Both behaviours
are configurable through `interfaces.instrument_declarations` and
`interfaces.sam_label_fallback`.

### Why no overloads

An overload is a new function symbol. On the next run, the tool would
see the overload as a distinct node in the graph, treat it as
uninstrumented, and instrument it — producing another overload. The
codebase would grow monotonically with each run. The prohibition is
structural: idempotency and overloads are incompatible.

### Why no MCP calls

The tool needs a stable, complete view of the graph at every step of
worklist construction. Reading `appflow_graph.json` directly gives it
that view in one shot, with no round-trip latency and no per-node
query cost. `filter_graph(level="method")` as an MCP call would return
the same data, but would require the MCP server to be running, would
consume its connection budget, and would add failure modes that the
direct read does not have.

### Why no templates

The instrumentation blocks are short (4–9 lines) and change together
with the surrounding insertion logic. Rendering them from Jinja
templates adds a dependency, a loading step, and a layer of
indirection without buying anything. Inline f-strings are clearer and
faster.

### Why upstream expansion is required

Adding upstream callers transitively is what makes the signature change
safe in the targeted modes. Without it, a function outside the initial
scope could call an instrumented function with the old arg count and
fail to compile. With it, every caller is instrumented and its call
sites are rewritten. The initial scope is preserved — the tool does
not instrument unrelated code — but the compile closure is complete.

Interface members are the one exemption: they are not signature targets,
because their parameters carry `= null` defaults and any caller they were
reached from keeps compiling whether or not it was rewritten.

---

## Usage

### Recommended first run

1. Run `--mode full --dry-run` on a small project.
2. Inspect the log at `/tmp/telemetry_injection_<timestamp>.log` for
   `DRY RUN` lines, `Instrumented` lines, and any `errors` count.
3. Spot-check one file's expected edits manually.
4. Re-run without `--dry-run`.

### Command reference

```
python instrumentation_tool.py \
    --mode {non-recursive|recursive|full} \
    --project-id <id> \
    [--node-ids ID [ID ...]] \
    [--target-files PATH [PATH ...]] \
    [--target-packages PKG [PKG ...]] \
    [--auto] \
    [--config PATH] \
    [--dry-run]
```

### Example runs

Trace a single method and its callers:

```bash
python instrumentation_tool.py \
    --mode non-recursive \
    --project-id my-app \
    --node-ids com.example.MeshApi.startMesh.e3b0c442
```

Trace a package recursively:

```bash
python instrumentation_tool.py \
    --mode recursive \
    --project-id my-app \
    --target-packages com.example.mesh
```

Instrument the entire codebase:

```bash
python instrumentation_tool.py \
    --mode full \
    --project-id my-app \
    --auto
```

CI-friendly dry run:

```bash
python instrumentation_tool.py \
    --mode full \
    --project-id my-app \
    --auto \
    --dry-run
```

---

## Reporting

Every run produces:

- A log file at `/tmp/telemetry_injection_<timestamp>.log`, truncated
  at startup so each run is self-contained. INFO and DEBUG are both
  written. It captures input parameters, graph load statistics,
  worklist assembly, per-node decisions, and per-file writes.

- A JSON summary on stdout:

  ```json
  {
    "worklist_nodes": 4448,
    "function_nodes": 4448,
    "instrumented": 1980,
    "handlers_instrumented": 1326,
    "interface_signatures": 196,
    "skipped": 612,
    "skipped_no_body": 32,
    "skipped_expression_body": 267,
    "skipped_interface": 4,
    "skipped_sam_interface": 71,
    "excluded": 257,
    "errors": 16,
    "log_file": "/tmp/telemetry_injection_20250921_143012.log",
    "log_link": "file:///tmp/telemetry_injection_20250921_143012.log"
  }
  ```

  - `worklist_nodes` — total nodes in the finalized worklist
  - `function_nodes` — of those, the function-type nodes
  - `instrumented` — ordinary functions that received instrumentation
  - `handlers_instrumented` — event handlers / async bodies instrumented
  - `interface_signatures` — interface declarations that gained the
    parameters (with `= null` defaults); signature-only, never a prologue
  - `skipped` — already instrumented (idempotent re-run, or hand-written
    telemetry the tool recognised). Each skip is logged with the file and
    line of the declaration it matched, so it can be audited.
  - `skipped_no_body` — declarations with no block body (abstract, etc.)
  - `skipped_expression_body` — `fun f() = expr`; wrap in a block body first
  - `skipped_interface` — interface members left alone (Java declaration,
    or `interfaces.instrument_declarations: false`)
  - `skipped_sam_interface` — members left untouched by the SAM guard
    (interfaces with fewer than two abstract members, and anything whose
    name matches one of their methods)
  - `excluded` — nodes filtered out by the exclusion list
  - `errors` — nodes that could not be processed. A run that cannot start
    at all (missing graph, no seeds, unusable config) exits non-zero and
    prints `{"error": "..."}` with the same counters.

Every counter is additive: the skip buckets plus `instrumented`,
`handlers_instrumented`, `interface_signatures` and `errors` account for
the whole worklist.

---

## Limitations

### Source location

Function location is driven by the graph:

1. **Primary.** `popup.start_offset` / `popup.end_offset` bound the search
   to the declaration the graph recorded. Every function node carries these.
2. **Disambiguation.** When a file declares the same short name more than
   once (23 `toDto` overloads in one file, for example), the candidate whose
   line number is nearest the node's recorded `source_lines` is chosen, and
   the choice is logged. This also keeps a second run idempotent, because the
   graph's *offsets* drift once the file has been instrumented.
3. **Call sites** are rewritten from `call_site_start_offset` /
   `call_site_end_offset` on each `CALLS` edge, so overloads, qualified
   receivers and handler bodies are all handled without name matching.

### Enclosing class location

Matches `class`, `interface`, `object`, `companion object`, and the
`class X(...) : Base()` forms, and uses the innermost match whose body
contains the function. Anonymous object expressions (`object : X { ... }`)
are deliberately not matched, so the helper lands in the enclosing named
class; if a target function lives inside one, the helper still resolves.

Everything else — worklist construction, exclusion application, idempotency
detection, import insertion, class helper insertion, counter reporting — is
deterministic.

### Language coverage

The tool handles Kotlin and Java. Kotlin top-level functions and Kotlin
`object` singletons are handled like class methods, with the top-level
variant taking the per-call execution-id form. Java has neither
top-level functions nor `object` singletons, so no special handling is
required for either.

### Interface members

Interface members are handled in two ways.

An interface with two or more abstract members gets its signature edited —
`journeyId: String? = null, callerNodeId: String? = null` — and is
counted under `interface_signatures`. It is never body-instrumented: an
abstract member has no body and an interface has no class instance to hold
`_appflowExecutionId`. Implementations are instrumented as ordinary
functions, so they need the declaration to carry the same parameters.

An interface with fewer than two abstract members (or one whose member
count the graph did not record) may be implemented by a lambda, whose
parameter list cannot be changed. It is left completely untouched, and
every member whose name matches one of its methods is skipped with it —
counted under `skipped_sam_interface`. Java interface declarations are
also skipped, because Java has no default parameter values and their call
sites could not stay unchanged.

### Expression-body functions

Kotlin's `fun f() = expr` single-expression form has no `{` to attach a
body block to. The tool logs it and counts it under
`skipped_expression_body`. Wrap it in a block body first if
instrumentation is needed.

---

## Troubleshooting

### Graph not found

```
FileNotFoundError: appflow_graph.json not found for project <id>
```

The tool walks up from the current working directory looking for
`appflow-bridge/projects/<project_id>/appflow_graph.json`. Check:

- You are running from a directory whose ancestry contains
  `appflow-bridge/projects/`, or pass a `project_id` that matches a
  directory name under it.
- The graph has been generated and copied to that location.

### Many `errors` in the final report

Look in the log for lines like `Function not located: <node_id> in
<file>`. Common causes:

- The function has been renamed or removed since the graph was
  generated. Regenerate the graph.
- The function is an expression-body Kotlin function. Wrap it in a
  block body.
- The function is an overload and the tool matched a different
  occurrence. Check the log for which occurrence it located.

### Instrumentation produced a compile error

The most common cause is a call site that was not rewritten — usually
because it lives outside the worklist and targets an instrumented
function. Check whether the caller is in the log's `Instrumented` list.
If not, either add it via `--node-ids`, extend `--target-packages`, or
switch to `--mode full`.

Another common cause is a callee that was expected to be in the
worklist but was excluded by the config. Check `excluded` in the JSON
summary against the function names in the compile error.

### Idempotency check failing

If a function was manually edited to include `journeyId` and
`callerNodeId` but not the full instrumentation block, the tool may
re-instrument it. Clear the manual edits and re-run, or exclude the
function in the config.

---

## Files in this skill

```
telemetry-injection/
├── skill.yaml
├── README.md
├── telemetry_injection_config.yml
└── scripts/
    └── instrumentation_tool.py
```

The tool has no external template files, no MCP client, and no other
Python modules. It depends only on the standard library and `PyYAML`.





# AppFlow Kotlin/Java Parity Visualization

Derived from `graph-generator.gradle.kts` (graph producer) and `instrumentation_tool.py` (graph consumer). Sections: **C** pipeline, **A** per-language decision trees, **B** caller×callee matrix.

---

## C. Pipeline (where every counter lives)

```mermaid
flowchart TD
    SRC["source tree"] --> DIRS["collectSourceDirs<br/>src/main/java + kotlin, prunes build/generated/kapt"]
    DIRS --> P1["PASS 1: collectKtFile / collectJavaFile<br/>declarations, imports, synthetic lambdas, anon classes"]
    P1 --> P2["PASS 2: resolveAllCalls"]
    P2 --> INH["inheritance: INHERITS vs IMPLEMENTS"]
    P2 --> KTC["resolveKtFileCalls: CALLS / unresolved / external"]
    P2 --> JVC["resolveJavaFileCalls: CALLS / unresolved<br/>no external record for Java"]
    P2 --> LAM["pendingLambdaResolutions: CALLS from lambdas"]
    INH --> G[("graph.json")]
    KTC --> G
    JVC --> G
    LAM --> G
    G --> WL["build_worklist"]
    WL --> W1["mode: full / recursive / non-recursive<br/>expand_downstream, expand_upstream"]
    W1 --> W2["filters: excluded, generated, tool helper,<br/>SAM guard, GUARDED labels"]
    W2 --> W3["include_contained_handlers,<br/>add_interface_implementors,<br/>add_subclass_overrides"]
    W3 --> PRE["Phase 1 pre-pass classify<br/>ACTUALLY_MODIFIED_TARGETS / SKIPPED_CONTAINERS"]
    PRE --> PLAN["Phase 2 plan per file<br/>_plan_function / plan_handler / _plan_interface_signature"]
    PLAN --> HLP["helper: Kotlin = file-level telemetryNodeId,<br/>Java = class-level static"]
    HLP --> REW["plan_callee_rewrites<br/>graph-driven CALLS edges"]
    REW --> MAT["materialize: right-to-left, dedup by position"]
    MAT --> WR["Phase 3 write, all-or-nothing"]
    WR --> GR["wire_gradle_dependencies"]
    GR --> OUT["instrumented tree + COUNTERS report"]
```

---

## A.1 Classification tree: what status does a node get?

Shared pre-gates (both languages): label `close` → skip; interface branch; then `_function_skip_reason`; then body shape.

### Kotlin

```mermaid
flowchart TD
    K0["worklist node"] --> KL{"lambda node?"}
    KL -- yes --> KH["plan_handler"]
    KH --> KH1{"container in SKIPPED_CONTAINERS?"}
    KH1 -- yes --> KS0["SKIP"]
    KH1 -- no --> KH2{"logger call argument?"}
    KH2 -- yes --> KS1["SKIP"]
    KH2 -- no --> KH3{"body locatable and verified?"}
    KH3 -- no --> KS2["SKIP unverified"]
    KH3 -- yes --> KH4{"container instrumented?"}
    KH4 -- yes --> KR["HANDLER: reuse __appflowJourneyId / __appflownodeId"]
    KH4 -- no --> KN["HANDLER: self-contained, own journey id"]
    KL -- no --> KC{"label == close?"}
    KC -- yes --> KS3["SKIP"]
    KC -- no --> KI{"interface member?"}
    KI -- yes --> KI1{"declarations enabled,<br/>not sole lambda param,<br/>not already done?"}
    KI1 -- yes --> KSIG["signature: defaults = null"]
    KI1 -- no --> KS4["SKIP"]
    KI -- no --> KX{"constructor / external override /<br/>public inline / sole lambda param?"}
    KX -- yes --> KS5["SKIP"]
    KX -- no --> KB{"body form"}
    KB -- "expression body" --> KRW["signature_rewritable<br/>Java callers must be threaded"]
    KB -- "abstract" --> KSIG2["signature"]
    KB -- "block body" --> KID{"already instrumented?"}
    KID -- yes --> KS6["SKIP"]
    KID -- no --> KINS["INSTRUMENT"]
```

### Java

```mermaid
flowchart TD
    J0["worklist node"] --> JL{"lambda node?"}
    JL -- yes --> JN["NONE: Java lambdas are not collected.<br/>Anonymous classes get CONTAINS + DEFINES only,<br/>no IMPLEMENTS edge"]
    JL -- no --> JC{"label == close?"}
    JC -- yes --> JS3["SKIP"]
    JC -- no --> JI{"interface member?"}
    JI -- yes --> JS4["SKIP: no default parameter values in Java"]
    JI -- no --> JX{"constructor / external override?"}
    JX -- yes --> JS5["SKIP"]
    JX -- no --> JNA["public inline, sole lambda param: N/A in Java"]
    JNA --> JB{"body form"}
    JB -- "no block body" --> JSIG["signature"]
    JB -- "block body" --> JID{"already instrumented?"}
    JID -- yes --> JS6["SKIP"]
    JID -- no --> JINS["INSTRUMENT"]
```

**Parity rows:** constructor, `close`, external override, already-instrumented, block body = **parity**. Lambda, interface member, expression body = **asymmetric by design** (`signature_rewritable` is the DiskUtils fix).

---

## A.2 Override detection (`is_external_base_override`)

```mermaid
flowchart TD
    O0["method node"] --> O1{"override marker?<br/>Kotlin: override keyword<br/>Java: @Override"}
    O1 -- "no, Kotlin" --> OI1["INSTRUMENT: absence is definitive"]
    O1 -- "no, Java" --> OJ{"class implements an external interface<br/>AND method public, non-static, non-final?"}
    OJ -- yes --> OS1["SKIP: possible implicit override"]
    OJ -- no --> OI2["INSTRUMENT"]
    O1 -- yes --> B{"_find_base_method_id in graph?"}
    B -- found --> BW{"_base_will_be_modified?<br/>re-runs pre-pass predicates on base"}
    BW -- yes --> OI3["INSTRUMENT"]
    BW -- no --> OS2["SKIP external"]
    B -- "not found" --> SUP{"parent class has graph supertype?"}
    SUP -- no --> OS3["SKIP external<br/>Runnable.run case"]
    SUP -- yes --> LBL{"label in INSTRUMENTED_INTERFACE_MEMBER_LABELS<br/>AND declared by a supertype interface?"}
    LBL -- yes --> OI4["INSTRUMENT"]
    LBL -- no --> OS4["SKIP external"]
```

---

## A.3 Signature insertion position

```mermaid
flowchart TD
    S0["signature_param_insertion"] --> SL{"language"}
    SL -- Java --> SJ["append at END<br/>String appflowJourneyId, String appflowCallerNodeId<br/>no defaults"]
    SL -- Kotlin --> SK{"last param function-typed?<br/>after stripping @annotations"}
    SK -- yes --> SM["insert BEFORE last param<br/>keeps trailing-lambda binding"]
    SK -- no --> SE["append at END<br/>comma only if no trailing comma"]
    SM --> SD{"override or interface?"}
    SE --> SD
    SD -- "override" --> SN["no defaults, Kotlin forbids them"]
    SD -- "concrete" --> SY["String? = null defaults"]
    SD -- "interface" --> SY
```

---

## A.4 Call-site rewriting (both languages decide together)

```mermaid
flowchart TD
    R0["CALLS edge with call-site offsets"] --> R1{"target in ACTUALLY_MODIFIED_TARGETS?"}
    R1 -- no --> RX["no rewrite"]
    R1 -- yes --> R2{"already threaded?"}
    R2 -- yes --> RX
    R2 -- no --> R3{"_target_inserted_before_last_param?<br/>reads target source, Kotlin only"}
    R3 -- yes --> R4{"Kotlin caller with named args<br/>or trailing lambda?"}
    R4 -- yes --> RS["SKIP: defaults fill slot"]
    R4 -- no --> RM["MIDDLE-INSERT positional<br/>before last argument"]
    R3 -- no --> R5{"target language"}
    R5 -- java --> RP1["POSITIONAL end-append"]
    R5 -- kotlin --> R6{"caller language"}
    R6 -- kotlin --> RN["NAMED end-append"]
    R6 -- java --> RP2["POSITIONAL end-append"]
    R5 -- unknown --> R7{"Kotlin caller with top-level named arg?"}
    R7 -- yes --> RN
    R7 -- no --> RP3["POSITIONAL end-append"]
```

Uninstrumented callers use the inline-nulls variant: same shape decisions, but arguments are literal `null` (named `= null` only for Kotlin→Kotlin end-append).

---

## B. Caller × callee matrix

Rewrite shape is chosen from caller file language, callee file language, and whether the callee's last parameter is function-typed (`thread_payload`, `_target_inserted_before_last_param`, `plan_callee_rewrites`).

|  | **CALLEE = JAVA** | **CALLEE = KOTLIN** |
| --- | --- | --- |
| **CALLER = JAVA** | **JJ.** Signature: `String appflowJourneyId, String appflowCallerNodeId`, always at END, no defaults. Call site: positional end-append. | **JK.** Signature: `String?` params, `= null` unless override/interface; BEFORE last param if it is function-typed. Call site: positional end-append, or positional middle-insert before last arg. Java cannot see defaults, so the site MUST be rewritten (hence `signature_rewritable`). Resolver help: companion fallback, Java bean-getter fallback. |
| **CALLER = KOTLIN** | **KJ.** Call site: positional end-append only (named args are illegal at Java targets). Java signature never has defaults. | **KK.** Call site: NAMED end-append, or positional middle-insert if callee's last param is function-typed. Trailing-lambda and named-arg callers are SKIPPED (defaults fill the slot). Resolver help: nested-class parameter FQN. |

```mermaid
flowchart LR
    JC["Java caller"] -->|"JJ: positional, end"| JE["Java callee"]
    JC -->|"JK: positional, end or middle, must rewrite"| KE["Kotlin callee"]
    KC["Kotlin caller"] -->|"KJ: positional, end"| JE
    KC -->|"KK: named end, middle positional, or skip"| KE
```

| Cross-cutting concern (code-verified) | Cells | Where in code |
| --- | --- | --- |
| Expression-body callee is `signature_rewritable` | JK, KK | `_classify_function_for_instrumentation` |
| Companion member lookup (`Class.member` vs `Class.Companion.member`) | any class-qualified call, not Java-only | `resolveCallTargetByNameStrict` (not gated on `callerIsJava`) |
| Java bean-getter fallback (`getX()` to Kotlin `val x`) | **JK** (Java caller) | `inferReceiverType`, `PsiMethodCallExpression` branch |
| Nested-class parameter FQN | KJ, KK (Kotlin caller) | `resolveKtFunctionCalls` |
| Trailing-lambda / named-arg skip | KK | `language == "kotlin"` guards in rewriters |
| Middle-insert positional | JK, KK | `_target_inserted_before_last_param` (Kotlin targets only) |
| Named emission | KK only | `thread_payload` |
| Positional-only emission | JJ, JK, KJ | `thread_payload` |

---

## Open gaps between the Java and Kotlin implementations

Derived by reading the code paths, not from comments. Not executed; confirm with a run before fixing. Severity is my estimate of build-break or silent-miss risk.

| # | Gap | Java | Kotlin | Consequence | Sev |
| --- | --- | --- | --- | --- | --- |
| 1 | Supertype edges | `collectJavaFile` never reads extends/implements; Java anonymous `ClassNode.pendingSupertypes` is never filled | `superTypeListEntries` recorded for classes and object literals | Every Java `@Override` hits "no graph supertype" and is skipped as external. Java implementors are never pulled in by `add_interface_implementors` / `add_subclass_overrides`. A Java class implementing an edited Kotlin interface would no longer match it. | High |
| 2 | Abstract members | `span[2] < 0` gives status `signature`: signature edited, no defaults, not in `ACTUALLY_MODIFIED_TARGETS` | Same status, but `= null` defaults keep call sites compiling | Java abstract method: callers not rewritten and implementors skipped (see 1) | High |
| 3 | Object/companion bodies | inner classes resolved via `innerClasses` | `resolveKtFileCalls` / `resolveKtClassCalls` handle only `KtNamedFunction` and `KtClass` | No CALLS edges from companion or object members, so their call sites are never rewritten | High |
| 4 | Fallback scan is dead |  |  | `_fallback_scan_unthreaded_calls` has no caller. Graph edges are the only rewrite source, so gaps 1 and 3 become unrewritten sites | High |
| 5 | Helper placement | class-level static helper | file-level helper only; `class_helper_insertion` is never called for Kotlin | Emitted nodeId: Java `SimpleClass.method`; Kotlin `<pkg>.<FileStem>Kt.method` (no class name). Same-named methods in two classes of one Kotlin file collide. Execution id: Java static per class, Kotlin member shares one file-level val, Kotlin top-level is per call | Med |
| 6 | Java helper dedup | `_class_helper_queued` is per file | n/a | A second class in the same Java file gets no helper and its prologue may not compile | Med |
| 7 | Lambda double attribution | no lambda nodes | calls in a lambda get edges from container and lambda; lambdas in object literals get two parent ids | `materialize` keeps the first queued rewrite at a position, in worklist order, not deepest-first | Med |
| 8 | Guard label leak | Java interface member labels join `GUARDED_METHOD_LABELS` | any Kotlin method with the same name is left untouched | Over-skipping across languages | Med |
| 9 | Named Kotlin objects |  | `collectKtObject` records no supertypes | `object Foo : Bar` has no IMPLEMENTS edge | Med |
| 10 | Unresolved vs external | NotFound goes to `unresolved_calls`; no external records; multi-type receiver records receiver types as "candidates" | NotFound goes to `external_calls` | Java unresolved list is inflated; counters are not comparable across languages | Low |
| 11 | Constructors and `new` | constructors are nodes; `new X()` yields no USES edge | constructors are not nodes; constructor calls yield USES | Different coverage of construction | Low |
| 12 | `journeyStart` | `== null \|\| isEmpty()` | `isNullOrBlank()` | A blank id starts a journey in Kotlin only | Low |
| 13 | Emit signature | six positional `null`s hard-coded | library defaults | Library signature change breaks Java only | Low |
| 14 | Expression bodies | none | threaded but no emit | Kotlin expression-body functions are invisible in traces | Low |
| 15 | Call-site offset | `PsiMethodCallExpression` range likely includes the receiver | `KtCallExpression` is the selector only | Label search from the offset may hit an earlier same-named token in a Java chain (unverified) | Low |
| 16 | Dead paths | Java branch of `plan_handler`; code after `return out` in `_plan_callee_rewrites_inline_nulls`; counters `skipped_no_body`, `skipped_expression_body` never incremented |  | Misleading reports | Low |

### Corrections to earlier text (code contradicted it)

- Tool docstring says a class helper is inserted; for Kotlin the code inserts a file-level helper (gap 5).
- Earlier Java-lambda note claimed IMPLEMENTS edges for Java anonymous classes; the code emits none (gap 1).
- The Java bean-getter fallback is a Java-caller feature (JK), not KJ as the recommendation table had it.
- `materialize` comments say deeper nodes are processed first; the loop follows worklist order (gap 7).

---

## Ordering note

The graph generator is the **upstream cause** of many downstream classification outcomes: a missing `INHERITS`/`IMPLEMENTS` edge changes A.2, a missing `CALLS` edge means A.4 never fires, and Java has no `external_calls` records. When a parity bug appears, first find which side of the graph/tool boundary owns the missing fact.

## Testing

```bash
cd /home/d8rkl3ft/workspace/orbot-abhaya-android-deadend && bash vscode-skills/telemetry-injection/run_full_pipeline.sh 2>&1 | tee /tmp/pipeline_fg.log && PIPELINE_EXIT=${PIPESTATUS[0]} && echo "PIPELINE EXIT=$PIPELINE_EXIT" && echo '--- full log sizes (lines) ---' && wc -l /tmp/pipeline_fg.log generate.log instrumentation.log build_output.log 2>&1
```