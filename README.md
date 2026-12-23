# MoonGeoParquet

**Budget-Bounded Spatial Query Planner and Verifiable Byte-Range Engine for Cloud-Native GeoParquet** — written in pure MoonBit 1.0, sharing one Sans-IO core across **Native**, **JavaScript**, and **WebAssembly GC (Wasm-GC)**.

[![CI](https://github.com/Amarantosy1/moongeoparquet/actions/workflows/ci.yml/badge.svg)](https://github.com/Amarantosy1/moongeoparquet/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
[![MoonBit](https://img.shields.io/badge/MoonBit-1.0--rc1-purple.svg)](https://www.moonbitlang.com/)

## Focus & Problem Statement

Remote cloud-native geospatial vector datasets (such as Overture Maps and large public GeoParquet distributions) are routinely hundreds of megabytes to gigabytes in size. Existing tools either load entire files into memory (as in current MoonBit Parquet libraries), use fixed-threshold range coalescing without hard byte budgets (such as `arrow-rs` `object_store` and `hyparquet`), or lack unified conservative pruning across **GeoParquet 1.1 (`covering.bbox`)** and **GeoParquet 2.0 (Apache Parquet 2.11+ native `GEOMETRY`/`GEOGRAPHY` `GeospatialStatistics`)**.

`moongeoparquet` focuses specifically on four verifiable systems capabilities:

1. **Runtime-Agnostic Remote Byte-Range Core**: Decouples Parquet footer probing, spatial pruning, and partial column-chunk planning from host I/O via a `ByteRangeReader` abstraction — distinguishing genuine remote partial reading from whole-file `Bytes` ingestion.
2. **Unified, Conservatively Sound 1.1 + 2.0 Spatial Pruning**: Evaluates GeoParquet 1.1 `covering.bbox` and GeoParquet 2.0 native `GeospatialStatistics` under CRS-aware rules, refusing unsound pruning on projected-CRS invalid bounds, CRS mismatches, missing statistics, or GeoParquet 1.1 antimeridian hazards.
3. **Budget-Bounded, Network-Aware Byte-Range Optimizer**: Optimizes required column-chunk intervals under `(RTT, throughput, max_total_bytes, max_range_bytes, max_requests)` using $O(n \log n)$ sorted-gap greedy (provably optimal without binding single-span caps) and bounded 1D dynamic programming (exact under joint total-budget + single-request caps), explicitly refusing unsatisfiable budgets before issuing data transfers.
4. **Auditable Query Plan & HTTP Execution Reconciliation**: Emits a machine-readable `QueryPlan` before reading data pages and an `ExecutionReceipt` afterward, verifying HTTP `206`, `Content-Range`, `ETag` consistency, and actual bytes received against the plan.

## Implementation Status (Implemented vs Planned)

| Component | Status | Scope / Notes |
| :--- | :--- | :--- |
| `src/bbox` | **Implemented** | CRS-aware 2D/3D/4D `Envelope` (`GeographicCrs84` / `Projected` / `Unknown`), strict antimeridian guards, `SpatialStatsSource`, conservative `PruneDecision` |
| `src/metadata` | **Implemented** | Real `geo` JSON parser (`moonbitlang/core/json`), strict GeoParquet 1.1/2.0 `covering.bbox` & `geometry_types` validator, 4-tier diagnostics (`SpecViolation` / `PerfAdvice` / `Unsupported` / `Indeterminate`) |
| `src/range` | **Implemented** | Overflow-safe & file-bounds-checked normalization, $O(n \log n)$ merge sort, overlap deduplication, oversized-span policy, network cost model + sorted-gap greedy & bounded 1D DP budget optimizer |
| `src/io` | **In Progress (M1)** | `ByteRangeReader`, `MemoryRangeReader`, `AuditedRangeReader` with hard budget gate, HTTP 206 / `Content-Range` / `ETag` reconciliation, `ExecutionReceipt` |
| `src/footer` | **In Progress (M1)** | Tail-only Parquet `PAR1` & Thrift Compact `FileMetaData` decoder (`LogicalType` 17/18 `GEOMETRY`/`GEOGRAPHY`, `ColumnMetaData` 17 `GeospatialStatistics`, `key_value_metadata`, nested `bbox.*` stats) |
| `src/planner` | **In Progress (M1)** | End-to-end `plan_spatial_query` & `execute_plan` generating JSON `QueryPlan` + `ExecutionReceipt` |
| `src/decode` | **Planned (M1–M2)** | Disjoint-slice DataPage v1/v2 decoding reusing `gaato/snappy`, `gaato/zstd`, `gaato/deflate`, and `ggbond44439/moon_geocodec` for WKB |
| `adapters/native_cli` & `adapters/wasm_browser` | **Planned (M1–M4)** | Thin Native CLI and Wasm-GC browser Query Plan & HTTP Range Inspector |
| Differential & Benchmark Harness | **Planned (M2–M3)** | DuckDB Spatial / PyArrow / Shapely correctness oracle + 4-baseline benchmark over `source.coop/cholmes/gpio-test/benchmark` and Overture Maps |

> **Explicitly Out of Scope for v0.1**: Full OGC CQL2 grammar, general-purpose GeoParquet writer, nested GeoArrow encoding, and heavy WebGL cartographic UIs.

## Ecosystem Reuse Policy

Rather than reimplementing low-level compression or geometry codecs from scratch, `moongeoparquet` is designed to reuse existing Apache-2.0 MoonBit packages wherever they fit cleanly (see [THIRD_PARTY.md](THIRD_PARTY.md)):

- Page decompression: [`gaato/snappy`](https://github.com/gaato/codecs.mbt), [`gaato/zstd`](https://github.com/gaato/codecs.mbt), [`gaato/deflate`](https://github.com/gaato/codecs.mbt)
- Geometry interchange (WKB / GeoJSON): [`ggbond44439/moon_geocodec`](https://github.com/ggbond44439/moon-geocodec)

## Quick Start

Requires MoonBit 1.0 RC1 (`moon` toolchain):

```bash
moon fmt --check
moon check --target wasm-gc
moon test --target native
moon test --target js
moon test --target wasm-gc
```

## Documentation

- [docs/PROPOSAL.md](docs/PROPOSAL.md) — Project positioning, competitive analysis, scope boundaries, and verification plan
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — Sans-IO architecture, core contracts, optimization algorithm, and edge-case semantics
- [docs/DEVELOPMENT_PLAN.md](docs/DEVELOPMENT_PLAN.md) — 4-week E2E delivery roadmap, acceptance commands, and contraction clauses
- [THIRD_PARTY.md](THIRD_PARTY.md) — Formal specifications, reused libraries, reference oracles, and academic citations

## License

Licensed under the [Apache License, Version 2.0](LICENSE).
