# Graph Schema Guide

This document describes the JSON graph emitted by `graph-generator.gradle.kts`. It is the authoritative reference for the visualization layer and the telemetry ingestion pipeline. Every field that appears in the JSON is defined here, along with its semantic meaning and the intended way for downstream tooling to consume it.

---

## 1. Purpose and top-level shape

The graph is a syntactic call graph of the project's Kotlin and Java sources, produced by two passes: a collection pass that walks declarations and imports, and a resolution pass that attempts to link call sites to declared targets. It is deliberately conservative — a call is either resolved to a real node, classified as external (target not in the source tree), classified as ambiguous (multiple candidates), or recorded as unresolved with a reason.

The JSON is a single object with these top-level keys:

| Key | Type | Meaning |
|---|---|---|
| `nodes` | array | Every package, class, method, and property found in the source tree. Includes synthetic nodes for Kotlin file classes and lambdas. |
| `edges` | array | Every relationship between nodes: `CALLS`, `INHERITS`, `IMPLEMENTS`, `USES`, `CONTAINS`, `DEFINES`. Call edges carry call-site offsets. |
| `unresolved_calls` | array | Call sites the resolver could not link to any target and could not classify as external. This is the diagnostic list: every entry indicates a gap that warrants investigation. |
| `ambiguous_calls` | array | Call sites with more than one candidate target. Each entry lists the candidates. |
| `external_calls` | array | Call sites whose receiver type was inferred but whose target is not in the source tree. These are library and framework calls. They carry call-site offsets so parameters can be read. |
| `skipped_files` | array | Files that were not parsed, with a reason. |
| `unresolved_property_types` | array | Property declarations whose declared type could not be resolved to a source class. Diagnostic list. |
| `meta` | object | Run metadata: timestamp, schema version, resolution statistics. |

Every array is ordered deterministically. Two runs over identical sources produce identical output.

---

## 2. `meta`

```json
{
  "generated_at": 1747281943000,
  "schema_version": "1.1-call-sites",
  "resolution_stats": {
    "edges": 1842,
    "ambiguous": 12,
    "unresolved_calls_count": 47,
    "external_calls_count": 6203
  },
  "resolved_nodes": 4210,
  "skipped_count": 3
}
```

- `generated_at`: epoch milliseconds.
- `schema_version`: bump this string whenever the shape of the JSON changes in a way consumers must notice. Consumers should assert the major version before parsing.
- `resolution_stats.edges`: number of `CALLS` edges in `edges[]`.
- `resolution_stats.ambiguous`: number of entries in `ambiguous_calls[]`.
- `resolution_stats.unresolved_calls_count`: number of entries in `unresolved_calls[]`.
- `resolution_stats.external_calls_count`: number of entries in `external_calls[]`.
- `resolved_nodes`: total number of nodes.

---

## 3. Node IDs — the canonical FQN scheme

Every node ID is a fully-qualified canonical name. The scheme is deterministic and derivable from the source without global lookup for most kinds. Understanding it is the key to making the visualization human-friendly.

### 3.1 Package nodes

```
com.example.foo
```

Simple dotted path. No suffix, no hash.

### 3.2 Class, interface, enum, annotation, data class, object

```
com.example.Foo
com.example.Foo.Bar              (nested class Bar inside Foo)
com.example.Outer.Inner          (deeper nesting uses dot separators throughout)
```

No signature hash. The FQN is unique within the compilation unit set.

### 3.3 Top-level Kotlin functions

```
com.example.FooKt.helper.a1b2c3d4
com.example.FooKt.String.helper.e5f6a7b8    (extension on String)
```

Segments:

1. Package: `com.example`
2. Synthetic file class: `FooKt` — derived from the source filename with an uppercase first letter and a `Kt` suffix, unless overridden by `@file:JvmName("...")`.
3. Optional receiver type (extensions only): `String`
4. Function name: `helper`
5. Signature hash: 8 lowercase hex characters

