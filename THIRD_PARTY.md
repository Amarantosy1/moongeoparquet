# Upstream Specifications and Reference Baselines

`moongeoparquet` is an independent pure-MoonBit implementation. To comply with open-source attribution rules and keep formal specifications distinct from third-party reference tools, this document records both groups separately.

## 1. Formal Specifications

| Specification | Version / Release | Repository / Source | License / Terms |
| :--- | :--- | :--- | :--- |
| **OGC GeoParquet** | v1.1.0 & v2.0.0 (2026-11-05) | https://github.com/opengeospatial/geoparquet | Apache-2.0 |
| **Apache Parquet Format** (incl. `Geospatial.md`) | 2.11.0 – 2.14.0 | https://github.com/apache/parquet-format | Apache-2.0 |
| **OGC API — Features, Part 3: CQL2** | cql2-1.0.0 | https://github.com/opengeospatial/ogcapi-features | OGC Document License / Apache-2.0 schemas |
| **GeoArrow Specification** | v0.2.0 | https://github.com/geoarrow/geoarrow | Apache-2.0 |
| **RFC 7946: The GeoJSON Format** | RFC 7946 | https://datatracker.ietf.org/doc/html/rfc7946 | IETF |

## 2. Independent Reference Oracles (Differential Testing Only)

The following external open-source projects are **not** linked as runtime dependencies of `moongeoparquet`. They are used solely in offline validation scripts and CI differential-testing harnesses to generate golden corpora and verify byte/feature equivalence:

| Reference Tool | Baseline Version | Repository | License | Validation Role |
| :--- | :--- | :--- | :--- | :--- |
| **gpq** | v0.24.0 | https://github.com/planetlabs/gpq | Apache-2.0 | GeoParquet schema compliance & validation parity |
| **GDAL / OGR** | 3.10+ | https://github.com/OSGeo/gdal | MIT | WKB/GeoJSON conversion & GeoParquet interoperability |
| **DuckDB Spatial** | 1.2+ | https://github.com/duckdb/duckdb-spatial | MIT | Row-group spatial filtering & CQL2/SQL query parity |
| **GeoPandas / PyArrow** | latest stable | https://github.com/geopandas/geopandas | BSD-3-Clause | Synthetic fixture generation (1.1 covering bbox & 2.0 native types) |

## 3. Compliance Statement

- `moongeoparquet` does not claim official OGC certification.
- All runtime library code under `src/` is written cleanly in MoonBit under the Apache-2.0 license with zero copied C/C++/Go/Rust source code.
- Any test fixtures derived from `opengeospatial/geoparquet/examples` retain their upstream Apache-2.0 attribution.
