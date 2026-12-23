# MoonGeoParquet Architecture

## Design Principles

1. **Sans-IO Core**: All binary parsing, metadata validation, spatial bounding-box pruning, HTTP byte-range planning, geometry decoding, and CQL2 evaluation are pure, deterministic functions over `Bytes` and explicit slices — no hidden network sockets, filesystem calls, or wall-clock dependencies inside `src/`.
2. **Dual-Generation GeoParquet Support**:
   - **GeoParquet 1.1.0**: Reads/writes the `geo` key-value Parquet footer JSON metadata, `encoding` (`WKB`, `point`, `linestring`, `polygon`, `multipoint`, `multilinestring`, `multipolygon`), `crs` (PROJJSON), `edges` (`planar` / `spherical`), `orientation`, and `covering.bbox` column descriptors.
   - **GeoParquet 2.0.0**: Supports Parquet 2.11+ native `GEOMETRY` and `GEOGRAPHY` logical types in the Parquet Thrift schema and consumes per-row-group `GeospatialStatistics` (`bbox` + `geospatial_types`) directly without requiring auxiliary covering columns.
3. **Bounded Resource Safety**: Every decoder accepts explicit limits (`max_footer_bytes`, `max_page_bytes`, `max_vertices`, `max_nesting_depth`) so untrusted remote files cannot trigger unbounded allocations in browser Wasm-GC or native CLI environments.
4. **Multi-Backend Parity**: Core packages target `wasm-gc`, `js`, and `native` identically. Thin host adapters (CLI file/HTTP I/O on Native; `fetch` with `Range` headers in JS/Wasm browser Playground) sit strictly outside `src/`.

## Layered Module Diagram

```text
+-----------------------------------------------------------------------+
|                    Host Adapters (Thin I/O Shells)                    |
|   Native CLI (cmd/)              Browser Playground (Wasm-GC + JS)    |
+----------------------------------+------------------------------------+
                                   |
                                   v
+-----------------------------------------------------------------------+
|                     Query & Serialization Layer                       |
|  src/cql2/    OGC CQL2 1.0 (Text/JSON) AST, Evaluator & Pushdown      |
|  src/writer/  GeoParquet 1.1/2.0 Writer + Auto covering.bbox          |
+----------------------------------+------------------------------------+
                                   |
                                   v
+-----------------------------------------------------------------------+
|                    Spatial Index & Geometry Layer                     |
|  src/bbox/    NaN-safe 2D/3D BBox, Intersection/Containment/Pruning   |
|  src/wkb/     ISO WKB + GeoArrow Native Geometry Codec + GeoJSON/WKT  |
+----------------------------------+------------------------------------+
                                   |
                                   v
+-----------------------------------------------------------------------+
|                  Cloud-Native Parquet Storage Layer                   |
|  src/metadata/  GeoParquet 1.1 `geo` JSON + 2.0 Native Schema Model   |
|  src/range/     Sans-IO HTTP Range Planner & Coalescing Scheduler     |
|  src/thrift/    Parquet Thrift Compact Protocol Footer Decoder        |
|  src/parquet/   DataPage v1/v2, Plain/RLE_DICT, Uncompressed/Snappy/Zstd
+-----------------------------------------------------------------------+
```

## Cloud-Native Query Execution Flow (Sans-IO)

1. **Footer Probe**: Caller passes total file length to `range::plan_footer_probe(file_size, tail_hint)`. The planner returns a single suffix byte range (default 64 KiB) to fetch the `PAR1` magic bytes, 4-byte footer length, and Thrift `FileMetaData`.
2. **Metadata & Statistics Resolution**: `thrift` + `metadata` decode the Parquet schema, detect GeoParquet 2.0 native `GEOMETRY`/`GEOGRAPHY` columns and/or 1.1 `geo` JSON metadata, and extract per-row-group bounding boxes (from `GeospatialStatistics` in 2.0 or `covering.bbox` min/max column statistics in 1.1).
3. **Predicate Pushdown & Row-Group Pruning**: `cql2` compiles the user's spatial/attribute query into a pruning envelope (`BBox`) plus row-level filter AST. `bbox::prune_row_groups` eliminates non-intersecting row groups before any geometry data page is fetched.
4. **Coalesced Range Planning**: `range::plan_column_reads` merges adjacent or near-adjacent byte spans (configurable `max_gap` and `max_range_bytes`) for only the projected columns of surviving row groups.
5. **Streaming Decode & Exact Evaluation**: Surviving pages are decoded via `parquet` + `wkb`, evaluated against exact spatial/attribute predicates, and emitted as structured records, GeoJSON, WKT, or a new filtered GeoParquet file.