### 3.4 Top-level Kotlin properties

```
com.example.FooKt.someProperty
```

No signature hash. Properties are not overloadable.

### 3.5 Member methods

```
com.example.Foo.bar.a1b2c3d4
```

Segments:

1. Package
2. Containing class FQN
3. Method name
4. Signature hash

### 3.6 Member properties

```
com.example.Foo.someProperty
```

No signature hash.

### 3.7 Constructor `val`/`var` properties

```
com.example.Foo.someProperty      (identical to member property form)
```

Primary-constructor `val`/`var` parameters are collected as properties of the class and use the same `package.Class.propName` shape.

### 3.8 Lambdas and anonymous objects

```
com.example.Foo.bar.a1b2c3d4.lambda_<64hex>
com.example.Foo.bar.a1b2c3d4.anon_<64hex>
```

These IDs are appended to the parent method ID. The hex suffix is 64 characters (SHA-256). They carry `annotations._synthetic_type` of `"lambda"`, `"anonymous_object"`, or `"anonymous_java_class"`.

### 3.9 Parsing node IDs for display

Given a node ID, the display name and enclosing context can be recovered structurally:

```python
def display_name(node_id: str) -> str:
    # Strip trailing signature hash if present (8 hex chars after final dot)
    parts = node_id.split(".")
    if len(parts) >= 2 and is_hex8(parts[-1]):
        parts = parts[:-1]
    return parts[-1]

def enclosing_class_or_package(node_id: str) -> str:
    parts = node_id.split(".")
    if len(parts) >= 2 and is_hex8(parts[-1]):
        parts = parts[:-1]
    # If the token before the name ends in 'Kt', the parent is a synthetic file class.
    # Strip it to get the true package.
    if len(parts) >= 2 and parts[-2].endswith("Kt"):
        return ".".join(parts[:-2])
    return ".".join(parts[:-1])
```

The `_is_top_level` annotation on method nodes is the authoritative flag for whether the parent class is a synthetic file class. Prefer it over name-pattern matching.

### 3.10 The signature hash

The 8-hex-char suffix disambiguates overloads. It is computed as:

```
SHA-256( normalize(p1) + "," + normalize(p2) + "," + ... + normalize(pN) ).take(8)
```

Where `normalize` strips generics (`<...>`), strips nullability (`?`), and maps Java primitive and wrapper names to Kotlin equivalents (`int` → `Int`, `java.lang.String` → `String`). The hash does **not** include the method name, receiver type, or return type. Those are encoded elsewhere in the ID or in annotations.

Consequence: the same method compiled from a Java and a Kotlin source with identical parameter types will hash identically. This is intentional — the graph treats them as the same logical signature.

For display, the hash should not be shown. It exists only to make IDs unique. Strip it before presentation.

---

## 4. Node object shape

Every entry in `nodes[]` has the same top-level keys, though not all are populated for all node types.

```json
{
  "id": "com.example.Foo.bar.a1b2c3d4",
  "label": "bar",
  "type": "SYNC_FN",
  "lane": "",
  "language": "kotlin",
  "symbol": "[ ]",
  "shape": "rect",
  "color": "#E67E22",
  "label_fmt": "[bar]",
  "popup": { ... },
  "children": [],
  "definitions": ["com.example.Foo.bar.a1b2c3d4"],
  "references": ["com.example.Baz.qux.e5f6a7b8"],
  "supertypes": [],
  "subtypes": [],
  "semantic_labels": [],
  "badges": [{"kind": "lang", "value": "kotlin"}],
  "position": {"x": 0, "y": 12340},
  "parent_class": "com.example.Foo",
  "parent_file": "Foo.kt",
  "parent_package": "com.example",
  "imports": { "Helper": "com.example.util.Helper", ... }
}
```

### 4.1 `type`

