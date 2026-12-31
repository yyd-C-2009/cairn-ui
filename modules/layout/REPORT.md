# B02 增量布局 REPORT

## 工作区与改动范围

- 工作区：`C:/workspace/Projects/cairnui/cairn-ui-tasks/B02`
- 分支：`task/b02`
- 基线：`27fb2de956103fc324a2572f29ad4dbb710750cd`
- 仅修改/新增 `modules/b02/` 下文件，未改公共契约、mocks、其他模块或根目录配置：
  - `modules/b02/moon.pkg`（仅添加 `contracts` 导入）
  - `modules/b02/layout.mbt`（新增布局引擎与 `@c.Layout` 实现）
  - `modules/b02/layout_test.mbt`（新增 18 个测试）
  - `modules/b02/REPORT.md`（本文件）
  - `modules/b02/pkg.generated.mbti`（由 `moon check` 自动重新生成，未手工编辑）

## 公开接口

包路径：`yyd-C-2009/cairn-ui/modules/b02`，仅依赖标准库与 `yyd-C-2009/cairn-ui/contracts`（`@c`）。

### 类型与样式

- `pub(all) enum LayoutKind { Leaf; Row; Column }`
- `pub(all) struct NodeStyle`：
  - `kind : LayoutKind`
  - `pref_w : Double?` / `pref_h : Double?`：首选外框尺寸（含 padding）；容器未指定某轴时按内容自然尺寸 + padding 计算
  - `gap : Double`（主轴间距）
  - `pad_left : Double` / `pad_top : Double` / `pad_right : Double` / `pad_bottom : Double`
  - `grow : Double` / `shrink : Double`（非负伸缩权重）
  - `stretch : Bool`（在父容器交叉轴填满内容区）
- `NodeStyle::new(kind)`、`NodeStyle::leaf(w, h)`、`NodeStyle::row()`、`NodeStyle::column()`
- 链式构造：`with_pref(w, h)`、`with_gap(gap)`、`with_padding(l, t, r, b)`、`with_grow(grow)`、`with_shrink(shrink)`、`with_stretch(stretch)`

### 引擎与结果

- `pub struct LayoutEngine`（不透明公开结构，内部节点 arena 以 `NodeId.value` 为索引，`0` 保留为无目标，真实节点从 1 开始递增）
- 构造与查询：
  - `LayoutEngine::new()`
  - `add_node(style)`、`add_leaf(w, h)`、`add_row()`、`add_column()` -> `@c.NodeId`
  - `node_count()`、`contains(node)`、`child_ids(parent)`、`get_style(node)`
- 树编辑（均返回 `Result[Unit, String]`，并在需要时把脏标记传播到祖先）：
  - `add_child(parent, child)`
  - `set_children(parent, children)`
  - `remove_child(parent, child)`
  - `clear_children(parent)`
  - `set_style(node, style)`
  - `invalidate(node)`（显式使节点及祖先失效）
  - `invalidate_all()`（丢弃缓存并强制全量重算）
- 布局与增量统计：
  - `compute(root, constraints) -> Result[LayoutOutput, String]`
  - `LayoutOutput { root, bounds : Array[@c.LayoutResult], stats : LayoutStats }`，`bounds` 按前序返回子树全部节点，`LayoutOutput::find(node)` 按节点查找
  - `LayoutStats { recomputed_nodes, reused_nodes, total_nodes, cache_hits }`，恒满足 `total_nodes == recomputed_nodes + reused_nodes`；`cache_hits` 为命中缓存的子树根数量
  - `last_stats()`、`last_bounds_of(node)`
- `pub impl @c.Layout for LayoutEngine`：`layout(root, constraints)` 返回根节点 bounds（原点 `(0,0)`）；对非法/0 `NodeId` 返回同 `NodeId` 的零矩形安全回退，不 panic。

### 行为约定

