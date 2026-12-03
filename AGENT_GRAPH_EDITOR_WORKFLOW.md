## AppFlow Snapshot Editing Onboarding

This document is the operational guide for editing a code graph through a snapshot. It is focused on the two paths that matter in this repository:

- the frontend editor actions in appflow-bridge/appflow_bridge/viewer/graph.js and appflow-bridge/appflow_bridge/viewer/editor-utils.js
- the MCP/snapshot mutation path in appflow/appflow/mcp/snapshot.py and appflow/appflow/mcp_server.py

The purpose is to help an agent reason about nodes, edges, and edit operations in the same way the implementation expects them to be understood.

---

### 1. What nodes and edges mean in a code graph

A code graph is a structural planning artifact. A node represents a code entity, while an edge represents a relationship between entities.

#### Nodes represent code entities

Common node types include:

| Node type | Typical meaning |
| --- | --- |
| CLASS | a class entity |
| DATA_CLASS | a data-oriented class/entity |
| INTERFACE | an interface |
| ENUM | an enum |
| ANNOTATION | an annotation type |
| SYNC_FN / ASYNC_FN / METHOD | callable functions or methods |
| PROPERTY | a field or property |
| PACKAGE | a package/container boundary |
| NODE | a generic fallback node |

Each node typically carries:

- id: the graph identifier
- label: the display name
- type: the node category
- language: source-language hint
- parent_class, parent_file, parent_package: structural context
- popup: metadata for display, docs, source file, line info, and badges
- shape/color: visual styling
- position: optional layout hint

#### Edges represent relationships

Common edge types include:

| Edge type | Meaning |
| --- | --- |
| SYNC | a normal synchronous relationship |
| ASYNC_DISPATCH | asynchronous dispatch |
| EVENT | event flow |
| STREAM | stream/data flow |
| RETURN | return relationship |
| FIRE_FORGET | fire-and-forget invocation |
| ERROR_PROP | error propagation |
| INHERITS | inheritance |
| IMPLEMENTS | interface implementation |
| USES | usage/dependency relationship |

The snapshot mutation tool also uses structural relationships such as CONTAINS when it creates a method or field under a class.

#### Practical rule for agents

Before editing, answer two questions:

1. What code entity am I changing?
2. What relationship am I expressing, and is that relationship semantically correct for the graph?

If the change is structural, prefer a node addition plus a relevant containment or inheritance edge. If the change is architectural, prefer INHERITS or IMPLEMENTS rather than a generic usage edge.

---

### 2. Frontend edit actions and their contracts

The viewer exposes four editing actions in editor mode. Each one has a defined contract and a defined set of options.

#### 2.1 Edit node

Entry conditions:

- Editor mode must be enabled
- A snapshot must be loaded
- The target node must exist in the current snapshot graph

Fields exposed in the edit modal:

- Node ID
- Label
- Type
- Language
- Parent class
- Parent file
- Parent package
- Popup name
- Popup module
- Popup docstring
- Popup source file
- Popup source lines
- Popup lane
- Popup return type
- Popup parameters
- Popup badges

Defined node-type options in the modal:

- NODE
- CLASS
- SYNC_FN
- ASYNC_FN
- PROPERTY

Validation rules:

- Node ID is required and must use the supported graph-id pattern
- Label is required
- Source lines must be a single line number or a start-end range

Use this when:

- renaming a node
- changing its type
- updating structural parent metadata
- fixing popup or source-location metadata

#### 2.2 Edit edge

Entry conditions:

- Editor mode must be enabled
- A graph must be loaded
- The target edge must exist in the projected graph

Fields exposed in the edit modal:

- Edge ID (read-only, derived from the source/target pair)
- Source
- Target
- Type
- Semantic type
- Confidence
- Annotations (JSON)

Defined edge-type options in the modal:

