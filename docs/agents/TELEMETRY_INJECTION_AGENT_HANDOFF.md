# HANDOFF — AppFlow JS/TS Instrumentation

**Complete onboarding for the next agent. Read top to bottom. Everything needed to continue is here.**

---

## §1 — What this project is

A **source-level, idempotent, graph-driven telemetry instrumenter** supporting three language families: Kotlin/Java, Python, and JS/TS. Each family has two cooperating layers: **telemetry** (per-function prologue emitting a trace span, plus call-site context threading) and **IPC** (carrying journey context across process/network boundaries).

**Two families are complete and verified:**
- **Kotlin/Java** — reference implementation, all phases complete
- **Python** — complete end-to-end: library, graph generator, classifier, planner, applier, IPC rewriter, pipeline, runtime verification against Tempo

**One family is mid-build:**
- **JS/TS** — graph generator, classifier, planner, planner-primitives, and applier all work. Pipeline has two unapplied fixes pending. Config + IPC tools + runtime verification remain.

**The invariant governing every decision** — *correct at every intermediate state, refuse to write when you cannot prove correctness.* A skip is better than a guess. A whole-file rollback is better than a partial write. **Idempotency is proven by byte-identity, not by inspection.**

---

## §2 — Repository topology

### Location 1 — Toolchain (`/home/d8rkl3ft/workspace/code-visualizer/skills/telemetry-injection/`)

```
javakotlin/           COMPLETE (reference)
python/               COMPLETE
javascript/           IN PROGRESS (this is your work)
  graph_generator_js.js             V8.1, working
  instrumentation_tool_js.py        Phase 1 classifier, exit 0 conflict=0
  instrumentation_planner_js.py     Phase 2 planner, 33 files / 1185 edits
  instrumentation_applier_js.py     Phase 3 applier, dry-run 33/33
  _rewriter_common_js.py            Primitives, 16/16 smoke pass
  run_pipeline_ndchess_js.sh        Pipeline, 2 bugs pending fix
  diagnostics/
    test_rewriter_common_js.py      16/16 pass
    ts_syntax_check.js              TS syntax validator
```

### Location 2 — JS/TS backend being instrumented (`/home/d8rkl3ft/workspace/ndchess/`)

- 6 files in `src/` (Cloudflare Worker endpoints)
- 25 files in `worker/src/` (Durable Object backend)
- 6 files in `packages/chesslearn/lib/` (ML inference)
- 37 tracked source files across the three scan roots
- 33 of them have instrument nodes (from the 305 instrument count)
- **Git:** `master` branch, HEAD `a89c190` "Pre Instrumentation commit"
- **Baseline tag:** `pre-instrumentation-js-20261029-174219`
- **`tsconfig.json`** present, `strict: true`, `noEmit: true`, `allowJs: true`
- **`telemetry_injection_config.yml`** — currently absent from this repo; needs creation for init wiring

### Location 3 — Python + JS monorepo (`/home/d8rkl3ft/workspace/openclaw-podman/`)

- `agent/ndchess/` — Python (COMPLETE, 40 files instrumented)
- `ndchess/chesslearn/`, `ndchess/battlescript/` — Python (COMPLETE)
- `ndchess/game-space-model/` — JS gamespace (**NOT YET SCANNED**)
- `telemetry_injection_config.yml` — shared Python+JS config (multi-language scoping not yet battle-tested)
- Two running containers: `openclaw-supervisor`, `openclaw-intern`
- Tempo at `http://localhost:3100`, Grafana at `http://localhost:3000`

---

## §3 — Current state — exactly where we stopped

### §3.1 — Session ending state

The user has:
- Committed pending work as `a89c190` "Pre Instrumentation commit"
- Created baseline tag `pre-instrumentation-js-20261029-174219`
- **Successfully run pipeline `--apply`** — wrote 33 files / 1185 edits
- **Pipeline FAILED at post-apply classifier** — 19 duplicate `_appflow_execution_id` node ids
- **Rollback failed** — `LATEST_TAG: unbound variable` — but tree was restored manually via `git checkout pre-instrumentation-js-20261029-174219 -- src worker/src packages/chesslearn/lib`
- Tree is currently **pristine** at the baseline tag
- **The graph is STALE** — still points at instrumented source (utf16 offsets up to 2071) against pristine files (utf16 length 1103). Any plan run against current graph will fail validation.