- 坐标系：左上原点，Row 向右增加 x，Column 向下增加 y；全部为 DIP 数值，逻辑布局不乘 DPI。
- 尺寸约束：`Constraints` 采用 `min_w/max_w/min_h/max_h`，取 clamp；入参若出现 `min > max`（契约要求 `min <= max`），归一化为以 `min` 为准（有效范围 `[min, min]`）；负尺寸/style 非负化；所有输出宽高非负。
- 自然尺寸：Leaf 取首选尺寸（缺省 0）；Row/Column 未给 `pref` 时按子项自然尺寸求和/取最大值，再加 padding 与 gap。
- 伸缩：主轴有剩余空间时按 `grow` 权重分配；主轴空间不足时按 `shrink * base` 权重收缩，`shrink = 0` 的子项保持原尺寸并可溢出父容器边界（仍返回实际溢出矩形）；交叉轴 `stretch = true` 精确填满父内容区交叉轴，否则限制在父内容区交叉轴内。
- 增量布局：每个节点保存脏标记、上次输入约束、上次尺寸、子项相对偏移及独立的自然尺寸缓存。仅当节点未脏且传入约束与缓存约束逐字段相等时复用整棵子树；样式修改、结构修改、显式 invalidate 会沿父链向上传播脏标记。绝对 bounds 由缓存尺寸与相对偏移累积得到。
- 浮点一致性：增量与全量重算使用相同运算顺序，二者比较采用逐字段精确 `==`（位一致），不依赖容差；测试中对手算期望值使用 `1e-9` 容差断言。

## 命令与真实结果

在 `C:/workspace/Projects/cairnui/cairn-ui-tasks/B02` 执行：

### `moon check --target native`

```text
exit=0

Warning: [0102]
     ╭─[ C:\workspace\Projects\cairnui\cairn-ui-tasks\B02\modules\b02\layout.mbt:169:1 ]
     │
 169 │ pub struct LayoutEngine {
     │ ─┬─
     │  ╰─── Warning (pub_struct_all_private): All fields of public struct 'LayoutEngine' are private. Consider removing `pub` and the field `priv` modifiers.
─────╯
Finished. moon: ran 1 task, now up to date (1 warnings, 0 errors)
```

说明：`0 errors`；唯一 warning 是 MoonBit 对“公开结构体所有字段均为私有（不透明类型）”的提示，保留不透明结构体以隐藏内部 arena 实现，不影响编译/测试。

### `moon test --target native modules/b02`

```text
exit=0
Total tests: 18, passed: 18, failed: 0.
```

（此外已运行 `moon fmt`，exit=0；格式化后 `git status --short --untracked-files=all` 仅显示 `modules/b02/` 下文件。）

## 已验证行为与测试覆盖

`modules/b02/layout_test.mbt` 共 18 个测试，全部通过，覆盖：

1. Leaf 首选尺寸按 `Constraints` clamp。
2. 约束最小值生效，以及 `min > max` 冲突归一化。
3. 零尺寸节点/零尺寸容器：宽高非负、padding 内容区夹到 0、0 尺寸子项保留 gap 间距。
4. Row 行列布局、padding、gap 与左上原点坐标。
5. Column 布局、padding、gap 与自然尺寸（松约束 auto 尺寸）。
6. 空容器使用 padding 与显式 `pref`。
7. Flex grow 按权重分配剩余主轴空间（1:3 权重）。
8. Row/Column 交叉轴 `stretch` 与非 stretch 子项对比。
9. Shrink 按权重收缩、混合 `shrink=0`/`1`、双方 `shrink=0` 时子项溢出父边界。
10. 嵌套容器：Column 内嵌带 padding/gap/pref/grow/stretch 的 Row，再到叶子，并校验所有绝对坐标。
11. 增量复用与全量一致性：7 节点树首轮 `recomputed=7/reused=0`；同输入二次 `recomputed=0/reused=7/cache_hits=1`；修改单个叶子后 `recomputed=3/reused=4/cache_hits=2`；`invalidate_all()` 全量重算 `recomputed=7/reused=0`，且增量/全量 bounds 逐字段精确相等。
12. 结构变化（新增/移除子节点）使祖先失效、未变 sibling 复用，并恢复与首次一致的几何结果。
13. 约束变化触发重算，相同约束命中缓存并复用。
14. `@c.Layout` trait 返回根 bounds；非法 `NodeId` 0 安全回退。
15. 非法 `NodeId`、非法树编辑（Leaf 加子、重复父、环、重复子项、非子项移除、容器改 Leaf）、错误返回 `Err`。
16. 负 gap/padding/grow/shrink 归一化为 0。
17. 显式 `invalidate(node)` 传播与 `clear_children`；分离后的子节点可重新挂载并重新布局。
18. `LayoutOutput::find`、`last_bounds_of`、`last_stats`、`child_ids`、`get_style`、`node_count` 等查询接口。

