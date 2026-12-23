# Upstream Specifications, Reused Libraries, and Reference Baselines

`moongeoparquet` is an independent Apache-2.0 project. This document separates: (1) formal specifications, (2) MoonBit ecosystem dependencies reused at runtime, (3) external tools used solely for offline differential verification, and (4) academic/engineering references.

## 1. Formal Specifications

| Specification | Version / Release | Source | License / Terms |
| :--- | :--- | :--- | :--- |
| **OGC GeoParquet** | v1.1.0 & v2.0.0 (2026-11-05) | https://github.com/opengeospatial/geoparquet | Apache-2.0 |
| **Apache Parquet Format** (`Geospatial.md`, `parquet.thrift`) | 2.11.0 – 2.14.0 | https://github.com/apache/parquet-format | Apache-2.0 |
| **RFC 7946: The GeoJSON Format** | RFC 7946 | https://datatracker.ietf.org/doc/html/rfc7946 | IETF |
| **RFC 9110: HTTP Semantics** (`Range`, `206`, `Content-Range`, `ETag`) | RFC 9110 | https://datatracker.ietf.org/doc/html/rfc9110 | IETF |

## 2. Planned / Evaluated MoonBit Ecosystem Reuse (Apache-2.0)

| Package | Repository | Role in MoonGeoParquet | Reuse Boundary |
| :--- | :--- | :--- | :--- |
| `gaato/zstd`, `gaato/snappy`, `gaato/deflate` | https://github.com/gaato/codecs.mbt | Parquet DataPage decompression (ZSTD, Raw Snappy, Gzip) with explicit memory limits | Runtime dependency in `src/decode` (planned M1–M2) |
| `ggbond44439/moon_geocodec` | https://github.com/ggbond44439/moon-geocodec | ISO WKB / EWKB parsing and GeoJSON/WKT formatting with `GeoLimits` | Runtime dependency in `src/decode` (planned M1–M2) |
| `superbigcup325/colenc` | https://github.com/superbigcup325/colenc | Evaluated for Parquet page-level encodings (PLAIN / RLE / Dictionary) | Under compatibility evaluation for MoonBit 1.0 RC1 |

## 3. Independent Reference Oracles & Benchmark Data (Offline / CI Only)

None of the following projects are linked into `moongeoparquet`'s runtime library. They are used exclusively for differential correctness checking, corpus generation, and comparative benchmarking:

| Tool / Dataset | Source | License | Role |
| :--- | :--- | :--- | :--- |
| **DuckDB Spatial** | https://github.com/duckdb/duckdb-spatial | MIT | Full-scan ground-truth spatial query oracle |
| **PyArrow / GeoPandas / Shapely** | https://github.com/geopandas/geopandas | BSD-3-Clause | Controlled test corpus generation (1.1 & 2.0, Hilbert vs random order) and exact geometry oracle |
| **geoparquet-validator** | https://github.com/geoparquet/geoparquet-validator | Apache-2.0 | Cross-check for GeoParquet 1.0/1.1/2.0 metadata compliance findings |
| **geoparquet-io (`gpio`)** | https://github.com/geoparquet/geoparquet-io | Apache-2.0 | Best-practice Hilbert-ordered test file generation |
| **gpio-test benchmark corpus** | https://source.coop/cholmes/gpio-test | Public test data | Real-world benchmark evaluation corpus |
| **Overture Maps** | https://github.com/OvertureMaps/data | MIT / ODbL / CDLA | Real-world GeoParquet production samples |

## 4. Engineering & Academic References

- Dominik Durner, Viktor Leis, Thomas Neumann. *"Exploiting Cloud Object Storage for High-Performance Analytics"*, PVLDB 16(11): 2769–2782, 2023. https://www.vldb.org/pvldb/vol16/p2769-durner.pdf
- Apache Arrow `object_store::coalesce_ranges` & Arrow C++ `PreBuffer` (`hole_size_limit` / `range_size_limit`): https://github.com/apache/arrow-rs-object-store, https://arrow.apache.org/docs/cpp/api/formats.html
- `hyparam/hyparquet` (`src/plan.js`, `src/metadata.js`, `src/geoparquet.js`): https://github.com/hyparam/hyparquet

## 5. Compliance Statement

- `moongeoparquet` does not claim official OGC certification.
- All code authored in this repository is licensed under Apache-2.0; reused packages retain their upstream licenses and attribution.