- SYNC
- ASYNC_DISPATCH
- EVENT
- STREAM
- RETURN
- FIRE_FORGET
- ERROR_PROP
- INHERITS
- IMPLEMENTS
- USES

Validation rules:

- Source and target are required
- Source and target must be different
- Both nodes must exist in the projected graph
- A duplicate edge is rejected

Use this when:

- changing the semantic kind of an existing relationship
- correcting a wrong source/target pair
- updating confidence or annotations

#### 2.3 Add node

Entry conditions:

- Editor mode must be enabled
- A snapshot must be loaded

Fields exposed in the add-node modal:

- Short name
- Node type
- Parent (dynamic selection based on the node type)
- Node ID (auto-generated)
- Parent file / parent class (derived when relevant)

Defined node-type options in the add modal:

- SYNC_FN
- ASYNC_FN
- CLASS
- DATA_CLASS
- INTERFACE
- ENUM
- ANNOTATION
- PROPERTY
- PACKAGE

Parent behavior:

- Methods/functions can be attached to a selected class
- Classes/interfaces/enums/annotations can be attached to a selected package
- Package nodes can be top-level or nested under an existing package

Special behavior:

- DATA_CLASS nodes can include a structured data-definition section
- ENUM nodes can include an enum-definition section

Use this when:

- introducing a new class, method, property, package, or data container
- proposing a planned code addition before implementation exists

#### 2.4 Add edge

Entry conditions:

- Editor mode must be enabled
- A graph must be loaded

Fields exposed in the add-edge modal:

- Source node
- Target node
- Type
- Semantic type
- Confidence
- Annotations (JSON)

Defined edge-type options in the add-edge modal:

- SYNC
- ASYNC_DISPATCH
- EVENT
- STREAM
- RETURN
- FIRE_FORGET
- ERROR_PROP
- INHERITS
- IMPLEMENTS
- USES

Use this when:

- adding a planned relationship between two existing nodes
- expressing a new dependency or inheritance relationship

#### 2.5 Saving behavior

The frontend persists edits by sending the base graph plus the accumulated edit list back to the snapshot store. The save path refuses to persist if the base graph is projected and lacks package nodes, because it expects a full snapshot rather than a materialized projection.

---

### 3. Snapshot mutation contract: apply_edits

The MCP-side mutation tool is apply_edits in appflow/appflow/mcp/snapshot.py. The canonical signature is:

```python
apply_edits(project_id, snapshot_id, operations, author="agent", ttl_seconds=300)
```

#### 3.1 What the tool does

- acquires a lock on the selected snapshot
- loads the current graph JSON
- applies each operation in order
- appends each operation to the snapshot edit history
- writes a new snapshot containing the mutated graph
- releases the lock and returns the new snapshot ID plus a diff

#### 3.2 Result shape

On success the tool returns:

- ok: true
- new_snapshot_id: the ID of the new snapshot
- diff: the structural diff between old and new graphs
- change_count: the number of recorded changes

On failure it returns:

- ok: false
- error: a summary of the failure
- details: per-operation failure details when present

#### 3.3 Supported operations

The tool accepts a list of operations, each as a JSON object with an op field.

| Operation | Required fields | Notes |
| --- | --- | --- |
| ADD_CLASS | packageName, className | creates a CLASS node with package context |
| ADD_METHOD | classId, methodName, returnType, parameters | creates a method node and a CONTAINS edge to the class |
| ADD_FIELD | classId, fieldName, type | creates a PROPERTY node and a CONTAINS edge to the class |
| MODIFY_METHOD_SIGNATURE | methodId, newReturnType (optional), newParameters (optional) | updates signature metadata |
| MODIFY_FIELD_TYPE | fieldId, newType | updates a field/property type |
| DELETE_CLASS | classId | removes the class and related nodes/edges in its subtree |
| DELETE_METHOD | methodId | removes a method node |
| DELETE_FIELD | fieldId | removes a field/property node |
| ADD_INHERITS | subClassId, superClassId | adds an INHERITS edge |
| ADD_IMPLEMENTS | classId, interfaceId | adds an IMPLEMENTS edge |
| REMOVE_EDGE | fromId, toId, edgeType | removes an edge of a specific type |