**Two fixes were delivered in the final message but were NOT confirmed applied before the session ended:**

1. **Planner fix** — remove the instance `_appflow_execution_id = new AppFlowExecutionId();` field insert, keep only the static field. The instance field was dead code (prologue reads the static field via `Foo._appflow_execution_id.forInstance(this)`), and its node id collided with the static field's id (`ts:ClassName._appflow_execution_id` × 2 per class).

2. **Pipeline full-file replacement** — added `reset_to_baseline()` at the start of every run, fixed `LATEST_TAG` → `BASELINE_TAG` (set in `preflight()`), added `--force` flag, rewrote rollback trap to call `reset_to_baseline` with `FORCE=1` implied.

**Both fixes must be applied and verified before the next run.**

### §3.2 — What "pristine" looks like

```
413 nodes / 479 CALLS / 905 external / 0 duplicates
Classifier: instrument=305, already_instrumented=0, skipped=108, conflict=0
Plan: 33 files_to_touch / 1185 total_edits
  signature_extend:           305
  prologue_insert:            258
  prologue_wrap_open:          45
  prologue_wrap_close:         45
  class_execution_id_insert:   19
  module_execution_id_insert:  18
  import_add:                  32
  call_site_thread:           463
  appflow_init_call:            0  (no ts: config entries)
```

**Every number above is verified from successful dry-runs.** If a run produces different numbers, something regressed.

---

## §4 — Immediate next steps

### Step 1 — Verify the two pending fixes landed

```bash
S=/home/d8rkl3ft/workspace/code-visualizer/skills/telemetry-injection/javascript/run_pipeline_ndchess_js.sh
P=/home/d8rkl3ft/workspace/code-visualizer/skills/telemetry-injection/javascript/instrumentation_planner_js.py

echo "═══ Fix 1 — pipeline ═══"
bash -n "$S" && echo "  bash syntax: OK"
echo -n "  LATEST_TAG (must be 0)         : "; grep -c 'LATEST_TAG' "$S"
echo -n "  reset_to_baseline() (must be ≥1): "; grep -cF 'reset_to_baseline()' "$S"
echo -n "  Stage 1 marker (must be ≥1)    : "; grep -cF 'Stage 1: reset-to-baseline' "$S"
echo -n "  --force (must be ≥1)           : "; grep -cF '--force' "$S"

echo
echo "═══ Fix 2 — planner ═══"
echo -n "  instance-field insert (must be 0): "
grep -c 'f"{indent}_appflow_execution_id = "' "$P"
echo -n "  static-field insert (must be ≥1) : "
grep -c 'f"{indent}static _appflow_execution_id = "' "$P"
python3 -m py_compile "$P" && echo "  py_compile: OK"
```

**If either fix is missing**, the full replacements are in the previous message's Fix 1 (pipeline) and Fix 2 (planner block cut). Apply them before proceeding.

### Step 2 — Regenerate graph against pristine tree

The graph is currently stale (from failed apply). This is required even if pipeline reset works, because the reset only touches source; the graph file needs regeneration.

The pipeline will handle this itself when run — its Stage 2 (`generate_graph pristine`) regenerates against the reset-to-baseline tree. So this step is implicit in Step 3.

### Step 3 — Run pipeline `--apply` (single command, no manual git)

```bash
S=/home/d8rkl3ft/workspace/code-visualizer/skills/telemetry-injection/javascript/run_pipeline_ndchess_js.sh
"$S" --apply 2>&1 | tee /tmp/apply_run_final.log | tail -70
```

**Expected success path:**

```
── Pre-flight ──
   baseline tag: pre-instrumentation-js-20261029-174219
── Reset to baseline ──
   tree clean at pre-instrumentation-js-20261029-174219
── Generate graph (pristine) ──
   nodes=413 CALLS=479 external=905 dup=0
── Classifier ──
   classifier OK
── Plan ──
   files_to_touch=33 total_edits=1185
── Applier dry-run ──
   applier_dryrun OK
── Applier APPLY (writing source) ──
   applier_apply OK
── Convergence (Stage 4.5 equivalent) ──
   source hash before:  <prefix>...
── Generate graph (post) ──
   nodes=413 CALLS=479 external=905 dup=0    ← MUST be 0 (was 19)
── Classifier ──
   post-apply classifier: instrument=0       ← MUST be 0
── Plan ──
   post-apply plan: files=0 edits=0          ← MUST be 0/0
── Applier dry-run ──
   applier_dryrun OK
   source hash after:   <prefix>...
   convergence verified — instrument=0, edits=0, source byte-identical
PIPELINE COMPLETE
  applied:    yes
```