| Value | Meaning |
|---|---|
| `PACKAGE` | A package node. |
| `CLASS` | A class, object, or anonymous class. |
| `DATA_CLASS` | A Kotlin `data class` or Java `record`. |
| `INTERFACE` | An interface. |
| `ENUM` | An enum. |
| `ANNOTATION` | An annotation type. |
| `FILE_CLASS` | A synthetic class representing a Kotlin file that contains top-level declarations. The node name is `FooKt`. It has `annotations._synthetic == "kotlin_file_class"`. |
| `SYNC_FN` | A non-suspend function, including lambdas. |
| `ASYNC_FN` | A suspend function, or a lambda passed to a coroutine builder (`launch`, `async`, `runBlocking`, `withContext`, ...). |
| `PROPERTY` | A member property, top-level property, or constructor `val`/`var`. |

### 4.2 `label` and `label_fmt`

`label` is the human-readable name: the simple name of a class, method, or property; the FQN for packages. `label_fmt` is a pre-formatted variant with brackets for direct display.

For methods, `label` is just the function name (`bar`), not the signature. To display a full human-readable signature, use `popup.annotations._signature`.

### 4.3 `parent_class`, `parent_file`, `parent_package`

- For member methods and member properties, `parent_class` is the FQN of the containing class. For top-level functions and top-level properties, `parent_class` is the synthetic file class FQN (`com.example.FooKt`). For classes, it is empty or the outer class FQN.
- `parent_file` is the bare filename (`Foo.kt`), not the full path.
- `parent_package` is the package FQN.

### 4.4 `references`

List of node IDs that this node has outgoing edges to, of any type. This is a convenience index; for edge semantics use `edges[]`.

### 4.5 `supertypes` and `subtypes`

Populated only for classes. Derived from `INHERITS` and `IMPLEMENTS` edges.

### 4.6 `imports`

For Kotlin and Java nodes, the file's import map: `simpleName -> fullyQualifiedName`. This is exposed so the visualization can resolve names shown in a popup back to their source. It is not needed for graph navigation.

---

## 5. `popup` — the detailed node record

The `popup` object is where the node's full semantic detail lives. Any UI element that shows a tooltip, side panel, or info card should read from `popup`.

```json
{
  "id": "com.example.Foo.bar.a1b2c3d4",
  "name": "bar",
  "type": "SYNC_FN",
  "lane": "",
  "language": "kotlin",
  "source_file": "/abs/path/to/Foo.kt",
  "source_lines": "42–58",
  "start_offset": 1234,
  "end_offset": 1560,
  "class": "com.example.Foo",
  "module": "Foo.kt",
  "docstring": "/** Fetches the current state. */",
  "badges": [{"kind": "lang", "value": "kotlin"}],
  "annotations": { ... },
  "lane_group": "",
  "metadata": {"lane_group": ""}
}
```

- `source_file`: absolute path. Use it to open the file in an editor.
- `source_lines`: human-readable line range, e.g. `"42–58"`. Line numbers are 1-based.
- `start_offset` / `end_offset`: UTF-16 code-unit offsets into `source_file`. See §8 for offset semantics.
- `docstring`: the KDoc or Javadoc comment, or `"—"` if absent.

### 5.1 `popup.annotations` — the semantic detail carrier

This map holds structured, string-valued annotations. Some values are JSON documents serialized as strings.

