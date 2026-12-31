# C07 主题系统报告（R3.1.1 整改）

- 模块：`modules/theme`（仅本目录）。
- 负责人：MoonBit365 子会话（R3.1.1 整改；父会话复验并提交）。
- 基准提交：`311dbbe`（预建 worktree `C:/workspace/Projects/cairnui/.r311-workers/theme`）。
- 状态：R3.1.1 整改完成，未提交（待父会话复验/提交）。
- 公开接口：`ThemeMode`、`ControlVisualState`、`TokenValue`、`Invalidation`、`ResolvedStyle`、`Theme`（`new`/`set_mode`/`mode`/`set_token`/`token`/`add_node`/`set_parent`/`resolve`）、`theme_diff`；本次未改公开 API，`pkg.generated.mbti` 未变。
- 变更路径：`modules/theme/theme.mbt`、新增 `modules/theme/theme_r311_test.mbt`、新增 `modules/theme/theme_r311_wbtest.mbt`、本报告 `modules/theme/REPORT.md`。既有 `theme_test.mbt` 未改，旧断言全部保留。
- 模拟输入：假样式节点树、局部覆盖、状态切换、缺失/类型错误令牌、循环父链、改父、深层链与宽树。

## 输入规模、频率与边界

- 设样式节点总数为 `n`，单条父链高度为 `h`，沿途节点 `base`/`states` 覆盖令牌总数为 `t`。
- `resolve` 是热路径；`add_node` 建树一次，`set_parent`/`set_token`/`set_mode` 为低频变更。主题实现不设人为节点上限（受内存与 `Int32` 节点 ID/索引约束）；缓存按 `6 * n` 个 `(node, state)` 键封顶。
- 节点 ID 必须为正 `Int32`，重复/未知父节点拒绝；不涉及字符串多模式匹配、图最短路或流问题（令牌名是固定 12 项集合，见下）。

## 算法

- **ID 索引**：`Theme` 维护 `index : Map[Int32, Int32]`（节点 ID 到 `nodes` 数组下标）。`add_node`、`set_parent`、`resolve` 的节点存在性/父节点查找从逐层线性扫描 `find_node` 改为期望 `O(1)` 哈希查找；`nodes` 只追加不改序，下标稳定。
- **迭代父链与访问戳判环**：`resolve` 和 `set_parent` 的祖先检查都沿 `parent` 迭代上行，配合贯穿数组 `visit_marks : Array[Int32]` 与递增 `visit_stamp`。本次遍历使用新时间戳，重复访问同一节点即判环；不递归、不依赖步数上限，避免深链爆栈，也避免每次清空标记数组。时间戳回绕时清零 `visit_marks` 后从 1 继续。
- **父样式缓存**：`resolve` 以 `(node_idx, state_code)` 为键缓存该节点在指定状态下的有效令牌向量（固定 12 槽 `Array[TokenValue?]`，对应原 `names` 列表）。未命中时从目标向上走到根或最近已缓存祖先，收集未缓存路径，再自根向目标逐节点应用：先该节点 `base`，再该节点中与请求状态相同的 `states` 覆盖；每处理完一个节点就缓存其有效向量。子节点复用父节点同一状态的有效向量后，再应用自己的 `base` 与匹配状态覆盖，因此“祖先状态覆盖 < 后代基础覆盖 < 后代状态覆盖”的原优先级完全保留，不同状态互不串用。
- **结果构建**：`build_resolved` 从有效向量读取原 12 个令牌中实际使用的字段，非有限数值与类型不符仍按原顺序记入 `missing_tokens`/`fallback_tokens` 并回退；每次调用生成新的缺失/回退数组，不从缓存共享可变结果数组。
- 令牌名到槽位的映射是固定 `match`，非通用多模式/正则匹配，故不需要 KMP/AC/后缀自动机；父链是树形关系，不需要图遍历库或拓扑排序。

## 复杂度

- `add_node`：期望 `O(1)`（哈希查重与父存在性检查）加复制传入数组；原为每次 `O(n)` 查重。
- `set_parent`：期望 `O(h)`（沿父链查祖先，每步一次哈希索引）加时间戳判环；原为 `O(nh)`。
- `resolve`：
  - 目标缓存命中：期望 `O(1)`（一次哈希查找 + 固定 12 槽构建）；不再走父链。
  - 缓存未命中：`O(d + t)`，`d <= h` 为未缓存路径长度，`t` 为该路径上的覆盖令牌数；原每层线性找节点为 `O(nh + t)`。
  - 一次解析会顺带缓存路径上所有节点，因此同类状态的父节点/兄弟节点/重复解析可命中父样式缓存；不同状态单独未命中并计算。
  - 异常路径：未知节点返回 `unknown style node ...`，环返回 `cycle detected while resolving style ...`，与旧错误语义一致。
- 缓存容量与命中验证：键含节点下标与状态码，代际为 `revision`；最多 `6n` 条有效缓存。`revision` 变化后下一次解析清空旧缓存；命中前先校验代际一致。

