# Adding the AppFlow Graph Generator to a Gradle Project

This guide explains how to integrate the obfuscated AppFlow Graph Generator
Gradle plugin into a Kotlin/Java project. The plugin produces telemetry
graph artifacts from your project's source code, which are consumed by the
AppFlow instrumentation pipeline.

## Prerequisites

- **JDK 17 or later** (the plugin requires JDK 17+ at build time)
- **Gradle 8.0 or later**
- **Kotlin 1.8 or later** (for Kotlin projects; Java-only projects supported)
- Network access to Maven Central (the plugin is published there)

## 1. Add the Plugin Repository

In your project's `settings.gradle.kts`:

```kotlin
pluginManagement {
    repositories {
        mavenCentral()
        gradlePluginPortal()
    }
}
```

## 2\. Apply the Plugin

In your project's `build.gradle.kts` (the **root** project, or the module where you want graph generation):

kotlin

1

2

3

plugins {

    id("com.breakthroughtek.poka-yoke.graph-generator") version "1.0.0"

}

The plugin is published under group `com.breakthroughtek.poka-yoke` with artifact `appflow-graph-generator`. The plugin marker artifact is automatically resolved from Maven Central.

## 3\. Configure the Task

The plugin registers a task named `generateAppFlowGraph`. Configure it in your `build.gradle.kts`:

kotlin

1

2

3

4

5

6

7

8

9

10

11

12

13

14

15

16

17

import com.breakthroughtek.pokayoke.graphgenerator.GenerateGraphTask

tasks.named<GenerateGraphTask\>("generateAppFlowGraph") {

    // Required: output directory for the generated graph artifact

    outputDirectory.set(layout.buildDirectory.dir("appflow-graph"))

    // Optional: restrict graph generation to specific source sets

    // (defaults to \`main\` source set)

    sourceSets.set(listOf("main"))

    // Optional: include/exclude patterns for source files

    includePatterns.set(listOf("\*\*/\*.kt", "\*\*/\*.java"))

    excludePatterns.set(listOf("\*\*/test/\*\*", "\*\*/generated/\*\*"))

    // Optional: target project root (defaults to project.rootDir)

    projectRoot.set(layout.projectDirectory)

}

## 4\. Run the Task

bash

1

./gradlew generateAppFlowGraph

The task produces a JSON graph artifact at `build/appflow-graph/graph.json` (by default). This artifact is consumed by the AppFlow instrumentation pipeline (Python/JS skills).

## 5\. Integrate with the AppFlow Pipeline

The generated graph is typically consumed by the Python `graph_generator_python.py` skill or the JS `graph_generator_js.js` skill. Example integration in a shell script:

```
# Generate the graph from the Gradle project
./gradlew generateAppFlowGraph

# Feed it into the AppFlow instrumentation pipeline
python3 skills/telemetry-injection/python/instrumentation_tool_python.py \
  --graph build/appflow-graph/graph.json \
  --config appflow-config.yaml \
  --out instrumentation-plan.json
```

## 6\. Licensing

The plugin enforces a Poka-Yoke license at runtime. On first use, you will be prompted to activate at https://poka-yoke.com/activate. The license file is stored at `~/.appflow/license.json`.

If the license is missing or expired, the task will fail with a clear error message pointing to the activation URL.

## Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| `Plugin not found` | Maven Central not in repositories | Add `mavenCentral()` to `pluginManagement.repositories` |
| `Unsupported class file major version` | JDK < 17 | Upgrade to JDK 17+ |
| `License expired` | License file expired | Renew at https://poka-yoke.com/pricing |
| `No sources found` | `sourceSets` misconfigured | Verify source set names match your project |