| Key | Value | Meaning |
|---|---|---|
| `_signature` | JSON string | Full signature. See §6. |
| `_parameter_types` | JSON array of strings | The declared parameter type list, in order. Identical to the list used to compute the signature hash. |
| `_signature_hash` | 8-hex string | The hash embedded in the node ID. Provided for convenience. |
| `_receiver_type` | string | Extension receiver type, or empty if not an extension. |
| `_is_top_level` | `"true"` / `"false"` | Set on function nodes. `"true"` iff the node is a Kotlin top-level function. |
| `_primitive_uses` | JSON array of strings | Primitive types used in parameters or return. Displayed as parameter-type chips in the UI. |
| `_data_definition` | JSON string | For data classes and records. |
| `_enum_definition` | JSON string | For enums. |
| `_synthetic` | `"kotlin_file_class"` | Present only on synthetic file class nodes. |
| `_synthetic_type` | `"lambda"`, `"anonymous_object"`, `"anonymous_java_class"` | Present only on synthetic lambda and anonymous class nodes. |
| `_hash_id` | hex string | The hex portion of a lambda or anonymous node's ID. |
| `_enclosing_call` | string | For lambdas: the simple name of the enclosing call, e.g. `launch`. |
| `_enclosing_call_fqn` | string | For lambdas: the imported FQN of the enclosing call, if resolvable. |
| `_source_preview` | string | First 50 characters of a lambda's body text. For diagnostics. |
| `_package`, `_parent_class`, `_parent_file`, `_parent_package`, `_parent_id` | string | Duplicated parent fields for convenience when the popup is viewed in isolation. |

---

## 6. Signature display

The `_signature` annotation is the authoritative source for a function's human-readable signature.

```json
{
  "name": "setProxy",
  "receiver_type": null,
  "parameters": [
    {"name": "host", "type": "String", "has_default": false},
    {"name": "port", "type": "Int", "has_default": false}
  ],
  "return_type": "Unit",
  "visibility": "public",
  "is_suspend": false
}
```

### 6.1 Rendering

For a member method:

```
fun setProxy(host: String, port: Int): Unit
```

For an extension:

```
fun String.trimQuotes(): String
```

The `receiver_type` field is non-null only on extensions. When present, prefix the function name with `ReceiverType.`.

For a suspend function, prefix with `suspend `. The `is_suspend` field is authoritative — the node's `type` is also `ASYNC_FN` in that case, but `_signature.is_suspend` should be used for the textual decoration.

`has_default` on a parameter should be rendered as `= …` to show that the argument is optional.

`visibility` is one of `public`, `private`, `protected`, `internal`. Render as a prefix badge on the function name in the UI, not inline in the signature text.

### 6.2 Params from `_parameter_types` vs `_signature.parameters`

Use `_signature.parameters` — it carries parameter names and default-argument info. `_parameter_types` is retained for compatibility and for consumers that only need the type list for signature-hash recomputation.

---

## 7. Edges

Every entry in `edges[]`:

```json
{
  "id": "com.example.Foo.bar.a1b2c3d4>>com.example.Baz.qux.e5f6a7b8>>8472",
  "source": "com.example.Foo.bar.a1b2c3d4",
  "target": "com.example.Baz.qux.e5f6a7b8",
  "type": "CALLS",
  "call_site_start_offset": 8472,
  "call_site_end_offset": 8490,
  "call_kind": "member",
  "semantic_type": "call",
  "confidence": 1.0,
  "annotations": {}
}
```

### 7.1 `type`

| Value | Meaning | Call-site fields |
|---|---|---|
| `CALLS` | Source invokes target. | Populated. |
| `INHERITS` | Source class extends target class. | `null`. |
| `IMPLEMENTS` | Source class implements target interface, or source annotation type uses target. | `null`. |
| `USES` | Source method or property references target type (parameter type, return type, field type). | `null`. |
| `CONTAINS` | Source method contains target synthetic lambda or anonymous class. | `null`. |
| `DEFINES` | Source synthetic class defines target method. | `null`. |

### 7.2 `id`

For `CALLS` edges, the ID is `source>>target>>callSiteStartOffset`. This makes each call site its own edge even if the same caller invokes the same target multiple times. For all other edge types, the ID is `source>>target`. Do not assume IDs are unique across all edges of a pair — they are unique per edge record.

### 7.3 `call_site_start_offset` and `call_site_end_offset`

Present only on `CALLS` edges. UTF-16 code-unit indices into the file named by the source node's `popup.source_file`. See §8.