计数证明要点：每次 `compute` 中 `recomputed_nodes + reused_nodes == total_nodes`；缓存命中计数与预期完全匹配（同输入 `recomputed=0`，局部修改仅重算受影响路径）。

## 未测项

- 不涉及 DPI 缩放/物理像素转换（`scale = dpi / 96` 属后端职责，本模块只输出 DIP 逻辑矩形）。
- 不涉及实际文本测量（未接入 `@c.Measure`）；Leaf 使用显式首选尺寸，文本固有尺寸留待接线时由上层测量后提供。
- 不涉及事件命中的“空矩形不命中”（属 B04/B07 范围）；本模块只保证输出宽高非负和 0 尺寸矩形。
- 未做大型树/深层树的性能与内存压力基准（仅用 7 节点小树验证计数复用）。
- `NaN`/`±Infinity` 输入仅做了基础归一化（`min/max/负值`、样式 `NaN/Inf/负值` 归零），未穷举所有非有限约束组合。
- `LayoutKind` 在 Row/Column 之间切换并保留子节点的行为未单独测试；容器改为 Leaf 且仍有子节点会返回 `Err`（已测）。
- 单父树约束下不支持同一节点挂到多个父节点/多根共享，未测试多线程并发（按契约 UI 树仅主线程修改）。

## 资源释放说明

- 本模块纯 MoonBit 实现，不使用 FFI、窗口/GPU 句柄、文件、线程或原生内存。
- 所有节点、缓存数组、`LayoutOutput` 由 MoonBit GC 管理；`LayoutEngine` 无显式 `dispose` 要求，释放引用后由 GC 回收。
- `invalidate_all()` 只清除复用状态/缓存标记，不删除 arena 节点；当前 API 不提供 `remove_node`，仅支持 `remove_child`/`clear_children` 从树上摘除节点，被摘除节点的 arena 槽位随引擎一起回收。

## 接线要求 / 待接线接口

- 接线方导入 `yyd-C-2009/cairn-ui/modules/b02`（例如 `@b02`），直接实例化 `@b02.LayoutEngine`；`LayoutEngine` 已实现 `@c.Layout`，可作为 `@c.Layout` 传入帧/事件/绘制流程。
- B03 组件树需与布局节点共享/映射正整数 `NodeId`（0 保留为无目标）：可用 `add_node`/`add_leaf`/`add_row`/`add_column` 创建节点，用 `set_children`/`add_child`/`remove_child` 同步子节点顺序，用 `set_style`/`invalidate` 同步脏状态；结构或样式变化会自动向祖先传播脏标记。
- 每帧调用 `compute(root, constraints)` 获取所有节点绝对 bounds 与 `LayoutStats`；若只需根结果可直接调用 `@c.Layout::layout(engine, root, constraints)`；单节点查询可用 `last_bounds_of(node)`。B04 命中测试/B05 绘制可使用 `LayoutOutput.bounds`，B08 统计可使用 `LayoutStats` 的重算/复用计数。
- 当前无契约阻塞；未修改任何公共契约文件。

---

## R3.1.1 整改（`set_children` 批量校验）

