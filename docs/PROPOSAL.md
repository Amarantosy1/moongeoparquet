# MoonGeoParquet — 项目申报书

## 1. 项目定位与解决的真实问题

**MoonGeoParquet** 是一个纯 MoonBit、零 C/C++ 外部运行时依赖的云原生 **GeoParquet 1.1 / 2.0 读写、规范校验与 OGC CQL2 空间查询引擎**，同一份源码编译到 **Wasm-GC、Native 与 JavaScript** 三个后端。

当前云原生矢量地理数据（如 Overture Maps 全球建筑/路网、开放政务与科研矢量集）已全面转向 GeoParquet，且 **GeoParquet 2.0** 已于 2026 年 11 月正式发布，将 Apache Parquet 2.11+ 原生 `GEOMETRY` / `GEOGRAPHY` 逻辑类型与行组级 `GeospatialStatistics` 确立为核心基础。但在工程落地中存在明显断层：

1. **浏览器/边缘侧过重**：前端若要离线检视或按空间窗口筛选一个远程 GeoParquet 文件，往往需要引入数十 MB 级的 DuckDB-Wasm，或依赖后端 GDAL/PostGIS 服务中转。
2. **标准演进断档**：大量现有轻量脚本仅支持 GeoParquet 1.0/1.1 的 `geo` JSON 元数据，尚未统一兼容 GeoParquet 2.0 原生 Parquet 空间类型与 `covering.bbox` 双轨剪枝。
3. **MoonBit GIS 生态拼图缺口**：社区目前已有 CRS 投影、PMTiles、COG 栅格、FlatGeobuf、S2、MVT 等项目，但 **GeoParquet 1.1/2.0** 与 **OGC CQL2 1.0** 空间过滤在 MoonBit 生态仍为空白。

## 2. 对标标准与独立参考基线

为保持工程严谨性，严格区分「规范标准」与「外部参考对拍基线」（详见 `THIRD_PARTY.md`）：

- **对标规范**：
  - **OGC GeoParquet v1.1.0 & v2.0.0**（`geo` 元数据协议、`covering.bbox`、Parquet 2.11+ 原生 `GEOMETRY`/`GEOGRAPHY` 逻辑类型与 `GeospatialStatistics`）。
  - **Apache Parquet Format 2.11–2.14**（`PAR1` Footer、Thrift Compact 元数据、DataPage v1/v2、Plain/RLE_DICTIONARY 编码）。
  - **OGC API Features — Part 3: CQL2 1.0.0**（Text / JSON 空间与属性过滤子集：`BBOX`、`S_INTERSECTS`、`S_WITHIN` 及标量比较/布尔组合）。
- **独立参考基线（仅用于离线对拍与 CI 回归，不构成运行时依赖）**：
  - `planetlabs/gpq` v0.24.0（规范合规校验对拍）、`GDAL/OGR` & `GeoPandas/PyArrow`（测试语料生成与 WKB/GeoJSON 转换对拍）、`DuckDB Spatial`（空间查询结果集对拍）。
- **声明边界**：本项目为开源社区独立实现，不声称 OGC 官方认证。

## 3. 为什么选择 MoonBit

- **极小 Wasm-GC 体积与多端一致**：纯 MoonBit 实现可在浏览器端以百 KB 级 Wasm 模块完成远程 HTTP Range 空间剪枝与要素解析，同时编译为原生二进制 CLI 供服务端/CI 批处理。
- **代数数据类型与模式匹配天然适配二进制协议与查询 AST**：Parquet Thrift 结构、WKB 几何变体、GeoParquet 1.1/2.0 双轨元数据及 CQL2 表达式求值均可借助强类型与穷尽匹配消除空指针和隐式越界错误。
- **快编译 + 确定性 Sans-IO 设计**：核心层无隐式 I/O，便于高频运行单元测试、属性测试与大规模黄金对拍测试。

## 4. 范围边界（明确 P0 / P1 与非目标）

- **P0（本期核心交付，完整工程闭环）**：
  1. **Sans-IO 核心**：NaN 安全的 2D/3D `BBox` 空间剪枝、HTTP Range 字节区间合并规划器。
  2. **Parquet Footer & GeoParquet 1.1/2.0 校验器**：完整解析 `PAR1` Footer 与 Thrift Compact Schema，校验 `geo` JSON 元数据及 Parquet 原生 `GEOMETRY`/`GEOGRAPHY` 类型，输出结构化诊断报告（CLI `inspect` / `validate`）。
  3. **几何读取与空间剪枝**：解码 Plain / RLE_DICTIONARY 数据页（支持 Uncompressed / Snappy / Gzip），解析 ISO WKB 及主流 GeoArrow 原生编码，利用 `GeospatialStatistics` / `covering.bbox` 实现 Row-Group 级剪枝。
  4. **OGC CQL2 1.0 过滤与导出**：支持 `BBOX`、`S_INTERSECTS` 及属性条件解析与谓词下推，支持导出 RFC 7946 GeoJSON / WKT。
  5. **GeoParquet Writer**：将 GeoJSON 写出为合法的 GeoParquet 1.1 文件并自动生成 `covering.bbox` 列与统计信息。
  6. **交互式浏览器 Wasm-GC Demo**：零后端加载本地或支持 Range 的远程 GeoParquet 文件，实时展示行组剪枝率、元数据校验结果与地图要素预览。
- **P1（后续迭代扩展）**：Zstd 压缩流、GeoParquet 2.0 Writer、Hilbert 曲线写时空间聚类、完整 OGC CQL2 时间谓词。
- **明确非目标**：不实现完整分布式 SQL 执行器、不做动态坐标系重投影计算（CRS 仅做 PROJJSON 解析与校验，重投影可与社区 CRS 库组合）、不链接 GDAL/Arrow C++ 库。

## 5. 验证方式与交付物

- **自动化验证**：GitHub Actions 三后端矩阵（`native` / `js` / `wasm-gc`）运行 `moon fmt --check`、`moon check`、`moon test`；CI 中集成基于 `opengeospatial/geoparquet` 官方样例及 `PyArrow`/`GeoPandas`/`DuckDB` 生成的黄金对拍套件（目标 500+ 单元与对拍用例，含畸形字节流与资源上限防护测试）。
- **核心交付物**：开源 Apache-2.0 仓库、`mooncakes.io` 发布的库包、Native CLI 工具、可一键运行的浏览器 Wasm-GC Playground 与量化基准测试报告（Wasm 产物体积、行组剪枝跳过字节比、解析吞吐量）。
