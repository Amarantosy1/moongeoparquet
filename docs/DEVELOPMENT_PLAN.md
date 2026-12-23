# MoonGeoParquet 分阶段开发规划（4 周交付路线）

本规划面向单人/小队 4 周高密度交付节奏设计，采用**「先建验证闭环、再逐层填实内核、每阶段可独立验收」**的增量开发策略，所有阶段严格维护连续、原子化的 Git 提交记录。

---

## 阶段总览

| 阶段 | 周期 | 核心目标 | 里程碑交付物 | 验收门禁 |
| :--- | :--- | :--- | :--- | :--- |
| **M0** | Day 1–2 | 工程底座与 Sans-IO 基础原语 | `bbox`、`metadata`、`range` 包 + CI 矩阵 | 三端（`native`/`js`/`wasm-gc`）`check` & `test` 全绿 |
| **M1** | Week 1 | Parquet Footer 解码 + GeoParquet 1.1/2.0 校验器 | `src/thrift` + `src/metadata` JSON/Schema 校验 + CLI `inspect`/`validate` | 对拍 `opengeospatial/geoparquet` 样例与 `gpq validate` 结果一致 |
| **M2** | Week 2 | 数据页解码 + WKB/GeoArrow + 行组空间剪枝 | `src/parquet` + `src/wkb` + Range 剪枝执行链路 | 100+ 真实/合成 GeoParquet 1.1 & 2.0 文件逐要素对拍 `GeoPandas` 零误差 |
| **M3** | Week 3 | OGC CQL2 1.0 查询引擎 + GeoParquet Writer | `src/cql2` + `src/writer` + CLI `query`/`convert` | `query` 结果与 `DuckDB Spatial` 对拍一致；写出文件通过 `gpq validate` |
| **M4** | Week 4 | 浏览器 Wasm-GC Playground + 基准评测 + 发布 | 零后端网页预览器 + 性能/体积报告 + `mooncakes.io` v0.1.0 | 在线 Demo 可交互体验；500+ 测试全绿；发布公开文档 |

---

## 分周详细任务拆解

### M0：仓库初始化与 Sans-IO 原语（已完成基础骨架）
- [x] 建立 Apache-2.0 许可、`.gitignore`、`THIRD_PARTY.md` 与分层架构文档。
- [x] 实现 `src/bbox`：NaN 安全的 2D/3D `BBox`、相交/包含/合并运算、经度跨日期变更线（antimeridian）检测与 Row-Group 剪枝判定。
- [x] 实现 `src/metadata`：GeoParquet 1.1.0 `geo` 元数据结构（`version` / `primary_column` / `columns` / `encoding` / `geometry_types` / `edges` / `orientation` / `covering.bbox`）与 GeoParquet 2.0 原生 `GEOMETRY`/`GEOGRAPHY` 逻辑类型模型及校验诊断码。
- [x] 实现 `src/range`：无 I/O 的 HTTP `Range` 字节区间规划器（Footer 探测区间、多列 chunk 区间合并、Gap 阈值与最大单请求字节限制）。
- [x] 配置 `.github/workflows/ci.yml` 三后端自动检查流水线。

### M1（第 1 周）：Parquet Thrift Footer 与规范校验器
1. **`src/thrift`（Thrift Compact Protocol 解码器）**
   - 实现 Varint / ZigZag、Field delta header、Struct/List/Map/Binary/Double/I32/I64 解码与嵌套深度限制。
   - 解码 Parquet `FileMetaData`、`SchemaElement`、`LogicalType`（含 Parquet 2.11+ `GeometryType` / `GeographyType`）、`RowGroup`、`ColumnChunk`、`Statistics` 与 `GeospatialStatistics`。
2. **`src/metadata`（JSON 解析与 1.1/2.0 双轨合规检查）**
   - 解析 `key_value_metadata["geo"]` JSON 字符串，实现规范规则校验（必填字段、合法 `encoding`、合法 `geometry_types`、合法 `bbox` 长度 4/6、`covering.bbox` 对应 Schema 列存在性与数值类型核验、1.1 与 2.0 元数据冲突检测）。
3. **CLI v0.1（`cmd/moongeoparquet`）**
   - `inspect <file>`：输出文件版本（1.0/1.1/2.0）、坐标系摘要、Row-Group 数量、几何列编码、每行组 BBox 与字节分布。
   - `validate <file>`：输出机器可读 JSON 与人类可读错误定位报告。
4. **M1 黄金验证**
   - 拉取 `opengeospatial/geoparquet/examples` 与 PyArrow 生成的正/反例文件，对比 `gpq validate` 校验结论。

