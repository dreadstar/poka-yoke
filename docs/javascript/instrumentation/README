# What this means for actual consumers

**In a Node 18+ ESM project:**

javascript

Copy

Download

// ESM project — no config
import { AppFlowTelemetry } from 'appflow-telemetry';

**In a Node 18+ CommonJS project:**

javascript

Copy

Download

// CJS project — no config
const { AppFlowTelemetry } \= require('appflow-telemetry');

**In a Cloudflare Worker (ESM module syntax):**

javascript

Copy

Download

// wrangler.toml: main = "worker/src/index.js"
import { AppFlowTelemetry } from 'appflow-telemetry';

**In a Node 14–16 legacy project** — `require` resolves via `exports.require` or falls back to top-level `main` if `exports` is unsupported. Works.

**TypeScript consumers** — the `.d.ts` files drive autocomplete in both `.ts` and plain-`.js` projects (VSCode reads `exports.types` automatically).


## Required startup pattern (documented in the file header, and in the delivery below)

javascript

Copy

Download

// worker/src/\_appflow\_init.js  (or index.js for Node)
import { AppFlowTelemetry } from 'appflow-telemetry';
AppFlowTelemetry.initialize({
    projectName: 'ndimensional-chess',
    otlpEndpoint: 'http://tempo:4318/v1/traces',
    processor: 'simple',   // 'pacing' for long-running Node services
});
// worker/src/index.js
import './\_appflow\_init.js';   // MUST be the first import
import { handleRequest } from './handler.js';

**Why first import is mandatory:** ESM hoists all imports and runs them in source order before the importing module's own body executes. If `handler.js` (or any module it imports) has a top-level statement that triggers a prologue — e.g. `export const app = createApp()` where `createApp` is instrumented — that prologue runs during the import of `handler.js`. Without `_appflow_init.js` imported first, that span is created before initialization.

The instrumenter guarantees no emit at module-load _from its own generated code_ (prologues go inside function bodies). But it cannot prevent a user from calling an instrumented function at top level. So the pattern is: **init module first, then everything else**.