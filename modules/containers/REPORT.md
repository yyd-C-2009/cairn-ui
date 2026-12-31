# C02 容器组件报告（R3.1.1 整改）

## R3.1.1 整改摘要（父会话）

- 输入规模与硬上限：子项数受内存限制；Grid 列数支持 1..65536（超出返回明确错误，不分配），行跨度/总行数上限 1,000,000（超限/超大稀疏跨度返回错误）；`col_span > columns`、非有限/负尺寸、非法 min/max、加法溢出均在分配前拒绝。
- 调用频率与稳定性：每次布局调用 O(n) 校验（ID 哈希集合，一次通过）；Stack 按 `(z, 原序号)` 稳定输出，已按 z 非递减时线性快返，等 z 保序；Grid 行优先顺序放置、输出保持输入子项顺序；容器缓存命中返回前不重复布局校验。
- 算法与数据结构：
  - `ContainerSpec::add_many` / `with_children` 批量入口与一次性 `ContainerBuilder`（`builder().add().build()`，build 转移数组并清空 builder），保留不可变语义；原 `add` 保持兼容。
  - ID 重复检查使用 `Map[Int32, Bool]` 哈希集合 O(children)。
  - Stack 选择排序替换为稳定自底向上归并排序 O(n log n)、单个复用数组，已排序输入 O(n) 直接返回。
  - Grid：用列占用截止行上的区间 chmax 线段树（列数受限时 O(cols) 存储，空间 O(cols)）查找首个连续空列窗口；当前行失败后因可行性随行单调，在 `[cursor_row+1, 当前最大占用]` 二分最近可行行；每个子项最多一次范围更新 O(log cols)（自由列搜索按占用列跳过，最坏与占用列数相关，绝不分配按 row_span 的行数组）。第二阶段以行边界为前缀坐标 `p`：单行约束 `r -> r+1`，跨行约束 `start -> start+row_span`，按起行拓扑前向最长路，`row_h = p[r+1]-p[r]-gap`，最终高度 `p[rows]-gap`，时间为 O(rows + children)；保留单行语义与内部 gap/外边距。
- 复杂度：校验 O(n)；Stack O(n log n) 最坏（已排序 O(n)）；Grid 放置 O(n log cols + 占用列检查) 且行高 O(rows+n)，输出 O(n)；缓存 diff 单遍 O(n)，命中 O(1) 返回。临时内存 O(n + cols + rows)。
- 反例修复：复现 `audit grid`（2 列无间距宽 100，首项 40×100 跨两行，后两项 40×20）修复前首项高度 50、第三项 x=0；修复后首项高度 100、第三项 x=50。Stack 选择排序替换后等 z 顺序、逆序输入、已排序快返均覆盖。新增测试覆盖跨行占位、不同跨度/窄窗、重复 ID、非法尺寸、超列跨度、超大稀疏跨度拒绝与加法溢出拒绝。
- 缓存失效：`ContainerCache` 用单遍 `spec_diff` 同时判等并统计变更子项数；命中时不进入 `layout_container` 的重复校验/布局。
- 验证命令：`moon test --target native modules/containers`、`moon test --target native --release modules/containers`。8/8（Debug/Release）包含审计回归测试。
- 状态：SUBMITTED（R3.1.1 复核用）。R4 接入：`ContainerBuilder`/`add_many` 供批量构建，Grid 跨行语义可直接接入现有 `modules/layout` 前由 R4 统一适配；超大列/行明确的拒绝错误需在 UI 侧转为诊断。

---

# C02 容器组件报告（R3）

- 模块：`modules/containers`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 公开接口：`ContainerKind`、`ChildSpec`（`fixed`/`bounded`/`with_flex`/`with_margin`/`with_z`/`with_span`）、`ContainerSpec`（构造与 `with_gap`/`with_padding`/`with_columns`/`add`，R3.1.1 新增 `add_many`/`with_children`/`builder` 与 `ContainerBuilder`）、`PlacedChild`、`ContainerLayout`（`child` 查询）、`layout_container`、`ContainerCache`（局部失效计数）。
- 模拟输入：固定尺寸假节点与 `@c.Constraints`。
- 已验证：Row 最小/最大约束、间距与内边距、窄窗收缩并报告溢出；Column 与空容器；Stack 按 z 稳定重叠顺序；Grid 跨列/跨行与换行；重复/非法子项拒绝；缓存命中 `recomputed=0` 与单子项变化 `recomputed=1`。
- 复现：`moon test --target native modules/containers`、`--release`。
- 资源释放：无原生资源。
- 未测项：未做真实 D2D 渲染与文本测量；未与现有 `modules/layout` 逐节点合并（语义兼容，R4 接线时统一）。
- R4 接入要求：由 R4 将 `@c.Measure` 的结果转换为 `ChildSpec`，接入现有布局缓存/损伤；Grid 跨行/列约束已实现，R4 需把明确的容量上限错误映射为诊断。
