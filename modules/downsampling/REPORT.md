# C09 数据降采样报告

- 模块：`modules/downsampling`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED。
- 公开接口：`Sample`、`DownsampleStrategy`（`Lttb`/`MinMax`）、`DownsampleResult`（`flat_indices`/`segment_count`）、`visible_indices`、`downsample`。
- 模拟输入：固定 100 万点确定性样本（含单点尖峰）、缺测（NaN）分段样本、重复横坐标、极小预算、可视范围。
- 已验证：百万点单次扫描、预算上限与首尾端点保留、索引严格升序且不重复、确定性；MinMax 保留尖峰索引；非有限样本切分 3 段且任何段不跨缺测；可视范围裁剪含重复 x；预算 0/1/2 退化安全；非法可视范围拒绝。
- 复现：`moon test --target native modules/downsampling`、`--release`。
- 复杂度：O(n) 扫描 + O(budget * bucket) 分段选择；内存 O(n) 输入 + O(budget) 输出。
- 资源释放：纯值/数组，无原生资源。
- 未测项：极小总预算下多段端点保证按段分配（预算 < 2×段数时部分段只保留首点，已在契约文档说明）；未做浮点极值排序优化；未接真实 Canvas/图表。
- R4 接入要求：先用 `visible_indices`/可视域裁剪，再按 C08 视口映射；原始索引交给 R5 交互命中；缺测段用 `segments` 分开绘制，禁止跨段连线。