## 临时内存与持久内存

- 持久：`nodes` `O(n)`、`index` 期望 `O(n)`、`visit_marks` `O(n)`、有效缓存每节点每状态 12 槽（最坏 `O(6 * 12 * n)`，换父/改令牌/改模式/加节点后清空回收）。
- 单次 `resolve` 临时：未命中时 `pending` 路径 `O(h)`；有效向量为 12 个可选令牌，路径上每个待缓存节点复制一份 12 槽快照（固定常数）；无递归栈、无全文/整树复制。命中路径临时内存为 `O(1)`（结果中的缺失/回退数组除外，与原实现一致）。
- 计数器 `chain_visits`、`cache_hits`、`cache_misses` 为 `Int32` 测试观测字段（私有），不改变公开接口。

## 缓存失效

- 成功执行 `set_token`、`set_mode`、`add_node`、`set_parent` 都会递增 `revision`；`resolve` 入口比较 `cache_revision != revision` 时清空缓存并同步代际。失败的 `set_parent`/`add_node`（未知节点、循环、重复 ID 等）不递增、不改树、不破坏已变热缓存。
- `set_mode` 仍按旧语义重建默认令牌表并切换明暗；`set_token` 仍覆盖单个令牌；二者失效缓存后结果与未缓存路径一致。
- 缓存键包含状态码，状态覆盖切换不会读到其他状态的结果；父样式缓存仅在当前代际有效，改父后子树整体按新父链重算。

## 反例与固定验证点

1. **深链最坏形状**：512 层链旧实现每层线性找 ID，约 `512×512` 次 ID 比较；新实现首次解析叶子只访问 512 个节点（`chain_visits == depth`），二次解析 0 次链访问。白盒测试对深度 64/128/256/512 断言访问数恰为深度，并另建 576 节点宽树断言解析高度 64 的叶子只访问 64 个节点，证明访问量随高度而非总节点数增长。
2. **状态覆盖优先级**：父节点 `Hover` 设为绿，子节点 `base` 设为蓝时，子节点 `Hover` 必须为蓝（子基础覆盖晚于父状态覆盖），且 `Disabled` 不得泄漏 `Hover`；父节点 `Hover` 缓存复用于子节点后仍保持该顺序。另测根节点 `Pressed` 自身覆盖正确、中间节点 `base` 覆盖祖先状态。
3. **改父与子树**：`set_parent` 将中间节点从红根移到蓝根后，整棵后代子树颜色同步变化；再摘到根后回退到主题令牌；未知父/自身/后代环均拒绝且原树不变。
4. **循环**：公开 `set_parent` 拒绝自环与多级后代环；白盒直接注入内部父指针成环并递增版本后，`resolve` 通过访问戳返回 `cycle detected while resolving style 3`，不会死循环。
5. **缓存命中/失效**：预热后重复解析无链访问且 `cache_hits` 增加；`set_token`、`set_parent`、`set_mode`、`add_node` 后必须未命中并输出新样式；失败的 `set_parent(2,2)` 后热缓存仍命中。
6. **继承与回退**：多级基础继承、状态切换、缺失/非法类型令牌回退、明暗模式差异与切换、`theme_diff` 仅重绘与重排分类均沿用既有测试并保持通过。

## 验证结果

- `moon test --target native modules/theme`：退出码 0，`Total tests: 10, passed: 10, failed: 0.`（原有 2 条 + 新增黑盒 3 条 + 新增白盒 5 条；旧断言未改动）。
- `moon test --target native --release modules/theme`：退出码 0，`Total tests: 10, passed: 10, failed: 0.`。
- `moon check --target native modules/theme`：退出码 0，0 errors；仅剩既有 `theme_test.mbt` 未限定包名警告，本次新增代码无新警告。
- `moon fmt modules/theme`：执行成功；本次新增/修改的 `theme.mbt` 与两个新测试文件已格式化；工具顺带改动的旧 `theme_test.mbt` 已用 `git restore` 恢复，保持既有测试文件原样。
- 未测项：未接入真实控件绘制与 D2D 颜色；未解析外部主题文件（fixtures 仅作固定参考）；未实现透明度/渐变令牌；未记录墙钟时间，使用访问计数与命中/未命中计数验证规模与缓存行为。

## R4 接入点

- 将 `ResolvedStyle` 映射到 C01 控件绘制、字体测量与盒模型布局；主题切换仍用 `theme_diff` 决定 `RepaintOnly`/`Relayout`。
- 缺失令牌与回退令牌继续由 `missing_tokens`/`fallback_tokens` 输出，R4 可记录到诊断而非静默忽略。
- 若 R4 批量解析大量控件：同一状态同一节点重复解析可直接命中缓存；父/子/兄弟节点共享父样式缓存；主题变更（`set_token`/`set_mode`/`set_parent`/`add_node`）后缓存按版本整体失效，无需手动清理。
- 需要观测热路径时可在本包内读取私有计数器 `chain_visits`/`cache_hits`/`cache_misses`；对外仍保持现有公开 API 不变。