#### 3.4 Validation rules enforced by the backend

- referenced nodes must exist
- duplicate class/method/field names are rejected in the relevant scope
- types must be valid primitives, standard-library types, or existing node IDs
- edge endpoints must exist before an edge is added
- delete operations remove the targeted entity and dependent edges

#### 3.5 Example MCP usage

```json
{
  "project_id": "orbot-abhaya-android",
  "snapshot_id": "snapshot-20260101-120000-abc123",
  "operations": [
    {
      "op": "ADD_CLASS",
      "packageName": "com.example",
      "className": "PaymentService"
    },
    {
      "op": "ADD_METHOD",
      "classId": "com.example.PaymentService",
      "methodName": "charge",
      "returnType": "boolean",
      "parameters": [{"name": "amount", "type": "int"}]
    },
    {
      "op": "ADD_INHERITS",
      "subClassId": "com.example.PaymentService",
      "superClassId": "com.example.BaseService"
    }
  ],
  "author": "agent"
}
```

#### 3.6 CLI usage

The CLI entry point is wired in appflow/appflow/cli.py:

```bash
appflow snapshot-apply-edits \
  --project <project_id> \
  --snapshot-id <snapshot_id> \
  --operations-file ./operations.json \
  --author agent
```

The operations file should contain a JSON array of operation objects, not a single object.

---

### 4. Recommended workflow for planned code changes

Use this workflow whenever the task is to update the code graph to reflect a planned implementation change.

1. Inspect the current snapshot
   - use list_snapshots to find the relevant snapshot
   - use read_snapshot to inspect the graph and its edit history

2. Identify the correct target entity
   - if this is about a class, verify the class node exists
   - if this is about a method or field, verify the parent class and target member name
   - if this is about a relationship, verify both endpoint nodes first

3. Choose the smallest valid edit shape
   - prefer one semantically clear operation over a large batch when possible
   - for new structure, add nodes and then connect them with a relationship
   - for existing structure, prefer modify operations instead of deleting and recreating when possible

4. Apply the edit through the tool
   - for MCP, call apply_edits with the operations array
   - for the UI, use the editor modal to create equivalent changes and persist them

5. Verify the result
   - read the new snapshot or diff the snapshots to confirm the intended node/edge changes exist
   - if the result is not correct, inspect the diff and retry with a more precise operation list

6. Keep the change aligned with code semantics
   - do not use a generic node when a class or method node is expected
   - do not use a generic usage edge when inheritance or implementation is intended
   - preserve the graph’s structural conventions

---

### 5. Quick decision guide for agents

- Adding a new class? Use ADD_CLASS.
- Adding a new method to an existing class? Use ADD_METHOD.
- Adding a new field/property? Use ADD_FIELD.
- Renaming or changing a signature? Use MODIFY_METHOD_SIGNATURE or MODIFY_FIELD_TYPE.
- Creating a new inheritance link? Use ADD_INHERITS.
- Creating a new interface implementation link? Use ADD_IMPLEMENTS.
- Removing a relationship? Use REMOVE_EDGE.
- Editing a node or edge directly in the UI? Use the corresponding modal and save/persist.

---

### 6. Good defaults for agent behavior

- prefer the existing node IDs and labels over inventing new naming conventions
- when creating a new class, follow the package naming convention already used in the graph
- when creating a method or field, choose a parent class that already exists
- when the change is architectural, choose the more specific edge type rather than a generic relationship
- use a small number of operations per edit batch so failures are easy to diagnose

This workflow is meant to help an agent evolve a code graph as a planning artifact: the graph should reflect the intended structure of the code change, not just the literal text of the implementation.