### 输入规模、调用频率与边界

- 输入：父节点 `parent` 与待挂载孩子数组 `children`，记孩子数 `k = children.length()`，父节点到根的链长 `h`（父节点自身计入祖先集合，故祖先集合大小 `h + 1`），原孩子数 `old = nodes[parent].children.length()`。
- 调用频率：树结构编辑入口，由 B03 / R4 组件树在批量同步孩子列表时调用，不在每帧布局热路径上；布局热路径 `layout_node` 未改动。
- 硬上限：受 arena 数组长度与 MoonBit 数组/`Int32` 索引上限约束；不新增尺寸算术，无浮点溢出路径。`k`、`h`、`old` 均为现有数组长度，复杂度线性。
- 顺序与稳定性：孩子顺序严格保持输入数组顺序；先按输入顺序逐项校验，遇到第一个非法项即返回 `Err`；哈希集合只用于成员判断与去重，不迭代输出，结果与哈希遍历顺序无关。
- 缓存失效：只有全部校验通过并实际提交新孩子列表后，才调用原有 `mark_dirty(parent)` 向祖先传播脏标记；任何 `Err` 路径不修改节点、不修改父指针、不调用 `mark_dirty`，因此原树几何与缓存状态保持不变。

### 算法与数据结构

`modules/layout/layout.mbt` 中 `LayoutEngine::set_children`：

1. 校验 `parent` 存在；若 `parent` 为 `Leaf` 且 `k > 0`，按原错误返回。
2. 一次生成父节点祖先集合：从 `parent` 沿 `parent` 指针迭代上行到 `0`，把每个节点 ID 插入 `Set[Int32]`（预置 `Set([])`，使用核心库哈希集合，期望 O(1) 成员检查）。同一节点不会重复处理；带 `next_parent == cur` 的防御性断链保护。
3. 逐项校验孩子（只读）：检查 `contains(child)`、`child != parent`（保留原错误文本）、`child.parent` 为 `0` 或等于当前 `parent`、`ancestors.contains(child)` 判环、以及 `Set[Int32] seen` 的 `insert_and_check` 判重复。全部校验完成前不写任何节点字段。
4. 校验通过后提交：遍历旧孩子清父指针（保留原有的自父防御判断），按输入顺序构造新孩子数组 `next` 并写回 `parent` 指针与 `children`，最后 `mark_dirty(parent)`。

新旧差异：旧实现每项孩子调用 `is_ancestor(child, parent)` 重走父链 O(h)，并用 `for j in 0..<i` 逐对比较去重 O(k²)；新实现只走上行链一次 O(h)，去重与祖先判环均为哈希集合期望 O(1) 每次。

### 复杂度与临时内存

- 期望时间复杂度：祖先集合构建 O(h)，逐项校验 O(k)，旧孩子摘除与写回 O(old)，`mark_dirty(parent)` O(h)，合计 **O(k + h + old)**（哈希操作按期望 O(1) 计）；最坏情况（哈希碰撞）按库实现退化，但不再有嵌套 `k × h` 或 `k²` 循环。
- 临时内存：期望额外 O(k + h) 个集合条目（`ancestors` 最多 `h + 1`，`seen` 最多 `k`），加新孩子数组 `next` 的 O(k)；均为 GC 管理的临时对象，不引入原生内存或显式释放责任。旧实现额外内存为 `next` 的 O(k)。
- 对照反例规模：`k = 64, h = 24` 时，旧实现祖先检查约 `64 × 25 = 1600` 次，新实现固定 25 次；计数测试直接断言祖先访问 `== h + 1`，`k` 从 8 增到 64 时祖先访问不随 `k` 增长。

### 反例与拒绝后不变性