**The load-bearing line:** `convergence verified — instrument=0, edits=0, source byte-identical`.

If it appears, the JS apply layer is proven and you move to Step 4. If any earlier stage fails, the failure names the specific defect.

### Step 4 — Post-apply verification on disk

```bash
ND=/home/d8rkl3ft/workspace/ndchess

echo "═══ tree state ═══"
git -C "$ND" status --short src worker/src packages/chesslearn/lib | head -10
echo "  (should show ~33 M lines)"

echo
echo "═══ single static field per class ═══"
grep -n 'static _appflow_execution_id = ' "$ND/worker/src/agentHub.js" | head -3
grep -c 'static _appflow_execution_id = ' "$ND/worker/src/agentHub.js"   # 1
grep -c '        _appflow_execution_id = new' "$ND/worker/src/agentHub.js"  # 0 (no instance field)

echo
echo "═══ prologue present ═══"
grep -n -B1 -A3 'emitStrictJourneyTrace' "$ND/worker/src/utils.js" | head -10
```

### Step 5 — Config + runtime library (next major phase)

After Step 3-4 succeed:

1. **Create `telemetry_injection_config.yml` in `/home/d8rkl3ft/workspace/ndchess/`** with `appflow.project_id`, `appflow.otlp_endpoint`, and `ts:` entrypoints for the top-level worker file(s). This will produce `appflow_init_call > 0` on the next pipeline run.

2. **Install `appflow-telemetry` runtime** in ndchess — either `file:` reference to `/home/d8rkl3ft/workspace/code-visualizer/instrumentation_libraries/javascript/appflow-telemetry` (for dev) or `npm install appflow-telemetry` (production).

3. **Runtime smoke** — emit a span, verify it lands in Tempo. The prologues will crash at import time until the runtime is installed (`import { AppFlowTelemetry } from 'appflow-telemetry'` fails). This is expected — the pipeline apply is source-level only; runtime is separate.

### Step 6 — IPC tools (remaining JS build)

- `ipc_detect_js.py`, `ipc_plan_js.py`, `ipc_rewriter_js.py` — port from Python equivalents
- `catalog/transports_js.yaml`, `detection_hints_js.yaml`, `origins_js.yaml` — from handoff §7 Step 6
- Pipeline integration: IPC detect → plan → dry-run → apply → convergence

### Step 7 — Runtime verification

Full end-to-end — instrumented ndchess emits spans that reach Tempo with correct `appflow.*` attributes and journey chains. Compare against Python family's verified behavior on `openclaw-podman`.

---

## §5 — Diagnostic method (no assumptions)

These are the discipline rules that made this session converge. **Follow them exactly.** Every one was learned from a costly mistake.

### Rule 1 — Read the actual bytes, not the intended design

Every wrong diagnosis this session came from reasoning about source shape instead of reading it. Specific failures:

- Concluded config section "was gone" from garbled paste output — the file was fine
- Concluded "54 CALLS misses" were resolver bugs — they were stale-graph artifacts
- Concluded `_appflow_execution_id` field should be two fields per handoff §13.1 — the instance field was dead code
- Concluded `${...}` markers were needed based on a hypothesis rather than testing the character heuristic — the character heuristic broke on a local-variable case, which is why `${...}` became the fix

**Do not patch anything without first running a diagnostic that names the exact failing line.** If you think "it's probably X," stop and design a diagnostic to prove or disprove X first.

### Rule 2 — Every counter is a hypothesis

- `V1=1` (source-file FQN externals) did not mean 1 failure — it meant 1 *visible* failure; 33 were hidden because they emit with bare-name FQN not source-path FQN.
- `54/479 CALLS misses` did not mean resolver bug — end_offset check proved 33 files were stale by ~3800 chars.
- `19 duplicate node ids` did not mean one bug — it meant 2 fields per class × 19 classes, one of which was dead code.

**Group counters by cause before drawing conclusions.** When you add a new counter, ask: *what are all possible outputs, and what does each rule out?*