`source[call_site_start_offset..call_site_end_offset]` yields the exact text of the call expression — receiver, callee, parentheses, and arguments. This is the primary input for a rewriter that instruments or wraps call sites.

### 7.4 `call_kind`

Present only on `CALLS` edges.

| Value | Meaning | How to identify target from edge |
|---|---|---|
| `member` | Target is a member method of a source class. | Target ID ends in `.name.<hash>` where the segment before `name` is a class FQN. |
| `extension` | Target is a Kotlin extension function. | Target ID contains a `.<ReceiverType>.` segment before the function name. Confirm with the target node's `popup.annotations._receiver_type`. |
| `top_level` | Target is a Kotlin top-level function. | Target node's `parent_class` is a synthetic file class. The call site may or may not use the synthetic class name in source. |
| `unknown` | Target node not found at resolution time. | Should not occur for resolved edges; treat as a warning. |

### 7.5 `semantic_type`

A stable string for filtering without enumerating the `type` values: `"call"`, `"inherit"`, `"implement"`, `"unknown"`.

### 7.6 `confidence`

Always `1.0` in the current version. Reserved for future use. Do not filter on it yet.

---

## 8. Offsets — precise semantics

All offsets in this schema are:

- **UTF-16 code-unit indices**, not bytes and not Unicode scalar values.
- **Relative to the start of the file**, starting at 0.
- **Half-open intervals**: `source[start..end]` yields the target span; `end` is one past the last character.

### 8.1 Why UTF-16

The offsets come directly from IntelliJ's `PsiElement.textRange`, which uses UTF-16 code units. This matches Java's `String` and Kotlin's `String` internal representation.

### 8.2 Slicing correctly

To extract the span, read the file into a `String` and slice by character index:

```python
with open(path, "r", encoding="utf-8") as f:
    src = f.read()
span = src[start_offset:end_offset]
```

**Do not** open the file in binary mode and slice by byte offset. On any file containing non-ASCII characters (accented letters, CJK, emoji, etc.), byte offsets will diverge from UTF-16 offsets after the first non-ASCII character, producing misaligned spans.

If you must work in bytes, convert the UTF-16 offset to a byte offset by encoding `src[:utf16_offset]` to UTF-8 and taking its length. That is a one-time conversion per span.

### 8.3 Where offsets appear

| Location | Field | Meaning |
|---|---|---|
| `nodes[].popup` | `start_offset`, `end_offset` | The full source span of the node declaration. |
| `edges[].call_site_start_offset`, `edges[].call_site_end_offset` | The full source span of the call expression. |
| `external_calls[].call_site_start_offset`, `external_calls[].call_site_end_offset` | The full source span of the external call expression. |

`unresolved_calls[]` and `ambiguous_calls[]` currently carry `line` only, not offsets. If you need to read the parameters of an unresolved call, do so by line number and a secondary parse, or wait for offsets to be added to those records.

---

## 9. `unresolved_calls`

Calls the resolver could not place. Each entry:

```json
{
  "caller_id": "com.example.Foo.bar.a1b2c3d4",
  "callee_name": "helper",
  "receiver_text": "this.utils",
  "inferred_receiver_type": "com.example.util.Utils",
  "file": "/abs/path/Foo.kt",
  "line": 118,
  "imports": { ... },
  "package": "com.example",
  "containing_class": "com.example.Foo",
  "is_static": false,
  "reason": "No matching callable found for explicit receiver resolution"
}
```

Treat `reason` as a stable string identifier. Current values:

| Reason | Meaning |
|---|---|
| `Receiver type could not be resolved` | The receiver expression's type was not inferable. Usually a local variable whose type could not be determined. |
| `No deterministic receiver candidate found` | Unqualified call with no receivers available in scope. |
| `No matching callable found for explicit receiver resolution` | Receiver resolved to a source class, but no method matched name and arity. |
| `Multiple ...` | Recorded in `ambiguous_calls`, not `unresolved_calls`. |
| `No receiver, no static import, and no 'this'` | Java unqualified call with no way to determine the receiver. |

