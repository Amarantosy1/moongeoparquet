# MoonGeoParquet

Pure MoonBit **Cloud-Native GeoParquet 1.1 / 2.0** reader, writer, specification validator, and **OGC CQL2** spatial query engine — compiling from one zero-C-FFI codebase to **Native**, **JavaScript**, and **WebAssembly GC (Wasm-GC)**.

[![License: Apache-2.0](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)
[![MoonBit](https://img.shields.io/badge/MoonBit-1.0--rc1-purple.svg)](https://www.moonbitlang.com/)

## Why MoonGeoParquet

Modern cloud-native vector datasets (such as Overture Maps, planetary-scale building footprints, road networks, and administrative boundaries) have converged on **GeoParquet** — including **GeoParquet 2.0** (released November 2026), which elevates Apache Parquet's native `GEOMETRY` / `GEOGRAPHY` logical types and per-row-group `GeospatialStatistics` to first-class citizens while maintaining compatibility with GeoParquet 1.1 `geo` metadata and `covering.bbox` columns.

Existing GeoParquet tooling relies heavily on large native C++/Rust stacks (GDAL, GeoPandas, DuckDB-Wasm — often tens of megabytes in the browser). `moongeoparquet` brings a lightweight, deterministic, Sans-IO implementation to the MoonBit ecosystem:

- **Dual-Version Standard Support**: Parses and validates both **GeoParquet 1.1.0** (`geo` footer metadata + `covering.bbox` struct columns) and **GeoParquet 2.0.0** (Parquet 2.11+ native `GEOMETRY` / `GEOGRAPHY` logical types + per-row-group `GeospatialStatistics`).
- **Cloud-Native Sans-IO Range Planning**: Computes minimal coalesced HTTP `Range` byte spans from Parquet footers and bounding-box statistics so clients fetch only intersecting row groups without transferring entire multi-gigabyte files.
- **OGC CQL2 Spatial Filtering**: Evaluates OGC API Features **CQL2 1.0** text/JSON spatial and attribute filters (`S_INTERSECTS`, `BBOX`, `AND`/`OR`/`NOT`, comparisons) with row-group predicate pushdown.
- **One Codebase, Three Backends**:
  - **`wasm-gc`**: Compact browser bundle for zero-backend GeoParquet inspection, validation, spatial filtering, and GeoJSON preview.
  - **`native`**: High-throughput CLI (`inspect`, `validate`, `query`, `convert`, `add-bbox`) with no GDAL/C++ runtime dependency.
  - **`js`**: Embeddable library for Node.js, edge runtimes, and frontend workflows.

## Architecture Overview

```text
moongeoparquet/
├── moon.mod                      # MoonBit 1.0 module manifest (zero external runtime deps)
├── src/
│   ├── bbox/                     # NaN-safe 2D/3D BBox, spatial predicates & row-group pruning
│   ├── metadata/                 # GeoParquet 1.1 `geo` JSON & 2.0 Parquet GEOMETRY/GEOGRAPHY models
│   ├── range/                    # Sans-IO HTTP Range request planner & span coalescing
│   ├── thrift/                   # (Planned P1) Parquet Thrift Compact footer & schema decoder
│   ├── parquet/                  # (Planned P2) DataPage v1/v2, RLE/Dict & compression codecs
│   ├── wkb/                      # (Planned P2) ISO/OGC WKB & GeoArrow native geometry codec
│   ├── cql2/                     # (Planned P3) OGC CQL2 1.0 parser, AST & predicate pushdown
│   └── writer/                   # (Planned P3) GeoParquet 1.1/2.0 writer with bbox covering
├── cmd/                          # (Planned P1-P3) Native CLI entrypoint
├── docs/
│   ├── ARCHITECTURE.md           # Layered Sans-IO design & data flow
│   ├── PROPOSAL.md               # Project scope, standards alignment & verification strategy
│   └── DEVELOPMENT_PLAN.md       # Phased milestones, oracle testing & release plan
├── THIRD_PARTY.md                # Upstream specifications & differential-testing baselines
└── .github/workflows/ci.yml      # Multi-target CI (native, js, wasm-gc)
```

## Target Standards & Verification

Every core component is developed against formal specifications and cross-checked with independent reference implementations (see [THIRD_PARTY.md](THIRD_PARTY.md)):

| Area | Specification | Independent Reference Oracle |
| :--- | :--- | :--- |
| Geospatial Parquet | OGC GeoParquet v1.1.0 & v2.0.0 | `planetlabs/gpq`, GeoPandas, DuckDB Spatial |
| File Format | Apache Parquet Format 2.11+ (`Geospatial.md`) | PyArrow, DuckDB |
| Geometry Encoding | ISO/IEC 13249-3 WKB & GeoArrow v0.2 | GDAL/OGR, Shapely |
| Query Filtering | OGC API Features — Part 3: CQL2 1.0.0 | `pygeofilter` / OGC CQL2 conformance vectors |

## Quick Start

Requires MoonBit 1.0 RC1 (`moon` toolchain):

```bash
# Check formatting and compile/test across all targets
moon fmt --check
moon check --target wasm-gc
moon test --target native
moon test --target js
moon test --target wasm-gc
```

## Roadmap

See [docs/DEVELOPMENT_PLAN.md](docs/DEVELOPMENT_PLAN.md) for the full 4-week milestone schedule and acceptance checklist:

- [x] **M0**: Module scaffolding, `bbox` spatial pruning core, GeoParquet 1.1/2.0 metadata & validation types, Sans-IO HTTP Range planner, multi-target CI.
- [ ] **M1**: Parquet `PAR1` footer & Thrift Compact decoder, GeoParquet 1.1/2.0 schema validator, `inspect` & `validate` CLI.
- [ ] **M2**: Page/compression decoding, WKB & GeoArrow geometry reader, row-group spatial pruning & range execution.
- [ ] **M3**: OGC CQL2 1.0 filter engine with predicate pushdown, GeoParquet writer with `covering.bbox`, GeoJSON/WKT export.
- [ ] **M4**: Differential oracle test suite against GDAL/DuckDB/GeoPandas/gpq, browser Wasm-GC map playground, `mooncakes.io` release.

## License

Licensed under the [Apache License, Version 2.0](LICENSE).