### Rule 3 — Refuse to write when you cannot prove correctness

The applier `compile()`s (Python) or `node --check`/`ts.transpileModule` (JS) every file before writing any file. The rewriter verifies every site is plannable before writing any file. All-or-nothing at every stage. A partial write leaves the tree in a state neither the plan nor the classifier can reason about.

### Rule 4 — Verify by convergence, not inspection

A second pipeline run must produce zero writes. "The plan returns zero" is not enough — "the plan returns zero AND the source hash is byte-identical" is the verification. That's what Stage 4.5 (Python) / convergence stage (JS) does.

### Rule 5 — Test arithmetic errors are real; read the code first

Two of three failing smoke tests in the Python session were test-arithmetic errors, not library bugs. One real library bug was the `_find_call_parens` regex rejecting `.` in `foo.method(` — that was a library bug and the test was right.

When a test fails, read the actual assertion and the actual code before deciding which is wrong.

### Rule 6 — Verify markers with the right grep

- `grep -cF` for **fixed strings** — required when pattern contains `$`, `(`, `)`, `[`, `]`, `{`, `}`, `.`, `*`, `+`, `?`, `|`, or any shell metacharacter
- `grep -cE` for **extended regex** — only when you need alternation, anchors, or grouping
- `grep -c` (BRE) — rarely the right choice; use `-F` or `-E` explicitly

This session lost cycles on `grep -cE 'v.startswith("${")'` failing because `\$` inside double quotes became `$`, triggering bash parameter expansion; and on `grep -cE 'if _is_device_expr(device_expr):'` failing because `(` and `)` are regex groups.

**If a "marker missing" result doesn't match expectation**, verify with `grep -F` before assuming the code is absent.

### Rule 7 — Shell heredoc corruption is a real failure mode

When delivering a file for the user to save, `cat > path << 'EOF' ... EOF` is the most reliable form. Plain text delivery through the chat interface has a real chance of the file starting with `J=/home/...` (from adjacent shell commands bleeding in), or ending truncated.

**If a delivered file fails to parse or execute**, `head -3 path` and `wc -l path` reveal corruption in seconds.

**Best practice this session converged on:** write JS files via Python heredoc (`python3 - << 'PYEOF' ... content = r"""...""" ... PYEOF`), not via bash heredoc. Python's triple-quoted strings are immune to the corruption mode that bit the JS checker.

### Rule 8 — Isolate changes; revert and retry

The JS resolver was modified four times (v4–v7) without a diagnostic naming the actual failure. Each patch was a guess at source shape. When count didn't move, the next iteration should have started from actual bytes. Only v8, backed by a `dbg` trace showing `Path2 candidate=... present=false`, moved the count from 134 → 1.

**Before the next patch, run the previous patch's verification.**

### Rule 9 — Delivery discipline for diagnostics

When you ask the user to run a command, the command must:
- Be a **single, pasteable block**
- Read **one file** or **one graph field** at a time
- Print **labelled output** — every line self-describing
- **Not require the user to interpret** — you read the raw output and name the diagnosis

Bad: "run this script and see what happens."
Good: "run this script. If line 3 says `present=false`, the fix is X. If it says `present=true`, the fix is Y."

### Rule 10 — The pipeline is the entry point, not a manual sequence

Every manual `git checkout`, `graph regen`, `classifier`, `planner`, `applier dry-run` you ask the user to run separately is what the pipeline should be doing. **Fix the pipeline's reset-to-baseline stage, not the individual run.** Two failed apply runs happened this session because the pipeline did not reset at start; each required a manual follow-up.

**The user's stated expectation:** "the pipeline should reset the repo at the start and run the process."

---

## §6 — Delivery discipline for fixes

Every code change MUST be delivered as **complete unabridged functions** or **whole files**. Not snippets, not "cut from X through Y" without exact boundaries, not "add this line."

### Delivery format

**Whole-file replacement:**
- Save-to header: `**Save to: <absolute path>**`
- Full file content in a single code block, unabridged
- Verification block after (markers, syntax check, import check)

**Function replacement:**
- Save-to header
- Explicit cut boundaries: quote the **exact first line** and **exact last line** of the function being replaced
- Complete unabridged replacement function
- Note any other functions/classes that must change
- Verification block