Unresolved calls are a diagnostic list. Their presence in the output is not a defect in the graph — it is a record of what the syntactic strategy could not resolve. A well-tuned graph should have unresolved count under 5% of total calls.

---

## 10. `external_calls`

Calls whose receiver type was inferred but whose target is not in the source tree. Typically library calls: `Log.w`, `Uri.parse`, `System.currentTimeMillis`, `runBlocking`, `delay`, etc.

```json
{
  "caller_id": "com.example.Foo.bar.a1b2c3d4",
  "callee_name": "w",
  "receiver_text": "Log",
  "receiver_types": ["android.util.Log"],
  "file": "/abs/path/Foo.kt",
  "line": 118,
  "call_site_start_offset": 8472,
  "call_site_end_offset": 8501,
  "imports": { ... },
  "package": "com.example",
  "containing_class": "com.example.Foo",
  "reason": "Receiver(s) not in source graph"
}
```

### 10.1 Reading parameters from external calls

`source[call_site_start_offset:call_site_end_offset]` yields the full call expression, including the receiver, method name, and argument list. For a log statement like:

```kotlin
Log.w("MeshInit", "initMesh called with context: $context")
```

the span yields that whole text. To extract arguments, either:

1. Parse the fragment with a Kotlin/Java parser and read `valueArguments`.
2. Find the first `(` after the callee name, take everything up to the matching `)`, and split on top-level commas.

The graph deliberately does not pre-extract argument offsets. That would multiply the schema size without adding capability the consumer cannot achieve with a parser on the sliced fragment.

### 10.2 Filtering

External calls are numerous by nature — a typical Android module has thousands. For visualization, they should be aggregated or hidden by default. For telemetry ingestion, they are frequently the interesting ones: log statements, network calls, framework API invocations.

The `callee_name` and `receiver_types` fields together uniquely identify the target. Group by `(receiver_types.last(), callee_name)` for a compact view of external API surface.

---

## 11. `ambiguous_calls`

Call sites with multiple candidate targets. Each entry:

```json
{
  "caller_id": "...",
  "callee_name": "foo",
  "receiver_text": "...",
  "inferred_receiver_type": "com.example.Base",
  "file": "...",
  "line": 42,
  "imports": { ... },
  "package": "...",
  "containing_class": "...",
  "candidates": ["com.example.A.foo.1111", "com.example.B.foo.2222"],
  "reason": "Multiple methods or extensions match the resolved receiver type"
}
```

`candidates` lists all node IDs that matched. The visualization may choose to display all candidate edges in a dotted style, or list them in a side panel. The rewriter should not act on ambiguous calls without human confirmation.

---

## 12. `unresolved_property_types`

Diagnostic list. Each entry identifies a property whose declared type could not be resolved to a class in the source tree.

```json
{
  "owner_class": "com.example.Foo",
  "property_name": "someField",
  "declared_type": "SomeLibraryType",
  "file": "/abs/path/Foo.kt",
  "line": 42
}
```

If `declared_type` is a known library type, the entry is expected and can be filtered out by the consumer. If it is a source class the resolver should have known about, it is a genuine gap and warrants investigation.

---

## 13. `skipped_files`

Files that could not be parsed or were filtered out. Each entry:

```json
{ "path": "/abs/path/File.kt", "reason": "..." }
```

Any non-empty `skipped_files[]` means the graph is missing declarations from those files. Surfacing this in the UI as a warning is appropriate.

---

## 14. Recipes for common downstream tasks

### 14.1 Display a function name without the hash

```python
def friendly_name(node):
    if node["type"] in ("SYNC_FN", "ASYNC_FN"):
        sig = json.loads(node["popup"]["annotations"].get("_signature", "{}"))
        name = sig.get("name", node["label"])
        recv = sig.get("receiver_type")
        prefix = "suspend " if sig.get("is_suspend") else ""
        return f"{prefix}{recv + '.' if recv else ''}{name}"
    return node["label"]
```

