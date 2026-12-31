# C03 虚拟列表报告

## R3.1.1 整改开头摘要（必填项）

- 模块：`modules/virtual_list`（仅本目录）。
- 基线：`311dbbe`；整改前冻结 SHA 记录为 `2fa23bacc398c75a440c3190b589c951e350d116`。本包仅写 `modules/virtual_list/`，未改公共契约或其他包，未暂存或提交。
- 状态：R3.1.1 两项整改完成并通过 native Debug/Release 测试，待父会话复验。
- 输入规模与硬上限：行数 `n` 受 `Int32` 数组长度和实际堆内存限制；压测覆盖 `set_count(200_000)`、连续 `append` 100_000 行（跨过 2 的幂 65,536）、可见 50_000 行 + live 50_000 键。节点预算 `node_budget = 可见行 + 2*overscan`，既有 100k 随机跳转断言 `<= 视口行数+6`。一基索引 `i=index+1` 的整数安全上界为 `n <= Int32.max-1`；`fenwick_lower_bound` 的 `bit*2` 倍增在 `n >= 2^30` 前不会溢出，超过约 10.7 亿行需改用 `Int64` 索引或分块索引（实际内存已远超本模块单数组规模）。
- 调用频率：`append` 用于逐行装载或流式追加；`visible_range`/`reuse_plan` 可按滚动帧调用（稳态不扫全表）；`set_height` 随实测行高修正调用；`insert`/`remove` 为低频结构性编辑。
- 顺序与稳定性：`keys`/`heights` 始终按原行序；`reuse_keys`、`create_keys` 按可见行原数组顺序生成；`release_keys` 按传入 `live_keys` 原数组顺序生成；`Set` 只做成员查询，从不用于决定输出顺序。重复键由 `append`/`insert` 拒绝，`key_index` 保持唯一映射。
- 算法与数据结构：一基 1-indexed Fenwick 树（下标 `1..n`）保存行高前缀；`append` 用 `tree[i] = height + prefix(i-1) - prefix(i-lowbit(i))` 增量写一个单元并同步 `total`/`key_index`；`set_count` 保留 `fenwick_build` O(n) 批量构建；`reuse_plan` 为可见键和 live 键各建 `Set[Int64]`，单遍生成复用/挂载，再单遍生成回收。
- 预期与最坏复杂度：`append` 单次最坏 O(log n)（两次 Fenwick 前缀查询），连续 n 次总计 O(n log n)，原实现为 O(n²)；`set_count` O(n)；`set_height`/`prefix_height` O(log n)；`visible_range` O(log n)；`reuse_plan` 期望 O(log n + visible + live)（`Set` 期望 O(1) 操作；哈希理论退化时依赖实现的最坏冲突，不作为严格线性保证）；`insert`/`remove` 仍为 O(n) 重建索引。
- 临时内存：持久状态 O(n)（`keys`、`heights`、`tree`、`key_index`）；`reuse_plan` 临时 `live_set` O(live)、`visible_set` O(visible)，返回数组 `reuse/create/release` 为 O(visible+live)，未额外保留 `visible_keys` 中间数组；`append` 无临时大数组。
- 溢出边界：`append` 的 `i=index+1` 在 `index=Int32.max` 会溢出（不可实际分配）；`lowbit` 对正 `i` 用 `i & -i`，新单元范围 `[i-lowbit(i), i)` 始终非负；`r3_is_finite`/正数校验拒绝 NaN、Inf、0、负数行高，但 `total` 累加为 `Double`，若人为累加到超过 `Double` 有限范围会饱和为无穷，当前不额外拒绝。浮点求和顺序与朴素模型可能有舍入差，测试使用容差/二进制可精确表示高度校验公式。
- 缓存失效：模块无跨调用缓存；`visible_range`/`reuse_plan`/`offset_of_key`/`anchored_offset` 每次由当前数组与 Fenwick 树重算。`key_index` 在 `set_count`（清空重建）、`insert`/`remove`（重建）、`append`（增量写入）处同步；`set_height` 只更新树和 `total`，不改变键索引。调用方在行高、键集合、视口变化后重新调用即可得到新计划，R4 需在自身缓存键中加入这些版本。
- 反例（整改前问题）：连续 100,000 次 `append` 每次 `virtual_rebuild_tree` 重扫全表，累计约 5×10^9 次加法；可见 50,000 与 live 50,000 双向嵌套比较约 5×10^9 次键比较（全重合逆序/全替换/部分重叠均受影响）。整改后分别降为约 2×n×log n 次 Fenwick 访问与约 visible+live 次哈希集合操作；对应规模测试在 Debug/Release 均完成并通过。
- 验证命令（在 worktree 根目录执行）：
  - `moon check --target native` → 退出码 0（仓库既有警告，本包无新增错误）。
  - `moon test --target native modules/virtual_list` → `Total tests: 9, passed: 9, failed: 0.`，退出码 0。
  - `moon test --target native --release modules/virtual_list` → `Total tests: 9, passed: 9, failed: 0.`，退出码 0。
  - `moon fmt` 已执行；格式化造成的目录外既有漂移已用 `git restore` 还原，仅保留 `modules/virtual_list/` 内改动。
  - `git diff --check -- modules/virtual_list` → 退出码 0。