**Block replacement inside a function** (only when the containing function is >300 lines and only the block is changing):
- Save-to header
- Exact first and last line of the block
- Complete unabridged replacement block
- Note: This is discouraged. Prefer function replacement or whole file.

### What NOT to deliver

- "Add this line after X"
- "Cut from `function name(` through `}`" (ambiguous — which `}`?)
- Snippets that omit imports or surrounding context
- "Apply the changes from earlier" — always re-deliver, even if unchanged
- Files with comments saying "if `import re` is missing, add it" — **the file must include `import re`**

### Verification block after every delivery

Every delivered file must come with a verification block that:
1. Confirms the file exists (`wc -l`)
2. Confirms it parses (`py_compile` / `node --check`)
3. Confirms imports resolve (`python -c "import module"`)
4. **Calls every public primitive once** (catches module-level `NameError` — `import re` bug class)
5. Runs a smoke test where one exists
6. Greps for structural markers using `grep -cF` not `grep -cE`

If verification fails, the failure names the fix. Do not proceed.

### When a delivered file fails to land

The failure message will name the exact symptom. Diagnose in this order:

| Symptom | Cause | Fix |
|---|---|---|
| `SyntaxError: Invalid regular expression flags` at line 1 | Bash heredoc corruption — file starts with `J=/home/...` | Rewrite via Python heredoc |
| `ModuleNotFoundError` | Missing import in delivered file | Add import to file, re-deliver full file |
| `NameError: name 'X' is not defined` at first call | `import re` class — file parses but is missing module-level name | Add import, re-deliver |
| `AttributeError: 'NoneType' object has no attribute 'get'` | Guard missing on optional path | Add guard, re-deliver |
| Marker grep returns 0 when expected 1 | Shell metacharacter escaping | Re-grep with `grep -F` |

---

## §7 — Catalog of bugs fixed this session

For reference — the specific shapes that have already been debugged. If you see these symptoms, you're rediscovering a known fix.

### Graph generator (JS)

| Bug | Symptom | Fix |
|---|---|---|
| Forward-reference AST walk missing | V1=134 source-file FQN externals | Path 2/Path 3 in `resolvePropertyAccessMethod` now AST-walk class members to confirm existence; returns `classId.methodName` deterministically |
| `resolveModuleName` scan-root collision | Duplicate MODULE id (`ts:ndimensional_chess` × 2) | Base module name on `pr.packageDir` not `pr.scanDir` so distinct scan roots produce distinct module ids |

### Classifier (JS)

| Bug | Symptom | Fix |
|---|---|---|
| Stale-offsets check window too narrow | `csvEscape` classified as `stale_offsets` | Check window `[start-300, end+500]` — label appears before `start` for `const NAME = arrow` shapes |

### Planner (JS)

| Bug | Symptom | Fix |
|---|---|---|
| Instance + static `_appflow_execution_id` field | 19 duplicate node ids (`ts:ClassName._appflow_execution_id` × 2) | Emit only the static field. Prologue reads static; instance field was dead code. |
| Config validator family filter | `py:` entries in shared config caused `must start with 'ts:'` error | Filter to `ts:` prefix before validating |

### Planner primitives (JS)

| Bug | Symptom | Fix |
|---|---|---|
| Missing `import re` | `NameError` in `_args_already_threaded` at runtime | Add `import re` to file |

### Applier (JS)

| Bug | Symptom | Fix |
|---|---|---|
| `ts_syntax_check.js` corrupt from bash heredoc | `SyntaxError: Invalid regular expression flags` at line 1 | Rewrite via Python heredoc |

### Pipeline (JS)

| Bug | Symptom | Fix |
|---|---|---|
| `LATEST_TAG: unbound variable` in rollback | Rollback trap crashes; no git reset happens | Use `BASELINE_TAG` set in `preflight()`, not undefined `LATEST_TAG` |
| No reset-to-baseline at start | Every apply requires manual `git checkout` first | Add `reset_to_baseline()` at start of `main()`, reuse in trap |
| Dirty-tree check missing before apply | Apply runs over uncommitted changes | Refuse unless `--force` or clean |

### Python family (all fixed and verified)