- 重复 ID：`[c, d, c]`、`[a, b, a]`（其中 `a/b` 已是同一父节点的孩子）；在批次末尾重复时仍返回 `Err("duplicate child NodeId")`，且 `c/d` 不得被部分挂载。
- 祖先/后代冲突：`parent` 的父节点、祖父节点作为孩子（直接或更深祖先）命中祖先集合返回环错误；已有不同父节点的后代（`grand` 的父为 `old`）作为孩子返回不同父错误；外部其他父节点的 `foreign` 同样拒绝。
- 环：自己作为自己孩子、父节点作为孩子、根作为孩子均拒绝；祖先集合一次生成后所有孩子共享，不存在校验过程中树变化导致的集合过期。
- 拒绝后原树不变：每次非法调用后断言 `child_ids(parent)` 与原孩子顺序一致、旧子节点与后代父指针未变、合法前缀中的新节点仍为 `parent = 0`、原布局输出逐字段相同且缓存仍命中（`recomputed_nodes == 0`）；白盒测试进一步断言拒绝路径 `detach_visits == 0`。
- 允许情形：同一父节点下重排已有孩子（如 `[b, a]`）仍成功；`k = 0` 清空孩子并触发脏标记的既有语义保持。

### 验证结果

在 worktree `C:/workspace/Projects/cairnui/.r311-workers/layout`（HEAD `311dbbe`，仅改动 `modules/layout/`）执行：

- `moon check --target native`：exit 0，0 errors（重定向检查；私有字段对公开 mbti 无影响）。
- `moon test --target native modules/layout`：exit 0，`Total tests: 23, passed: 23, failed: 0.`（基线 18 条全部保留，新增 2 条黑盒 + 3 条白盒，共 5 条）。
- `moon test --target native --release modules/layout`：exit 0，`Total tests: 23, passed: 23, failed: 0.`。
- `moon fmt modules/layout`：exit 0；`git status --short` 仅显示 `modules/layout/layout.mbt`、`modules/layout/layout_test.mbt`、`modules/layout/layout_wbtest.mbt`、`modules/layout/REPORT.md`；`pkg.generated.mbti` 未变，公开 API 兼容。

新增测试：

- 黑盒 `layout_test.mbt`：`set_children rejects duplicate ids and keeps the old tree intact`、`set_children rejects ancestor descendant conflicts and cycles without mutation`（重复 ID、祖先/后代冲突、环、拒绝后树与缓存不变、合法重排）。
- 白盒 `layout_wbtest.mbt`：`R3.1.1 set_children visit counts stay linear in k and h`（`k = 8/16/32/64`、`h = 25`，逐项断言祖先/孩子/去重/摘除计数精确值）、`R3.1.1 ancestor set visits scale with depth only`（`h = 9/17/33`）、`R3.1.1 rejected set_children has zero detach visits and no mutation`（批次末尾重复、深层祖先、不同父后代拒绝时零摘除与父指针不变）。
- 私有计数器 `set_children_ancestor_visits / child_visits / dedup_checks / detach_visits` 仅用于白盒测试，不进入公开结构 `LayoutStats` 与 `pkg.generated.mbti`。

### R4 接入点与剩余边界

- 接入点：直接调用现有公开 `LayoutEngine::set_children(parent, children)` 完成整批孩子替换，无需新接口；B03 组件树同步孩子列表、R4 编辑器重建子树时建议优先使用批量入口，避免多次 `add_child/remove_child` 触发重复校验与脏传播。
- 公开 API 无差异：未删除/改名任何公开类型、函数或字段，未修改 `contracts` 公共契约；私有字段增加不影响外部消费者。
- 边界说明：仍保持单父树约束（节点已有其他父节点时拒绝，不支持共享多父节点）；`set_children` 仍是全量替换语义，若 R4 出现高频小增量孩子变更，可在不改变本 API 语义的前提下另行设计增量补丁入口，并以本批的集合访问计数测试作为复杂度基线。
- 未测项：未对哈希集合最坏碰撞情形做对抗性输入测试（核心库实现决定）；未统计堆字节数，仅给出静态 O(k + h) 条目上界；`remove_child` / `clear_children` 等既有路径未在本包整改范围内改动。