### 14.2 Display the full signature

```python
def full_signature(node):
    sig = json.loads(node["popup"]["annotations"].get("_signature", "{}"))
    params = ", ".join(
        f"{p['name']}: {p['type']}" + (" = …" if p["has_default"] else "")
        for p in sig.get("parameters", [])
    )
    return f"fun {sig.get('name')}({params}): {sig.get('return_type', 'Unit')}"
```

### 14.3 Determine whether a function is top-level

```python
is_top_level = node["popup"]["annotations"].get("_is_top_level") == "true"
```

### 14.4 Find all call sites of a given target

```python
target = "com.example.Baz.qux.e5f6a7b8"
sites = [e for e in graph["edges"] if e["type"] == "CALLS" and e["target"] == target]
```

### 14.5 Read the parameters of a specific call site

```python
def call_site_text(graph, edge, source_dir):
    src_node = next(n for n in graph["nodes"] if n["id"] == edge["source"])
    path = src_node["popup"]["source_file"]
    with open(path, "r", encoding="utf-8") as f:
        text = f.read()
    return text[edge["call_site_start_offset"]:edge["call_site_end_offset"]]
```

### 14.6 Group external calls by API

```python
from collections import Counter
api_usage = Counter(
    (ext["receiver_types"][-1] if ext["receiver_types"] else "<unknown>", ext["callee_name"])
    for ext in graph["external_calls"]
)
```

### 14.7 Identify top-level functions that are called from Java

Java callers reference Kotlin top-level functions via the synthetic file class name, e.g. `FooKt.helper(...)`. The resulting CALLS edge has `call_kind == "top_level"`, and the source node's `language == "java"`. Filter accordingly.

---

## 15. Schema versioning and stability

Fields listed in this document are stable. Adding new fields is not a breaking change; consumers should ignore unknown keys. Removing fields, changing field types, or changing the meaning of `reason` strings is a breaking change and will be accompanied by a `schema_version` major bump.

The current schema version is `1.1-call-sites`.

---

## 16. Summary table — everything at a glance

| Field | Location | Type | Semantic meaning |
|---|---|---|---|
| `id` | node | string | Canonical FQN. See §3. |
| `type` | node | string | Node kind. See §4.1. |
| `label` | node | string | Simple name. |
| `language` | node | string | `"kotlin"`, `"java"`, or `"package"`. |
| `parent_class` | node | string | Containing class FQN, or synthetic file class FQN for top-level. |
| `popup.source_file` | node | string | Absolute path. |
| `popup.source_lines` | node | string | 1-based line range. |
| `popup.start_offset` / `end_offset` | node | int | UTF-16 span of declaration. |
| `popup.annotations._signature` | node | JSON string | Full signature. See §6. |
| `popup.annotations._is_top_level` | node | `"true"`/`"false"` | Top-level flag. |
| `popup.annotations._receiver_type` | node | string | Extension receiver, else empty. |
| `type` | edge | string | `CALLS`, `INHERITS`, `IMPLEMENTS`, `USES`, `CONTAINS`, `DEFINES`. |
| `call_site_start_offset` / `end_offset` | CALLS edge | int / null | UTF-16 span of call expression. |
| `call_kind` | CALLS edge | string / null | `member`, `extension`, `top_level`, `unknown`. |
| `call_site_start_offset` / `end_offset` | external call | int | UTF-16 span of call expression. |
| `receiver_types` | external call | array of strings | Inferred receiver types. |
| `reason` | unresolved, external, ambiguous | string | Stable diagnostic identifier. |
| `candidates` | ambiguous call | array of strings | Candidate target node IDs. |

Any question about a specific field's semantics that is not answered here should be raised against the generator's schema version before the consumer assumes behavior.