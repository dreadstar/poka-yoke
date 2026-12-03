# Lane configuration guide

AppFlow lanes are the primary abstraction for grouping nodes in both static and runtime views. The configuration can express lane membership in four practical ways:

1. Path-based mapping from project folders to lanes
2. Repository-based mapping when a project is composed of multiple repositories
3. Logging-tag-based mapping so runtime telemetry can declare its lane
4. A hybrid of the above, usually with path-based defaults and tag-based overrides

## 1. Folder-to-lane mapping

Use this when one project tree is naturally organized into folders that correspond to responsibilities.

```yaml
project:
  name: my-app
  root: ./src

lanes:
  - name: UI
    label: "UI"
    color: "#4A90D9"
  - name: SERVICE
    label: "Service"
    color: "#E67E22"
  - name: DOMAIN
    label: "Domain"
    color: "#27AE60"

  - pattern: "ui/**"
    lane: UI
  - pattern: "service/**"
    lane: SERVICE
  - pattern: "domain/**"
    lane: DOMAIN
```

This is the simplest option and works well when the codebase has a stable folder structure.

## 2. Repository-to-lane mapping

Use this when a project is assembled from multiple repositories and each repository should map to a lane.

```yaml
project:
  name: multi-repo-platform
  root: ./

lanes:
  - name: APP
    label: "App"
    color: "#4A90D9"
  - name: API
    label: "API"
    color: "#E67E22"
  - name: SHARED
    label: "Shared"
    color: "#27AE60"

  - pattern: "app/**"
    lane: APP
  - pattern: "api/**"
    lane: API
  - pattern: "shared/**"
    lane: SHARED
```

In a multi-repo environment, the same pattern can be expressed at the workspace level by assigning each repository path its own lane rule. The important rule is that every repository root is mapped explicitly so that AppFlow never has to guess.

## 3. Logging tags for runtime lane assignment

Use this when runtime telemetry already carries lane information through log tags, attributes, or span metadata.

```yaml
lanes:
  - name: CLIENT
    label: "Client"
    color: "#4A90D9"
  - name: SERVER
    label: "Server"
    color: "#E67E22"
  - name: GATEWAY
    label: "Gateway"
    color: "#9B59B6"

semantic:
  tags:
    - name: lane:client
      match:
        function_names: [onClick, startSession]
    - name: lane:server
      match:
        function_names: [handleRequest, processJob]
```

This approach is ideal for live telemetry views because the lane is discovered from runtime signals instead of static paths. The lane should be emitted as a deterministic tag such as `lane:client` or `lane:server`.

## 4. Hybrid strategy

The most robust configuration usually combines all three approaches:

- Use folder or repository patterns for static source layout
- Use logging tags for runtime overlays
- Use explicit lane definitions for hierarchy and visual grouping

```yaml
project:
  name: hybrid-platform
  root: ./

lanes:
  - name: CLIENT
    label: "Client"
    color: "#4A90D9"
  - name: SERVER
    label: "Server"
    color: "#E67E22"
  - name: SHARED
    label: "Shared"
    color: "#27AE60"

  - pattern: "client/**"
    lane: CLIENT
  - pattern: "server/**"
    lane: SERVER
  - pattern: "shared/**"
    lane: SHARED

semantic:
  tags:
    - name: lane:client
      match:
        function_names: [onClick]
    - name: lane:server
      match:
        function_names: [handleRequest]
```

### Recommended defaults

- Prefer explicit lane rules over implicit inference.
- Keep lane names stable across repos and runtime systems.
- Use a small set of high-level lanes first; add sublanes only when the system truly needs them.
- Make sure every source path or telemetry tag resolves to one lane.

## Validation checklist

Before shipping a new lane configuration, confirm that:

- every relevant folder or repository is covered by a lane rule
- every runtime tag that should influence grouping resolves to a known lane
- the viewer renders the expected lane order and color palette
- lane assignment is deterministic across rebuilds and reloads
