# MoonGeoParquet Architecture & Algorithm Specification

## 1. Design Principles

1. **Strict Separation of Remote Partial I/O and Core Planning**: The core engine never accepts a whole-file `Bytes` blob as its primary cloud query abstraction. Every remote operation flows through `ByteRangeReader`, enabling Native CLI (`pread` / HTTP Range), JS, and Browser Wasm-GC (`fetch` with `Range`) to share the exact same planner and reconciliation state machine.
2. **Conservative Spatial Soundness**:
   - **Never silently drop matching features**. Pruning is permitted only when CRS compatibility is established and statistics semantics are safe.
   - **Geographic vs Projected CRS**: Antimeridian wraparound (`xmin > xmax`) is valid *only* for geographic CRS (`OGC:CRS84` within `[-180, 180] x [-90, 90]`). In projected CRS (e.g., `EPSG:3857`), `xmin > xmax` is an invalid bound and forces conservative retention plus a diagnostic finding.
   - **GeoParquet 1.1 `covering.bbox` vs 2.0 `GeospatialStatistics`**: Per the GeoParquet 1.1 specification, `covering.bbox` row-group min/max statistics are **not sound for geometries crossing the antimeridian**; if antimeridian crossing is detected or suspected on a 1.1 covering column, the row group is conservatively kept. GeoParquet 2.0 native `GeospatialStatistics.bbox` explicitly supports X-axis antimeridian wraparound per Apache Parquet `Geospatial.md`.
   - **Missing / Unknown / Empty**: Missing statistics or unknown/mismatched CRS force `Kept(..., conservative=true)`. Only explicitly verified `EmptyGeometryOnly` row groups may be pruned without coordinates.
   - **Non-claim on forged statistics**: Footer-only planning assumes trusted, spec-compliant producer statistics; it cannot detect intentionally forged bounding boxes without scanning the geometry pages.
3. **4-Tier Diagnostic Semantics**: Metadata and schema checks explicitly classify findings into `SpecViolation`, `PerfAdvice`, `Unsupported`, and `Indeterminate` (never conflating missing schema context or unsupported codecs with spec violations).
4. **Hard Budget Enforcement & Post-Execution Reconciliation**: If required bytes exceed `max_total_bytes` (or `(max_total_bytes, max_requests)` is infeasible), planning fails upfront with `BudgetUnsatisfiable`. During execution, `AuditedRangeReader` verifies HTTP `206`, `Content-Range`, `ETag` stability, and cumulative bytes received; if a server ignores `Range` and streams `200 OK`, execution aborts rather than silently downloading the full file, and `ExecutionReceipt.complete_result` is strictly `false`.

## 2. Layered Module Architecture

```text
+---------------------------------------------------------------------------+
|                         Thin Runtime Adapters                             |
|  adapters/native_cli (pread / HTTP)    adapters/wasm_browser (fetch Range)|
+------------------------------------+--------------------------------------+
                                     | implements ByteRangeReader
                                     v
+---------------------------------------------------------------------------+
|                 Audited Execution & Reconciliation Layer                  |
|  src/io/      ByteRangeReader, MemoryRangeReader, AuditedRangeReader,     |
|               ExecutionReceipt (HTTP 206 / Content-Range / ETag / Budget) |
+------------------------------------+--------------------------------------+
                                     | executes
                                     v
+---------------------------------------------------------------------------+
|              Verifiable Spatial Query Planner (Pure Sans-IO)              |
|  src/planner/ QueryRequest -> QueryPlan (JSON) -> ExecutionReceipt        |
|    ├── src/footer/   Tail-only PAR1 + Thrift Compact FileMetaData decoder |
|    ├── src/metadata/ GeoParquet 1.1 `geo` JSON + 2.0 schema validator     |
|    ├── src/bbox/     CRS-aware Envelope & conservative pruning decisions  |
|    └── src/range/    Network cost model + budget-bounded coalescer        |
+------------------------------------+--------------------------------------+
                                     | decodes only fetched column chunks
                                     v
+---------------------------------------------------------------------------+
|               Partial Column-Chunk Decoder (Ecosystem Reuse)              |
|  src/decode/  Disjoint-slice DataPage v1/v2 + column projection           |
|    ├── gaato/snappy, gaato/zstd, gaato/deflate (Apache-2.0)               |
|    └── ggbond44439/moon_geocodec (ISO WKB -> Geometry / GeoJSON)          |
+---------------------------------------------------------------------------+
```