Same class of bugs as JS (forward-reference resolution, `LATEST_TAG` rollback, `import_add` gating) plus Python-specific:
- Lazy init → synchronous init (Kotlin-style)
- `NoOpTracer` fallback (not global-provider fallback)
- `DEFAULT_LANE`/`DEFAULT_PHASE` → `""` not `"DEVICE"`/`"active"`
- `adb_serial` removed entirely (invalid for Python)
- `${...}` marker for `device_id` expression vs literal
- Trailer path: `_appflow_telemetry` → `appflow_telemetry._wire`, AST-based recv detection, `recv_into` refuses

---

## §8 — Locked decisions (canonical, do not relitigate)

### Initialization

- **Sync init at app startup, before any instrumented function runs.** No lazy init in any family. Kotlin uses `androidx.startup.Initializer`; JS uses `_appflow_init.js` imported first; Python uses explicit `AppFlowTelemetry.initialize()` at entry.
- **No env var reads in emitted code.** Values come from `telemetry_injection_config.yml` literals. `${...}` markers distinguish expressions from literals.
- **Missing `project_id` or `otlp_endpoint` → `ValueError`.** No defaults in the library.
- **`project_id`** is the canonical identifier (not `project_name`). Renamed throughout.
- **`adb_serial`** is Android-only. Removed from Python. Python must not have this concept.
- **LANE / PHASE are pass-through.** Default `""`. Non-empty values pass through verbatim. `??` not `||` in JS; `or` in Python is acceptable because both are string-typed.
- **Repeat `initialize()` is idempotent.** Device ID / adb_serial may refresh; endpoint / exporter / processor are sticky from first call.

### Config file

- `appflow.project_id` (string) — required, top-level
- `appflow.otlp_endpoint` (string) — required, top-level
- `appflow.entrypoints[]` — list of `{fqn, device_id, anchor_callee_fqn?, anchor_call_ordinal?, lane?, phase?}`
- `device_id` supports `${...}` for expression, plain string for literal
- `anchor_callee_fqn` required when `device_id` is an expression referencing locals
- Anchor-edge placement uses module prefix + callee FQN to find CALLS edge; inserts init after `call_site_end_offset`
- Config is shared across language families; tools filter by node-id prefix (`py:`, `ts:`, `kt:`)

### Emitted code

- **JS prologue:** `const __appflow_node_id = "...";` + `AppFlowTelemetry.emitStrictJourneyTrace({...})` object literal
- **JS exec-id:** `Foo._appflow_execution_id.forInstance(this)` (instance), `.forClass(Foo)` (static), `_appflow_execution_id` (module function)
- **JS signature:** `appflowJourneyId?: string | null, appflowCallerNodeId?: string | null` for `.ts`; `= null` for `.js`
- **JS threading:** positional — `(..., __appflow_journey_id, __appflow_node_id)`
- **Class body:** ONE static field only: `static _appflow_execution_id = new AppFlowExecutionId();` (no instance field)
- **Python prologue:** `__appflow_node_id = "..."` + `AppFlowTelemetry.emit_strict_journey_trace(...)` positional call

### Offset unit

- **JS/TS graph emits UTF-16** (native to TypeScript API). Consumers translate via `utf16_to_index` before slicing. `assert_utf16_graph` rejects `codepoint` graphs as `ValueError`.
- **Python graph emits code-point.** Direct slicing `text[start:end]` works.
- **Kotlin/Java emits UTF-16.** Same `utf16_to_index` pattern.

### Materialize / edit application

- **Three-part dedup key** `(start, end, payload)` — load-bearing. Two edits at same offset with different payloads both apply; identical triples collapse.
- **Descending start order.** Same-offset edits applied in list order — later list entries end up leftmost in final text (because each insertion pushes prior content right).

### Wire format

- **Byte-identical to Kotlin `AppFlowPacketTrailer`.** Any change requires coordinating all three families.
- **Canonical wire keys** (camelCase): `appflow.journeyId`, `appflow.callerNodeId`
- **Canonical headers:** `X-Appflow-Journey-Id`, `X-Appflow-Caller-Node-Id`

### Pipeline

- **Default = dry-run.** `--apply` required to write.
- **Reset-to-baseline at start of every run.** Pipeline handles this; no manual git sequences.
- **Stage 4.5 byte-identity is mandatory.** Convergence = plan returns 0 AND source hash unchanged.
- **Auto-reset on any post-apply failure.** Trap resets to baseline tag in same invocation.

---

## §9 — Outstanding items

### Pending (must complete before declaring JS apply done)

