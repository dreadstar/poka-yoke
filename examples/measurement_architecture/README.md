Here is a complete, off-the-shelf Compose bundle for the **EFC Trial Measurement Architecture** using standard third-party components—isolated from your application observability stack (`Tempo`, `Prometheus`, `Grafana`) so measurement sits cleanly outside the system being tested.

It consists of four files:

1.  `compose.measurement.yml` — Runs **LiteLLM** (harness-independent LLM gateway), **OpenTelemetry Collector Contrib** (normalizes `gen_ai.*` spans/metrics, strips prompt/code content attributes, and routes signals), and **Arize Phoenix** (self-hosted trace/span store for closure-type, MCP, and multi-agent trajectory inspection), plus exports Prometheus metrics for your existing Prometheus/Grafana instance.
2.  `litellm_config.yaml` — Configures provider routing, Prometheus metrics, and OpenTelemetry v2 (`gen_ai.*` semantic conventions) without payload logging.
3.  `otel-collector-config.yaml` — Receives OTLP directly from IDEs/harnesses (Claude Code, Cursor, Copilot) and LiteLLM, drops prompt/completion content attributes (`gen_ai.prompt`, `gen_ai.completion`, `gen_ai.input.messages`, `gen_ai.output.messages`) to guarantee zero IP leakage, fans out traces to Phoenix (and optionally Tempo), and exposes a Prometheus scrape endpoint for token-pool metrics (`K1`, `K24`, `K25`).
4.  `.env.example` — Environment variables for API keys and trial metadata tags.

### Wiring Your Harnesses & Existing Prometheus/Grafana

-   **Ports & Host Coexistence:** All host ports (`4000`, `4001`, `6006`, `14317`, `14318`, `18889`) avoid collisions with your existing Grafana (`3000`), Tempo (`3100`/`4317`), and Prometheus (`9090`).
-   **IDE & Agent Harnesses (Claude Code / Cursor / Copilot / Multi-Agent Runners):**
    
    -   Point model API base URLs to `http://localhost:4000` (with headers or resource attributes tagging `efc.lane=ide` vs. `efc.lane=multi_agent` and `efc.pool=dev_trial` vs. `efc.pool=ci_automation`).
    -   Point native harness OTel exporters to `http://localhost:14318` (OTLP/HTTP) or `http://localhost:14317` (OTLP/gRPC) with content capture disabled.
-   **Prometheus Scrape Targets:** Add two scrape jobs to your existing Prometheus config:
    
    -   `localhost:18889` — normalized OTel GenAI metrics (`gen_ai.client.token.usage`, `gen_ai.response.finish_reasons`, `gen_ai.invoke_agent.tool_calls`, `gen_ai.invoke_agent.inference_calls`).
    -   `localhost:4001` — LiteLLM gateway token and latency metrics (`litellm_input_tokens_metric`, `litellm_output_tokens_metric`, `litellm_input_cached_tokens_metric`).
-   **Independent Analyst Verification:** `./trial-ledger-export/events.jsonl` writes an append-only, content-stripped OTLP JSONL archive that a partner analyst can independently audit alongside the Phoenix UI (`http://localhost:6006`).