### M2（第 2 周）：数据页解码、WKB/GeoArrow 与空间剪枝
1. **`src/parquet`（列页解码引擎）**
   - 支持 `DataPage`（v1）与 `DataPageV2`、Definition/Repetition Levels（RLE/Bit-Packed Hybrid）、`PLAIN` 与 `RLE_DICTIONARY` 编码。
   - 压缩编解码：纯 MoonBit 实现 `UNCOMPRESSED`、Snappy 块解压、Gzip/Deflate 解压（零 C 依赖，显式解压后上限防压缩炸弹）。
2. **`src/wkb`（几何编解码与 GeoJSON/WKT 输出）**
   - 支持 ISO/OGC WKB（2D/Z/M/ZM，小端/大端）与 EWKB SRID 解析，覆盖 `Point`、`LineString`、`Polygon`、`Multi*`、`GeometryCollection`。
   - 支持 GeoParquet 1.1 原生几何编码（`point`、`linestring`、`polygon`）读取。
   - 输出标准 RFC 7946 GeoJSON 与 WKT 字符串。
3. **空间剪枝与 Range 闭环**
   - 将 `metadata` 解析出的每行组 `GeospatialStatistics.bbox` 或 `covering.bbox` 统计接入 `bbox::prune_row_groups` 与 `range::plan_column_reads`。
   - 产出**行组跳过率**与**字节节省率**统计指标。

### M3（第 3 周）：OGC CQL2 1.0 查询引擎与 GeoParquet Writer
1. **`src/cql2`（OGC CQL2 1.0 过滤引擎）**
   - 实现 CQL2-Text 词法/语法解析器与 CQL2-JSON 解析器。
   - 支持空间谓词：`BBOX`、`S_INTERSECTS`、`S_WITHIN`、`S_CONTAINS`、`S_DISJOINT`（基于鲁棒 2D 射线/线段相交判定）。
   - 支持属性谓词：`=`、`<>`、`<`、`<=`、`>`、`>=`、`BETWEEN`、`IN`、`IS NULL`、`LIKE` 与 `AND`/`OR`/`NOT`。
   - **谓词下推优化**：从 AST 自动提取空间保守包围盒与标量区间，在读取数据页前先剪枝 Row-Group。
2. **`src/writer`（GeoParquet 1.1.0 写出器）**
   - 支持从 GeoJSON FeatureCollection 或结构化几何流写入合规 Parquet 文件。
   - 自动计算全局 `bbox` 与每要素 `bbox` 结构体列，并按 GeoParquet 1.1.0 规范写入 `covering.bbox` 与 `geo` 元数据。
3. **CLI v0.2**
   - `query <file> --filter "<cql2>" [--bbox ...] [--columns ...] --format geojson|wkt|geoparquet`
   - `convert <input.geojson> <output.parquet>`

### M4（第 4 周）：验证矩阵、Wasm-GC 浏览器 Playground 与发布
1. **大规模黄金对拍（Differential Oracle Suite）**
   - 使用 Python 脚本（`geopandas` + `pyarrow` + `duckdb`）批量生成覆盖 2D/3D、带孔多边形、多行组空间分布、跨日期变更线、NULL 几何、GeoParquet 1.1 与 2.0 原生类型的测试集（100+ 文件，500+ 断言），逐条比对 `moongeoparquet` 输出。
   - 加入 Fuzz / 畸形字节流测试（截断 Footer、非法 Varint、超大解压声明），确保 0 panic、全量返回带偏移量的结构化错误。
2. **零后端浏览器 Wasm-GC Playground（GitHub Pages）**
   - 编译 `moongeoparquet` 为 `wasm-gc` 模块（目标 < 300 KB gzip）。
   - 支持拖入本地 `.parquet` 或输入支持 CORS/Range 的远程 GeoParquet URL（含内置示例数据集）。
   - 界面展示：GeoParquet 1.1/2.0 合规体检、Row-Group 剪枝命中可视化（跳过多少字节）、CQL2 过滤框与 Canvas/Leaflet 地图实时渲染。
3. **基准测试与生态发布**
   - 输出可复现基准报告：Wasm 产物体积对比、10 万要素过滤耗时、远程 Range 请求节省流量比例。
   - 完善文档与示例，发布至 `mooncakes.io`。

---

## Git 分段 Commit 规范

本项目严格遵循 Conventional Commits，并按模块与验证闭环分段提交，确保开发轨迹清晰可追溯：

- `chore:` 构建配置、许可、目录与工具链升级
- `docs:` 架构文档、规范对齐说明、示例与评测报告
- `feat(<pkg>):` 单一模块的独立能力增量（每次提交伴随对应 `*_wbtest.mbt` 或 `*_test.mbt`）
- `test(<pkg>):` 对拍语料、边界回归与畸形输入防护测试
- `perf(<pkg>):` 经基准测试验证的性能或 Wasm 体积优化
- `ci:` GitHub Actions 与自动化对拍流水线变更
