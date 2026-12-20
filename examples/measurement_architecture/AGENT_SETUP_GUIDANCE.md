You are configuring this local AI development environment to emit non-intrusive, content-stripped OpenTelemetry and LLM gateway telemetry to the local EFC Trial Measurement Stack (`LiteLLM` on `http://localhost:4000`, `OTel Collector` on `http://localhost:14318` HTTP / `http://localhost:14317` gRPC, and `Langfuse` on `http://localhost:3005`).

Your objective is to wire all AI coding agent activity in this workspace so every session, turn, MCP call, and sub-agent run is automatically tagged by **project**, **git branch**, **base/head commit SHA**, **execution lane**, and **token pool**—enabling correlated code-diff and outcome analysis without capturing raw prompt or source-code content.

### Strict Rules
1. **Zero Content Capture:** Never enable prompt, completion, or source-code payload logging in OTel or proxy settings. Emit metadata, token categories (input, output, cache read/write, reasoning), tool names/targets (hashed or relative path only), and `finish_reasons`.
2. **Do Not Modify Target Application Code:** Only update workspace/IDE/harness/git-hook configuration files (or `.env` / shell wrapper configs), never the partner's application source logic.
3. **Preserve Existing Settings:** Merge into existing `.vscode/settings.json`, `.claude/settings.json`, `.cursor/`, or `.git/hooks/` files without overwriting unrelated user configuration.
4. **Verify Live Ingestion:** After wiring, run a lightweight metadata-only verification check and confirm spans arrive in `http://localhost:14318` / `http://localhost:3005` with all required tags.

---

### Step 1: Discover the Local Environment & Git Context
Inspect the current workspace and detect:
1. **Git Metadata:**
   - `PROJECT_NAME`: repository root directory name or git remote repo slug (e.g., `my-service`).
   - `BRANCH_NAME`: current `git rev-parse --abbrev-ref HEAD`.
   - `COMMIT_SHA`: current `git rev-parse --short HEAD`.
   - `TASK_ID`: extract `<task-id>` if branch matches `trial/<task-id>/<slug>`, otherwise `"unassigned"`.
2. **Active Harnesses & Lanes Present:**
   - **IDE Lane (`efc.lane=ide`):** VS Code / GitHub Copilot, Claude Code, Cursor, Cline, or other IDE agent extensions.
   - **Multi-Agent / CLI Lane (`efc.lane=multi_agent`):** Local agent orchestrators, sub-agent runners, scripts, or CI/eval harnesses (tag CI/eval runners as `efc.pool=ci_automation`; tag interactive/dev agent work as `efc.pool=dev_trial`).
3. **Endpoint Reachability:** Check that `http://localhost:14318` (OTel Collector) and `http://localhost:4000` (LiteLLM Gateway, if used) are reachable.

---

### Step 2: Configure Dynamic Git Tagging (`project`, `branch`, `commit`)
Create or update a lightweight, non-destructive helper script `.efc/telemetry-env.sh` (and add `.efc/` to `.git/info/exclude` so the repo stays clean) that computes current Git context dynamically whenever an agent or hook launches:

```bash
#!/usr/bin/env bash
export EFC_PROJECT="$(basename "$(git rev-parse --show-toplevel 2>/dev/null || pwd)")"
export EFC_BRANCH="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo 'no-git')"
export EFC_COMMIT="$(git rev-parse --short HEAD 2>/dev/null || echo 'no-commit')"
export EFC_LANE="${EFC_LANE:-ide}"
export EFC_POOL="${EFC_POOL:-dev_trial}"
export EFC_TASK_ID="$(echo "$EFC_BRANCH" | sed -n 's|^trial/\([^/]*\)/.*|\1|p')"
export EFC_TASK_ID="${EFC_TASK_ID:-unassigned}"

# Standard OpenTelemetry GenAI & Collector Resource Attributes (content capture strictly off)
export OTEL_EXPORTER_OTLP_ENDPOINT="http://localhost:14318"
export OTEL_EXPORTER_OTLP_PROTOCOL="http/protobuf"
export OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT="false"
export OTEL_RESOURCE_ATTRIBUTES="efc.project=${EFC_PROJECT},efc.branch=${EFC_BRANCH},efc.commit=${EFC_COMMIT},efc.lane=${EFC_LANE},efc.pool=${EFC_POOL},efc.task_id=${EFC_TASK_ID},langfuse.session.id=${EFC_PROJECT}:${EFC_BRANCH}"

```

Also install/append lightweight `post-checkout` and `post-commit` hooks in `.git/hooks/` (preserving any existing hooks) that refresh `.efc/current-context.json` (`project`, `branch`, `commit`, `timestamp`) on every branch switch and commit so long-running IDE sessions stay correlated with the exact commit SHA.

### Step 3: Wire Detected IDE & Agentic Harnesses

For each harness detected in Step 1, apply the corresponding wiring:

1.  **Claude Code:**
    
    -   Enable OpenTelemetry export (`CLAUDE_CODE_ENABLE_TELEMETRY=1`) pointing to `http://localhost:14318` (`OTEL_METRICS_EXPORTER=otlp`, `OTEL_LOGS_EXPORTER=otlp`, `OTEL_TRACES_EXPORTER=otlp`) with prompt logging disabled (`OTEL_LOG_USER_PROMPTS=0`).
    -   If routing through LiteLLM Gateway (`http://localhost:4000`), set `ANTHROPIC_BASE_URL=http://localhost:4000` and forward `x-efc-project`, `x-efc-branch`, `x-efc-commit`, `x-efc-lane`, and `x-efc-pool` headers.
    -   Add a lightweight hook in `.claude/settings.local.json` that reads `.efc/current-context.json` on session/tool events so branch and commit changes mid-session are reflected.
2.  **VS Code / GitHub Copilot:**
    
    -   Merge into `.vscode/settings.json`:
        
        -   `"github.copilot.chat.otel.enabled": true`
        -   `"github.copilot.chat.otel.exporterType": "otlp-http"`
        -   `"github.copilot.chat.otel.otlpEndpoint": "http://localhost:14318"`
        -   `"github.copilot.chat.otel.captureContent": false`
3.  **Cursor:**
    
    -   Configure OTel export to `http://localhost:14318` with content capture disabled, and add a lightweight lifecycle hook in `.cursor/hooks.json` that attaches `efc.project`, `efc.branch`, `efc.commit`, and `efc.lane=ide` from `.efc/current-context.json`.
4.  **Multi-Agent / Python / Node / MCP Orchestrators:**
    
    -   Source `.efc/telemetry-env.sh` in the runner entrypoint or `.env`, set `efc.lane=multi_agent` (and `efc.pool=ci_automation` if running in CI/evals), route OpenAI/Anthropic/Gemini SDK base URLs to `http://localhost:4000/v1` with `x-efc-*` headers, and propagate `OTEL_RESOURCE_ATTRIBUTES` to child MCP servers.

### Step 4: Verify & Report

1.  Trigger a single test span or verify collector receipt (`./trial-ledger-export/events.jsonl` or `http://localhost:3005`) showing:
    
    -   `efc.project`, `efc.branch`, `efc.commit`, `efc.lane`, and `efc.pool` populated accurately.
    -   `gen_ai.usage.input_tokens`, `gen_ai.usage.output_tokens`, and (when applicable) `gen_ai.usage.reasoning.output_tokens` / cache tokens present as integers.
    -   Zero `gen_ai.prompt` / `gen_ai.completion` / message body fields present.
2.  Output a concise summary table of every file created or modified, the active `project` / `branch` / `commit` tags verified, and any manual IDE reload step required.