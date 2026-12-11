# Benchmark schema 2

The Windows process wrapper emits `metric_schema_version: 2`, `workload_id: "yasomi-openverse-moon-full-v1"`, and `metric_definitions`. Its `application` object emits `schema_version: 2`, the same workload ID, `controller_workflow: true`, and its own definitions. Successful qualification requires `success: true`, 20 results and the complete persistence/workflow assertions.

| Application metric | Boundary |
| --- | --- |
| `search_first_response_ms` | Elapsed from search submission until normalized client results return, before UI publication. |
| `search_first_thumbnail_bytes_ms` | Elapsed from search submission until complete encoded thumbnail bytes reach the client, before decoding or painting. |
| `search_first_thumbnail_ms` | Historical Flutter alias for the bytes value. Native historical values measured decoded thumbnails. Do not compare this legacy field across editions. |

Common values must be finite and nonnegative; thumbnail bytes cannot precede normalized results in this workload. Live integration checks the generated schema and ordering. These values do not claim first paint. GPU memory remains explicitly unavailable when not measured.

The process wrapper samples CPU and working set approximately every 20 ms. CPU is the last observed process total and can omit work after the final sample; working set is the maximum observed sample. Window-handle readiness is an OS observation, not paint. Total process workload includes networking, controllers, actual widgets, three 350-ms screenshot-settle waits, capture and shutdown. Raw timing origins and these waits must remain with comparisons.

In the Desktop Dart repository, run `tools/benchmark.ps1` after a Windows release build, or launch its release executable with `--benchmark-output=ABSOLUTE_JSON_PATH`. This explicitly performs real Openverse requests and isolated temporary persistence/download work. Android integration emits the application schema but its emulator debug timings are diagnostics, not release comparisons. Final paired release measurements belong to the Installer repository, using exact qualified producer artifacts on one identified host.