1. **Verify the two pending fixes landed** — pipeline `reset_to_baseline` + planner single static field
2. **Run pipeline `--apply`** — target: `convergence verified — instrument=0, edits=0, source byte-identical`

### Config + runtime (next phase)

3. **Create `telemetry_injection_config.yml` in ndchess** with `ts:` entrypoints. Needs `appflow.project_id` and `appflow.otlp_endpoint` at minimum. `device_id` — either literal or `${...}` expression (e.g. `${process.env.WORKER_ID}`). `anchor_callee_fqn` if device_id references locals.
4. **Install `appflow-telemetry` runtime in ndchess** — `file:` reference during dev, `npm install` for production
5. **Runtime smoke** — emit span, verify Tempo receives

### IPC tools (second layer)

6. **`ipc_detect_js.py`** — port from `ipc_detect_python.py`; catalog `transports_js.yaml`, `detection_hints_js.yaml`, `origins_js.yaml` from handoff §7
7. **`ipc_plan_js.py`** — port from `ipc_plan_python.py`; handle `endpoint_external` role for cross-language boundaries
8. **`ipc_rewriter_js.py`** — port from `ipc_rewriter_python.py`; JS-specific: `{ ...old, ...new }` spread (never `Object.assign` — it mutates)

### Multi-language config

9. **Enforce §6 from handoff** — skip-unknown on catalog lookup, append-only splice, `endpoint_external` dedupe by `(family, medium)` pair, node-id prefix selectors. Both Python and JS tools must do this. Currently partially implemented; not battle-tested.

### Runtime verification

10. **Live gameplay traces** — instrumented ndchess emits spans that reach Tempo with correct attributes and journey chains, comparable to Python's verified behavior

### openclaw-podman `ndchess/game-space-model/`

11. **JS gamespace not yet scanned** — shares config with Python family. Requires either two-graph approach (recommended, handoff §6.5) or merged graph (deferred).

---

## §10 — Environment / tools

- **Tool Python:** `/home/d8rkl3ft/workspace/code-visualizer/.venv/bin/python` (has `opentelemetry`, `yaml`, `libcst`, `jedi`)
- **Node:** system node 22.23.3
- **TypeScript:** `/home/d8rkl3ft/workspace/code-visualizer/skills/telemetry-injection/javascript/node_modules/typescript` (default for JS applier — Option B)
- **Optional TypeScript override:** `--typescript-path <project>/node_modules/typescript` (Option A)
- **Repo git:** `bitbucket.org:dreadstar42/ndchess.git`, master branch
- **Containers:** `openclaw-supervisor` and `openclaw-intern` in podman
- **Tempo:** `http://localhost:3100`, **Grafana:** `http://localhost:3000`

### Essential commands

```bash
# Graph regen (standalone)
node /home/d8rkl3ft/workspace/code-visualizer/skills/telemetry-injection/javascript/graph_generator_js.js \
    --root /home/d8rkl3ft/workspace/ndchess \
    --tsconfig /home/d8rkl3ft/workspace/ndchess/tsconfig.json \
    --scan src --scan worker/src --scan packages/chesslearn/lib \
    --exclude '**/node_modules/**' --exclude '**/tests/**' \
    --exclude '**/frontend/**' --exclude '**/dist/**' \
    --out /home/d8rkl3ft/workspace/ndchess/build/reports/graph/graph.json

# Classifier (standalone)
/home/d8rkl3ft/workspace/code-visualizer/.venv/bin/python \
    /home/d8rkl3ft/workspace/code-visualizer/skills/telemetry-injection/javascript/instrumentation_tool_js.py \
    --graph /home/d8rkl3ft/workspace/ndchess/build/reports/graph/graph.json

# Planner (standalone)
/home/d8rkl3ft/workspace/code-visualizer/.venv/bin/python \
    /home/d8rkl3ft/workspace/code-visualizer/skills/telemetry-injection/javascript/instrumentation_planner_js.py \
    --graph /home/d8rkl3ft/workspace/ndchess/build/reports/graph/graph.json \
    --out /home/d8rkl3ft/workspace/ndchess/build/reports/instrumentation/plan.json

# Applier (standalone dry-run)
/home/d8rkl3ft/workspace/code-visualizer/.venv/bin/python \
    /home/d8rkl3ft/workspace/code-visualizer/skills/telemetry-injection/javascript/instrumentation_applier_js.py \
    --plan /home/d8rkl3ft/workspace/ndchess/build/reports/instrumentation/plan.json

# Applier (apply)
/home/d8rkl3ft/workspace/code-visualizer/.venv/bin/python \
    /home/d8rkl3ft/workspace/code-visualizer/skills/telemetry-injection/javascript/instrumentation_applier_js.py \
    --plan /home/d8rkl3ft/workspace/ndchess/build/reports/instrumentation/plan.json \
    --apply

# Pipeline (preferred — does all of the above)
/home/d8rkl3ft/workspace/code-visualizer/skills/telemetry-injection/javascript/run_pipeline_ndchess_js.sh --apply

# Primitives smoke test
/home/d8rkl3ft/workspace/code-visualizer/.venv/bin/python \
    /home/d8rkl3ft/workspace/code-visualizer/skills/telemetry-injection/javascript/diagnostics/test_rewriter_common_js.py
```