## 3. Budget-Bounded Byte-Range Optimization Algorithm

### 3.1 Input Normalization & Safety Invariants
Given `file_size : Int64` and raw required column-chunk intervals `{[s_j, e_j)}`:
1. Validate every span satisfies `0 <= s_j < e_j <= file_size` using overflow-safe `Int64` checks.
2. Sort spans by `(start, end)` using $O(n \log n)$ merge sort.
3. Merge overlapping or touching required intervals (`next.start <= cur.end`) into $n$ strictly disjoint intervals $I_1, \dots, I_n$ with strictly positive gaps $g_i = s_{i+1} - e_i > 0$. This guarantees **zero duplicate byte fetches**.
4. Enforce single-span limit $L_{\max}$ (`max_range_bytes`): if any $e_i - s_i > L_{\max}$, either split it into $\lceil (e_i - s_i) / L_{\max} \rceil$ contiguous sub-spans (when `allow_split_oversized = true`) or return `SingleSpanExceedsLimit`.

### 3.2 Sequential Cost Model
Let $R_{\text{req}} = \sum_{i=1}^n (e_i - s_i)$ be total required bytes, $L = \text{RTT}$ (seconds), and $W = \text{BW}$ (bytes/second). For a merged plan issuing $k$ requests totaling $B = R_{\text{req}} + \sum_{i \in M} g_i$ bytes:
$$T(k, B) = k \cdot L + \frac{B}{W}$$
Merging gap $g_i$ reduces $k$ by 1 and increases $B$ by $g_i$, yielding net time change $\Delta T(g_i) = g_i / W - L$. The break-even gap is $g^* = L \cdot W$.

### 3.3 Exact Solvers by Constraint Regime

1. **Unconstrained single-span cap ($L_{\max}$ non-binding) + total budget $B_{\max}$ + request cap $K_{\max}$ — Sorted-Gap Greedy ($O(n \log n)$)**:
   - Feasibility: if $R_{\text{req}} > B_{\max}$, return `BudgetUnsatisfiable`. Let extra padding budget $P_{\max} = B_{\max} - R_{\text{req}}$.
   - Mandatory merges for $K_{\max}$: if $K_{\max} < n$, merge the $m_{\min} = n - K_{\max}$ smallest gaps; if their sum exceeds $P_{\max}$, return `BudgetUnsatisfiable`.
   - Profitable merges: continue merging remaining gaps $g_i < g^*$ in ascending order while cumulative padding $\le P_{\max}$.
   - **Optimality**: Each merge yields identical reward $L$ at weight $g_i$, so ascending-gap greedy is globally optimal.
2. **Joint tight constraints ($B_{\max} + L_{\max} + K_{\max}$) — Bounded 1D Dynamic Programming**:
   - Greedy can fail when a small gap creates a medium span that blocks two adjacent merges under $L_{\max}$ (e.g., lengths `[4, 2, 2, 4]`, gaps `[2, 1, 2]`, $L_{\max} = 8$: greedy yields 3 requests; DP skips the middle gap and yields 2 requests `[8, 8]`).
   - For $n \le 256$, let $D[i][k]$ be the minimum total bytes to cover $I_1 \dots I_i$ in exactly $k$ requests with each merged span length $\le L_{\max}$:
     $$D[i][k] = \min_{\substack{0 \le j < i \\ e_i - s_{j+1} \le L_{\max}}} \Big( D[j][k - 1] + (e_i - s_{j+1}) \Big)$$
   - Select the feasible $k \le \min(n, K_{\max})$ with $D[n][k] \le B_{\max}$ minimizing $T(k, D[n][k])$ and backtrack the exact spans.
   - For $n > 256$, fall back to $L_{\max}$-checked sorted-gap greedy and record `planner_algorithm = "greedy_budget_fallback"` in `QueryPlan`.

### 3.4 Model Limitations (Explicitly Documented)
`estimated_time_ms` is a **planning heuristic**, not a wall-clock guarantee. Real HTTP/2 multiplexing, browser per-origin connection caps (typically 6), CDN edge cache hits, TCP slow start, and transient retries are not predicted statically and are instead observed and recorded in `ExecutionReceipt`.
