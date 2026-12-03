# appflow-graph-generator — Gradle plugin (Poka-Yoke)

Compiles the Java/Kotlin graph generator (`generateGraph`, Kotlin PSI + Gson) into
a publishable Gradle plugin with a JVM-native license twin.

## Files
- `src/main/kotlin/com/breakthroughtek/pokayoke/licensing/AppflowLicensing.kt` —
  the JVM license twin (marker + Ed25519 + expiry + heart-beat; JDK 15+).
- `src/main/kotlin/com/breakthroughtek/pokayoke/gradle/GraphGeneratorPlugin.kt` —
  plugin entry; enforces the license and (post-extraction) registers `generateGraph`.
- `build.gradle.kts` — `java-gradle-plugin` + `maven-publish`, deps
  `kotlin-compiler-embeddable:2.2.20` + `gson`, group `com.breakthroughtek.poka-yoke`.
- `proguard-rules.pro` — R8/ProGuard keep rules (obfuscate OUR logic only).

## Remaining work
1. **Extract the task** — move the 6,309-line `GenerateGraphTask` (+ helpers) from
   `instrumentation_libraries/javakotlin/graph-generator.gradle.kts` into
   `GenerateGraphTask.kt` (package `com.breakthroughtek.pokayoke.gradle`), replacing
   its `buildscript {}` classpath with `implementation` deps and its top-level
   `tasks.register {}` with plugin registration.
2. **Obfuscate** — apply `proguard` (`com.guardsquare.proguard`) with the keep rules
   (keeps only the Plugin/Task public API; kotlin-compiler-embeddable stays unobfuscated).
3. **Publish** — `./gradlew publish` to Sonatype OSSRH (Maven Central) with
   `SONATYPE_USERNAME`/`SONATYPE_PASSWORD`. Consumers then use:
   `plugins { id("com.breakthroughtek.poka-yoke.graph-generator") version "X" }`
   → `./gradlew generateGraph`.
4. **Validate** — requires JDK 17+ (`Signature "Ed25519"`), Kotlin 2.x, and a Gradle
   run; add `stage5-gradle.sh` to the obfuscation pipeline to compile + obfuscate + publish.

## Note
`AppflowLicensing`/`GraphGeneratorPlugin` are the blocker-free deliverables of this
phase. The 6.3k-line extraction + R8 + Maven publish are mechanical but large and must
be validated with a real Gradle build (not yet done in this environment).
