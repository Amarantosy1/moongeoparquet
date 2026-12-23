# MoonGeoParquet 四周端到端开发规划

本规划以 **「第 1 周即打通真实端到端链路 + 浏览器 Wasm-GC 可行性验证」** 为最高优先级，严格控制范围，复用 MoonBit 已有 Apache-2.0 生态包，避免后期集成风险。

---

## 阶段总览与验收门禁

| 阶段 | 周期 | 核心目标 | 验收命令 / 可运行产物 | 风险收缩策略 |
| :--- | :--- | :--- | :--- | :--- |
| **M1** | **Week 1** | 重构底座 + 打通首条真实 E2E 链路 + 浏览器 Wasm-GC 早期验证 | `moon fmt --check && moon test --target native/js/wasm-gc`<br>真实 Parquet 文件：Footer 探测 → 保守剪枝 → 预算规划 → `AuditedRangeReader` 读取与对账；Wasm-GC 最小浏览器页可运行 | 若外部压缩/WKB 包在 MoonBit 1.0 RC1 出现局部编译不兼容，先跑通 Uncompressed/Snappy 与最小 WKB 子集，确保 E2E 与 Wasm-GC 第 1 周必通 |
| **M2** | **Week 2** | 接入 ZSTD/Snappy/Deflate + WKB 精确过滤 + DuckDB/PyArrow 差分测试 | `python3 validation/diff_oracle.py`（对照 DuckDB Spatial / Shapely 验证 1.1 & 2.0 零漏检）；覆盖反经线、投影 CRS、缺失统计、超预算拒止回归 | 冷门 Parquet 物理类型与嵌套列表列显式返回 `Unsupported`，优先保障几何列、`bbox` 结构体列与常见标量列 |
| **M3** | **Week 3** | HTTP 协议边界对抗测试 + 真实数据集 4 基线基准评测 | `python3 validation/test_http_edge_cases.py`（206/200/416/ETag/截断/超预算熔断）<br>`python3 validation/run_benchmarks.py`（4 基线对比报告，区分实测与模拟） | 若公网 `source.coop` 在 CI 中抖动，CI 使用可控限速本地 HTTP Server + 真实裁剪样本，大文件全量基准附可复现本地脚本与原始日志 |
| **M4** | **Week 4** | Wasm-GC 查询计划与 HTTP 对账实验室 + 文档收口与 `mooncakes.io` 发布 | GitHub Pages 交互式工作台（行组剪枝可视化 + 4 策略字节轨道对比 + 实时 Range 对账）；发布 `mooncakes.io` 核心包 | 保持 UI 轻量聚焦于「计划与字节账单对比」，不引入重型 3D 地图框架；完整 CQL2 与 Writer 留作后续版本 |

---

## 分周任务明细

### M1（Week 1）：仓库重构 + 端到端垂直切片 + Wasm-GC 早期验证
1. **底座缺陷修复（重构现有 3 包）**
   - `src/bbox`：引入 `CrsClass`、4/6/8 元素 `Envelope`、`SpatialStatsSource`、`PruneDecision`，修复投影 CRS 反经线误判与 1.1 `covering.bbox` 反经线不安全剪枝。
   - `src/metadata`：实现真实 `geo` JSON 解析、`covering.bbox` 严格路径/结构核验、4 级诊断分类（`SpecViolation` / `PerfAdvice` / `Unsupported` / `Indeterminate`）。
   - `src/range`：修复重叠重复读、单段超限、`file_size` 越界与 `Int64` 溢出、$O(n \log n)$ 归并排序；实现网络成本模型、排序间隔贪心与有界 1D DP 预算优化器。
2. **M1 核心链路新增模块**
   - `src/io`：`ByteRangeReader`、`MemoryRangeReader`、`AuditedRangeReader`、`ExecutionReceipt`。
   - `src/footer`：Tail-Only `PAR1` + Thrift Compact 解码器（`FileMetaData`、`SchemaElement`、`LogicalType` 17/18、`ColumnMetaData` 17 `GeospatialStatistics`、`key_value_metadata`、嵌套 `bbox.*` 统计）。
   - `src/planner`：串联上述模块输出机器可读 JSON `QueryPlan` 并执行对账。
3. **浏览器 Wasm-GC 早期验证**
   - 构建最小 Wasm-GC 导出入口与前端 `fetch(..., { headers: { Range } })` 胶水，确认 MoonBit 1.0 RC1 `wasm-gc` 在浏览器中可真实读取 Footer 并输出 `QueryPlan`。

### M2（Week 2）：生态复用解码与差分正确性验证
1. 集成测试并复用 `gaato/snappy`、`gaato/zstd`、`gaato/deflate` 与 `ggbond44439/moon_geocodec`（验证 MoonBit 1.0 RC1 三端兼容与许可证归属）。
2. 实现 `src/decode`：仅对 `BytePlan` 取回的离散字节区间执行列投影与 DataPage v1/v2 解码，并做几何精确相交过滤。
3. 建立 `validation/diff_oracle.py`：使用 PyArrow / GeoPandas / `geoparquet-io` 生成 GeoParquet 1.1（`covering.bbox`）与 2.0（原生 `GEOMETRY`/`GEOGRAPHY`）对照文件（空间排序 vs 随机排序），与 DuckDB Spatial 全扫描结果逐条对拍。

### M3（Week 3）：HTTP 异常对抗与 4 基线基准评测
1. 本地可控 HTTP Server 测试套件：覆盖 `206 Partial Content`、`Content-Range` 校验、服务端忽略 `Range` 返回 `200 OK` 时超预算立即熔断、`ETag` 变更报错、`416`、截断响应、畸形 Footer 与资源上限。
2. 4 基线基准实验（基于 `source.coop/cholmes/gpio-test/benchmark`、Overture Maps 裁剪样本与受控对照集）：
   - Baseline 1：全量扫描
   - Baseline 2：空间剪枝但不合并 Range
   - Baseline 3：固定间隔阈值合并（8 KiB / 1 MiB）
   - Baseline 4：预算约束自适应规划（Greedy / 1D DP）
   - 记录指标：文件大小、Footer 大小、必要字节、填充字节、实际请求数、实际响应字节、实测耗时、峰值内存、Wasm-GC 体积（raw / gzip）。

### M4（Week 4）：评委演示工作台与生态发布
1. 上线 Wasm-GC「Query Plan & HTTP Range Inspector」演示页，直观展示行组保留/剪枝理由、4 策略对比、硬预算拒止演示与实时 Range 对账账单。
2. 完善中英文文档与可复现基准报告，发布核心包至 `mooncakes.io`。

---

## Git 分段 Commit 规范

- `docs:` 规范说明、架构与实验报告更新
- `refactor(<pkg>):` 模块接口与规范缺陷修复（每次提交附对应回归测试）
- `feat(<pkg>):` 单一模块增量能力实现
- `test(<pkg>):` 差分对拍与异常对抗测试
- `ci:` GitHub Actions 流水线与验证矩阵更新