- 字符串/图/流适用性：字符串精确匹配、多模式匹配、图遍历/最短路与网络流不适用于本模块（数据为线性行列表，无字符匹配或图结构）；流式追加采用增量 Fenwick，单次 O(log n)，未采用批量重建，符合追加流场景；若未来出现高频中间插删流，再改为带子树高度和的平衡序列树。
- 接口差异：无公开 API 差异。`VisibleRange`、`ReusePlan`、`VirtualList` 及全部公开方法签名与 `pkg.generated.mbti` 保持一致；仅内部 `append`/`reuse_plan` 算法改动，未新增公开方法或字段，未改 `moon.pkg`。

## 公开接口

`VisibleRange`、`ReusePlan`、`VirtualList`、`new`、`set_count`、`append`、`insert`、`remove`/`remove_key`、`set_height`、`height_of`、`key_at`、`index_of_key`、`prefix_height`、`visible_range`、`reuse_plan`、`offset_of_key`、`anchored_offset`、`scroll_to_end`、计数器接口（`prefix_query_count`、`reset_prefix_counter`）。

## 实现改动

### 1) `VirtualList::append` 增量 Fenwick

- 新行下标 `index = keys.length()`，一基位置 `i = index + 1`，`low = i & -i`。
- 追加前计算 `tree[i] = h + fenwick_prefix(tree, i - 1) - fenwick_prefix(tree, i - low)`，该值覆盖新树节点区间 `[i-low, i)` 的行高之和（含新行）。
- 写入 `keys`、`heights`、`tree`，同步 `self.total += h` 与 `key_index.set(key, index)`；不再调用 `virtual_rebuild_tree`。
- `set_count` 继续用 `fenwick_build` 一次构建，保持 O(n)；`insert`/`remove` 行为未改，仍重建树和键索引。
- 白盒测试在 257 次连续追加中每次把 `vl.tree` 与 `fenwick_build(heights)` 全单元对照，并在新下标为 2 的幂时断言根单元等于 `total`；随后在幂边界/随机位置改高度再次全单元对照。

### 2) `visible`/`live` 复用计划改为键集合

- `reuse_plan` 先对 `live_keys` 建 `Set[Int64]`，再按可见行区间原顺序遍历行键：插入 `visible_set`，命中 `live_set` 则进入 `reuse_keys`，否则进入 `create_keys`。
- 再按 `live_keys` 原数组顺序遍历，未命中 `visible_set` 的键进入 `release_keys`。
- 输出顺序与旧实现一致：复用/挂载按可见原序，回收按 live 原序；`top_spacer`/`bottom_spacer`/`first`/`last_exclusive` 仍来自一次 `visible_range`，`visible_range` 的计数器语义未变（仍计 4 次用户可见前缀查询）。

## 测试与断言

既有 3 条测试及断言全部保留未弱化：

1. 十万行批量建表、随机跳转可见区间与朴素扫描一致、节点预算 `<= 视口行数+6`、前缀查询计数 `<=80`、末尾定位到末行。
2. 中间插删、60 次高度变化、前缀与朴素模型一致、锚点行高度变化前后位移。
3. 稳定键复用/创建/释放、重复键与越界参数拒绝。

新增 6 条测试（5 条黑盒 + 1 条白盒）：

