# MoonGeoParquet — 项目申报书

## 1. 项目定位与核心研究问题

**MoonGeoParquet** 是一个纯 MoonBit 实现的**面向云原生地理数据的预算约束空间查询与可验证字节范围优化引擎**，核心规划与校验逻辑完全独立于宿主运行环境，可编译至 **Native、JavaScript 与 Wasm-GC** 三个后端。

**核心研究问题**：在保证空间剪枝正确性（零漏检、对不安全或缺失统计严格保守保留）的条件下，如何结合 GeoParquet 1.1 `covering.bbox` 与 2.0 原生 `GeospatialStatistics`、列投影及网络成本模型，在硬流量预算与单请求约束下以尽可能低的 I/O 成本访问远程大规模 GeoParquet 文件，并在执行后对实际 HTTP Range 行为进行字节级对账？

## 2. 真实痛点与现有生态缺口（源码级核实）

经对 MoonBit 及国际 GeoParquet 生态进行源码级调研，存在两类明确且互补的工程缺口：

1. **MoonBit 生态中尚无「远程字节范围局部读取」Parquet/GeoParquet 引擎**：
   - 现有 `mizchi/parquet`、`sgy1023-crt/parquet`、`Tomsabay/moon_parquet`、`superbigcup325/moonlake`、`ihb2032/MoonFrame` 的 Parquet 读取入口均以整份 `Bytes` 或本地整文件为输入（属于「读入整文件后选择性解码」），不支持独立 Footer 尾部探测、嵌套 `bbox.*` 统计提取与 Parquet 2.11+ 原生 `GeospatialStatistics`（字段 17）。
   - 同时，MoonBit 社区已有成熟的 Apache-2.0 编解码包（`gaato/zstd`、`gaato/snappy`、`gaato/deflate`、`ggbond44439/moon_geocodec`），可直接复用而非重复造轮子。
2. **现有云原生 Parquet 客户端缺乏硬预算拒止、双代空间统计统一解释与执行后对账**：
   - 浏览器侧已有极轻量的纯 JS 工具 `hyparam/hyparquet`（~10 KB gzip），Rust 侧有 `arrow-rs` (`object_store`)、`geoparquet-validator`、`GeoPQ Workbench`。
   - 但核查源码可见：`arrow-rs` `coalesce_ranges` 与 `hyparquet` `src/plan.js` 均采用固定间隔阈值（如 `8 KiB` / `1 MiB`），`hyparquet` `src/filter.js` 尚未内置 GeoParquet 2.0 `geospatial_statistics.bbox` 空间剪枝，且在缓存未命中时静默回退直接读取；它们均不提供**硬总读取字节预算（执行前拒止而非静默下载）**与**执行后 HTTP 206 / ETag / 字节数对账凭据**。

## 3. 对标标准、复用边界与独立参考基线

- **对标规范**：
  - OGC GeoParquet v1.1.0 & v2.0.0（2026-11-05 发布）；
  - Apache Parquet Format 2.11–2.14（`Geospatial.md` 与 `parquet.thrift` 中 `LogicalType` 字段 17/18 及 `ColumnMetaData` 字段 17）；
  - RFC 9110 HTTP Range / `206 Partial Content` / `Content-Range` / `ETag` 语义。
- **生态复用（详见 `THIRD_PARTY.md`）**：解压层复用 `gaato/zstd`、`gaato/snappy`、`gaato/deflate`，WKB/GeoJSON 复用 `ggbond44439/moon_geocodec`；自研核心聚焦于 Footer-only 解析、CRS 感知的 1.1/2.0 保守剪枝、预算约束字节范围优化器与可审计读取执行器。
- **独立参考基线**：DuckDB Spatial + PyArrow + Shapely 作为全量扫描正确性 Oracle；`geoparquet-validator` 作为规范诊断交叉参考；不声称 OGC 官方认证。

## 4. 核心交付边界（P0 关键路径 vs 非目标）

- **P0 关键路径（4 周聚焦交付）**：
  1. **CRS 感知的 1.1 / 2.0 统一保守空间剪枝**：区分 `GeographicCrs84`、`Projected`、`Unknown`，显式处理 1.1 `covering.bbox` 反经线不安全性、2.0 `GeospatialStatistics` 回绕规则、`NaN`/空几何与缺失统计，每个 Row Group 输出机器可读 `PruneDecision`。
  2. **预算约束字节范围优化器**：基于顺序成本模型 $T = k \cdot \text{RTT} + B / \text{BW}$，在 `max_total_bytes`、`max_range_bytes`、`max_requests` 约束下实现规范化去重、$O(n \log n)$ 排序间隔贪心与有界 1D 动态规划精确求解；预算不可满足时执行前明确拒止。
  3. **Tail-Only Footer 解码 + 局部列块解码**：仅读取尾部字节解析 `FileMetaData`，随后仅请求计划命中的列块字节，复用 `gaato/*` 与 `moon_geocodec` 完成精确几何过滤。
  4. **可验证执行计划与 HTTP 对账**：输出 JSON `QueryPlan` 与 `ExecutionReceipt`，覆盖 HTTP `206` vs `200` 整文件回退拦截、`ETag` 漂移检测与超预算熔断。
  5. **早期验证的 Wasm-GC 浏览器工作台 + 4 基线基准评测**：第 1 周即验证 Wasm-GC 浏览器端链路；在真实数据集（Overture Maps、GeoParquet 官方样例、`source.coop/cholmes/gpio-test` 及受控空间排序/随机排序对照集）上实测 4 条基线的字节与请求开销。
- **明确降级/非目标**：完整 OGC CQL2 语法、通用 GeoParquet Writer、GeoArrow 嵌套列解码及重型 3D/WebGL 地图 UI 不进入本期关键路径。

## 5. 验证与评测方案

- **三后端 CI**：GitHub Actions 在 `native` / `js` / `wasm-gc` 执行 `moon fmt --check`、`moon check`、`moon test`、`moon build`。
- **差分与对抗测试**：对照 DuckDB Spatial / Shapely 验证零漏检（仅对统计可信文件声称无漏检，不声称仅凭 Footer 能识破人为伪造统计）；通过可控限速/故障注入 HTTP 测试服务验证 `206`/`200`/`416`/`ETag` 漂移/截断响应/畸形 Footer。
- **4 基线实测**：全量扫描 vs 剪枝不合并 vs 固定间隔阈值合并 vs 预算约束自适应优化，完整报告原始大小、Footer 大小、必要字节、额外填充字节、实际请求数、实际响应字节、耗时、峰值内存与 Wasm-GC 体积。