### Essential jq patterns

```bash
# Count CALLS edges
jq '[.edges[] | select(.type == "CALLS")] | length' "$GRAPH"

# Duplicate node ids
jq -r '[.nodes[].id] | group_by(.) | map(select(length > 1)) | length' "$GRAPH"

# Nodes with duplicate id
jq -r '.nodes[] | select(.id == "ts:X") | {id, type, source_file: .popup.source_file}' "$GRAPH"

# CALLS edges from a specific source
jq -r '.edges[] | select(.type == "CALLS" and .source == "ts:X") | .target' "$GRAPH"

# Edges targeting a specific node with offsets
jq -c '.edges[] | select(.type == "CALLS" and .target == "ts:X") | {source, target, call_site_start_offset, call_site_end_offset}' "$GRAPH"
```

---

## §11 — Test pipeline requirement

**The user's stated requirement (2026-10-29):** "we must have a test pipeline created for the ndchess project on which we are testing the javascript instrumentation before we test anything that could change the project files."

The pipeline (`run_pipeline_ndchess_js.sh`) **is** the test pipeline. It runs:
- Dry-run by default (nothing written)
- `--apply` for full apply
- `--force` to discard uncommitted changes
- Convergence check on any successful apply

**Do not build ad-hoc manual test sequences.** Use the pipeline. If a manual step is needed, fix the pipeline.

---

## §12 — Reference documents

Read these (if available in the workspace):

1. **`HANDOFF PROMPT — AppFlow Telemetry (Kotlin/Java).txt`** — reference Kotlin/Java implementation, wire format, locked decisions, IPC payload kinds. Source of truth for anything this doc doesn't cover.
2. **`HANDOFF PROMPT — AppFlow Telemetry + IPC Instrumentation.txt`** (this file's predecessor) — includes all original §1-§18 structure
3. **`HANDOFF PROMPT — Precision Instrumentation for Python and JavaScript.txt`** (if present) — the method is language-independent, §§1-7
4. Python family reference: `/home/d8rkl3ft/workspace/code-visualizer/skills/telemetry-injection/python/` — read these before porting to JS
5. Kotlin family reference: `/home/d8rkl3ft/workspace/code-visualizer/skills/telemetry-injection/javakotlin/scripts/`

---

## §13 — Recommended continuation order

**Immediate:**

1. Run §4 Step 1 diagnostic — verify two pending fixes landed
2. If missing, apply both fixes (from previous message — pipeline full-file replacement, planner block cut)
3. Run §4 Step 3 — `$S --apply`, read output
4. If `convergence verified` appears → §4 Step 4 disk verification → §4 Step 5 config + runtime
5. If failure → read failure message, use §5 diagnostic method, name the exact defect before patching

**After apply is proven:**

6. Config creation + runtime library install + runtime smoke
7. IPC tools (3 Python-port deliveries)
8. Catalog files
9. Pipeline IPC integration
10. Runtime verification against Tempo

**Do not build §6 IPC tools until §4 apply is proven.** The apply-layer bug (instance field) would need to be fixed before IPC anyway, since IPC depends on top of telemetry being solid.

---

## §14 — One sentence to keep in mind

**Read the actual bytes before diagnosing; refuse to write when you cannot prove correctness; verify by byte-identity, not inspection; the pipeline is the test harness, not a convenience wrapper.**

You have everything you need. **Start at §4 Step 1.**