- 黑盒 `append incremental Fenwick across power-of-two boundaries and later edits`：连续追加 260 行（跨 1/2/3/4/7/8/…/255/256 等 2 的幂前后），随机确定性高度，每次追加校验 `total`、`height_of`、`key_at`、`index_of_key` 与所有前缀 `0..n`；随后在 0、幂边界、末行等 18 处改高度并逐项核对；再追加 5 行验证增量路径使用更新后的树；最后检查锚点行偏移在行上方高度变化后精确平移、行内偏移 `12.5` 可叠加、锚点自身高度变化不移动行首。
- 黑盒 `append scale 100k rows stays incremental`：连续 `append` 100,000 行（不是批量初始化），断言返回下标、计数、总高、21 个采样前缀（含 2 的幂 65536 附近）与朴素前缀一致，验证规模下不出现旧 O(n²) 重建。
- 黑盒 `prefix query counters track visible, anchor and reuse paths`：断言 `prefix_height` 计 1、`offset_of_key` 各计 1、`anchored_offset` 计 1、`visible_range` 计 4、`reuse_plan` 再计 4、`append` 不增加计数、非法 `visible_range` 不增加计数。
- 黑盒 `reuse plan full overlap, full replacement, partial overlap and order`：全重合（live 逆序）复用按可见序、全替换按可见序创建且按 live 序回收、部分重叠分别校验三个数组顺序，并核对 spacer 与 `visible_range` 一致。
- 黑盒 `reuse plan scale 50k visible and 50k live linear`：100k 行表的 50k 可见区间配合 50k live 键，分三种情形（部分重叠 25k/25k/25k、全重合逆序 50k、全替换 50k）校验数量、首尾键与顺序稳定性。
- 白盒 `incremental append Fenwick cells match batch build at every size`：直接访问私有 `tree`，逐步对照 `fenwick_build` 全部单元、2 的幂根单元与 `total`，以及追加后改高度再对照。

## 真实验证结果

工作目录：`C:/workspace/Projects/cairnui/.r311-workers/virtual_list`。

| 命令 | 退出码 | 输出/结果 |
|---|---|---|
| `moon check --target native` | 0 | 0 errors（仓库既有警告，新增测试文件无错误） |
| `moon test --target native modules/virtual_list` | 0 | `Total tests: 9, passed: 9, failed: 0.` |
| `moon test --target native --release modules/virtual_list` | 0 | `Total tests: 9, passed: 9, failed: 0.` |
| `git diff --check -- modules/virtual_list` | 0 | 无空白错误 |

旧基线为 3 条测试；现收集 3 条旧 + 5 条新黑盒 + 1 条新白盒 = 9 条，全部通过。未删除或弱化旧断言，未把失败改为成功。

## 复杂度汇总

| 操作 | 整改前 | 整改后 |
|---|---|---|
| `append` 单次 | O(n)（全量重建） | O(log n) 最坏 |
| 连续 n 次 `append` | O(n²) | O(n log n) 总 |
| `set_count` | O(n) | O(n)（保持批量构建） |
| `insert` / `remove` | O(n) | O(n)（未在本次范围改动） |
| `set_height` / `prefix_height` | O(log n) | O(log n) |
| `visible_range` | O(log n) | O(log n) |
| `reuse_plan` | O(V×L + log n) | 期望 O(V + L + log n) |
| 空间（持久/单次计划） | O(n) / O(V+L) | O(n) / O(V+L) 临时集合，无额外 V 数组 |

## 资源释放

纯 MoonBit 值、数组、哈希表，无原生句柄、无 FFI 分配；计划结果按值返回，临时 `Set` 在调用结束由运行时回收。

## 未测项与残余风险

- 未测量真实墙钟时间与分配次数字节数；本包采用规模/计数器/全单元白盒对照，符合 R3.1.1“计数器优先于易抖动毫秒阈值”。
- `append` 的哈希 `key_index` 操作与 `reuse_plan` 的 `Set` 操作均期望 O(1)；若未来替换为对抗性哈希输入或极大规模，可再评估最坏冲突退化。
- `insert`/`remove` 仍为 O(n) 重建，不是本次 R3.1.1 指定的热路径；若 R4 出现高频中间插删需改分块/平衡序列树并维护子树高度和。
- 未覆盖 `total` 浮点和超出 `Double` 有限范围的极端人工输入；行高输入必须有限正数。
- 未做 R4 真实滚动容器/节点池/DirectWrite/D2D 集成；可见区间只按行高，不含粘性分组头。
- `moon fmt` 会同时重排仓库既有未格式化文件，已还原目录外修改；后续提交前请以本包目录的 diff 为准。

## R4 接入点

- 将 `visible_range` 与滚动系统（C04）输出偏移绑定；可见区间与 `top_spacer`/`bottom_spacer` 可直接驱动虚拟占位与裁剪。
- 以当前存活节点键数组作为 `reuse_plan(live_keys, offset, extent)` 输入；按返回的 `reuse_keys` 复用节点、`create_keys` 挂载新节点、`release_keys` 回收旧节点，三数组已按稳定原序输出，可直接对应节点池队列操作。
- 行实测后调用 `set_height`，再用 `anchored_offset` 保持锚点行屏幕位置；逐行流式数据源用 `append`，批量固定键表用 `set_count`。
- 调用方若缓存可见区间或复用计划，需在行高/键集合/视口变化或自身资源代际变更时失效；本模块不维护跨调用缓存。
