# B03 组件树实现报告

## 工作区基线

- 分支：`task/b03`
- 基线 HEAD：`27fb2de956103fc324a2572f29ad4dbb710750cd`
- 目标：仅修改 `modules/b03`，未提交，未改动公共契约、其他模块或根目录配置。
- 实现语言/依赖：MoonBit native，仅依赖标准库与共享契约
  `import { "yyd-C-2009/cairn-ui/contracts" @c }`。

## 修改/新增文件

- 修改 `modules/b03/moon.pkg`：仅添加对共享 contracts 的导入。
- 新增 `modules/b03/tree.mbt`：组件树实现。
- 新增 `modules/b03/tree_test.mbt`：独立测试（13 个测试块）。
- `modules/b03/pkg.generated.mbti`：由 `moon check` / `moon test` 自动更新，未手工编辑。
- 新增 `modules/b03/REPORT.md`：本报告。

## 公开接口

### 错误类型

`pub suberror TreeError`：

- `InvalidNodeId(@c.NodeId)`：NodeId <= 0。
- `NodeNotFound(@c.NodeId)`：从未存在或未知的正 ID。
- `NodeReleased(@c.NodeId)`：节点（或其子树）已被释放，墓碑拒绝访问。
- `DuplicateKey(String)`：同一父节点下键重复（不静默覆盖）。
- `KeyNotFound(String)`：父节点下不存在该键。
- `NotAChild(@c.NodeId)`：目标节点不是指定父节点的直接子节点。
- `IndexOutOfBounds(Int32)`：插入/移动索引越界。
- `CannotReleaseRoot`：禁止释放根节点。
- `IdExhausted`：Int32 正 NodeId 空间耗尽（防御性错误）。

### 树类型

`pub(all) struct ComponentTree`（字段私有）：

- 根节点：`ComponentTree::new() -> Self`；根 NodeId 固定为 1。
- 查询：
  - `root_id() -> @c.NodeId`
  - `contains(@c.NodeId) -> Bool`
  - `is_released(@c.NodeId) -> Bool`
  - `parent_of(@c.NodeId) -> Result[@c.NodeId, TreeError]`（根父 ID 返回 0）
  - `key_of(@c.NodeId) -> Result[String?, TreeError]`（根返回 `None`）
  - `children(@c.NodeId) -> Result[Array[@c.NodeId], TreeError]`（防御性副本）
  - `child_keys(@c.NodeId) -> Result[Array[String], TreeError]`（防御性副本）
  - `child_by_key(@c.NodeId, String) -> Result[@c.NodeId, TreeError]`
- 键控增删移动：
  - `create_child(parent, key) -> Result[@c.NodeId, TreeError]`（追加）
  - `insert_child(parent, index, key) -> Result[@c.NodeId, TreeError]`
  - `move_child(parent, from_index, to_index) -> Result[Unit, TreeError]`
  - `move_child_by_key(parent, key, to_index) -> Result[Unit, TreeError]`
  - `remove_child(parent, child) -> Result[Int32, TreeError]`（返回释放节点数）
  - `remove_child_by_key(parent, key) -> Result[Int32, TreeError]`
  - `set_children(parent, keys) -> Result[Array[@c.NodeId], TreeError]`：按键协调；已有键保留原 NodeId 及子树，新键分配新 ID，缺失键释放整棵子树；输入重复键在修改前原子报错。
- 释放：
  - `release(id)` / `release_subtree(id) -> Result[Int32, TreeError]`：释放整棵子树并从父节点摘除，返回释放节点数；根节点返回 `CannotReleaseRoot`。
- 脏标记与计数：
  - `mark_dirty(id) -> Result[Int32, TreeError]`：沿父链向上标记到根，返回本次由干净变脏的节点数。
  - `is_dirty(id) -> Result[Bool, TreeError]`
  - `has_dirty() -> Bool`
  - `dirty_nodes() -> Array[@c.NodeId]`
  - `clear_dirty(id) -> Result[Bool, TreeError]`：只清该节点。
  - `refresh(id) -> Result[Int32, TreeError]`：清除该节点及全部祖先。
  - `clear_subtree_dirty(id) -> Result[Int32, TreeError]`：清除子树（不含祖先）。
  - `clear_all_dirty() -> Int32`
  - `stats() -> TreeStats`

### 统计类型

`pub(all) struct TreeStats`：

- `live_nodes`、`dirty_nodes`
- `created_total`、`released_total`
- `dirty_mark_calls`、`dirty_new_marks`、`dirty_path_visits`
- `dirty_clear_calls`、`dirty_cleared`

`live_nodes` / `dirty_nodes` 为实时统计；其余为累计可观测计数。`dirty_clear_calls` 按公开清除调用次数计，`dirty_cleared` 按实际清除的脏标志个数计。

## 命令与真实结果

在 `C:/workspace/Projects/cairnui/cairn-ui-tasks/B03` 执行：

1. `moon check --target native`
   - exit code：`0`
   - 真实结尾输出：`Finished. moon: ran 3 tasks, now up to date (21 warnings, 0 errors)`
   - 21 条 warning 均为 `result_error_return`（编译器建议可失败 API 用 `T raise E`；本模块为满足“返回明确错误”刻意使用 `Result[T, TreeError]`），不是错误。
2. `moon test --target native modules/b03`
   - exit code：`0`
   - 真实 stdout：`Total tests: 13, passed: 13, failed: 0.`
3. `moon fmt`
   - exit code：`0`，仅格式化 `modules/b03` 内文件；`git status` 确认没有触碰 `modules/b03` 之外的文件。

## 已验证行为与测试覆盖

13 个测试全部通过：

1. `new tree has stable root and rejects invalid ids`：根 ID=1、根无键、根父 ID=0、非法/不存在 ID 错误、空树统计。
2. `create children and traverse nested tree`：键控创建、父子关系、键查询、深度优先遍历、缺键错误。
3. `children and child_keys return defensive copies`：返回数组副本，外部篡改不影响树。
4. `duplicate keys return explicit errors and never overwrite`：`create_child` / `insert_child` / `set_children` 重复键均明确报错且不修改树、不创建节点、不静默覆盖。
5. `insert child at index validates bounds`：头部/中间/尾部插入，负索引与越界索引报错且不改变树。
6. `move child preserves node identity and subtree`：索引移动与按键移动后 NodeId、键、子树关系保留，同位置移动为 no-op，非法移动报错无副作用。
7. `set_children keeps existing NodeIds and releases removed subtrees`：重排保留 NodeId 与子树，移除键释放整棵子树且返回新 ID；清空列表只保留根。
8. `remove child releases entire subtree and never reuses ids`：按 ID/按键删除释放子树、返回释放计数、重新添加同键得到新 NodeId、旧 ID 永久不可用、非直接子节点报 `NotAChild`。
9. `release subtree protects root and validates ids`：释放整棵子树及叶节点、根释放被拒、重复释放/无效 ID/未知 ID 分别报错。
10. `re-marking dirty propagates to ancestors and counts`：叶节点置脏向上传播到根，重复置脏不增加新标记，传播路径与新增计数可观测。
11. `clear, refresh and subtree clear update dirty flags and counters`：`clear_dirty`、`refresh`、`clear_subtree_dirty`、`clear_all_dirty` 的清除范围与计数均验证。
12. `released subtree drops its dirty flags and is inaccessible`：释放带脏标记的子树后节点不可访问、实时脏节点数正确、祖先脏标记保留、清除计数正确。
13. `set_children preserves parent dirty flag and rejects released parent`：重排不丢失父节点脏标记；已释放节点作为父节点进行任何操作都返回 `NodeReleased`。

## 未测项

- Int32 NodeId 用尽（`IdExhausted`）分支未在测试中实际构造（需 21 亿级分配；实现中有单调计数与溢出前检查）。
- “UI 树仅主线程修改”是契约约束，当前纯 MoonBit 实现未做运行时线程断言；文档和接口按单线程使用设计，未测试跨线程调用。
- 具体 GC 回收时机未作断言（逻辑释放即从存活表移除并写入整型墓碑，不持有节点对象引用）。
- 大规模树性能/压力测试未包含在 B03 测试中。
- 与 B02/B04/B05 等未完成模块的集成未验证（按任务要求不依赖未完成模块）。
- 根节点显式销毁整棵树未提供（根只能随树对象一起被 GC 回收）；当前只允许释放非根子树。

## 资源释放说明

- 释放节点或子树时，从 `nodes` 存活表中删除该节点及所有后代，并把每个已释放 ID 写入 `released` 墓碑集合；同时把子树根从父节点 `children` 中摘除。
- 墓碑只保存 `Int32 -> Unit`，不保留已释放的 `Node` 或 `children` 数组引用，因此不会返回悬空节点；所有已释放节点查询都返回 `NodeReleased`，`contains` 返回 `false`，`is_released` 返回 `true`。
- NodeId 单调递增且不复用；已释放 ID 永远不能被重新命中。
- 实际内存由 MoonBit GC 在节点对象不可达后回收；本模块不持有 OS 资源、GPU 资源或外部句柄，因此不需要额外的 FFI 配对释放。
- 根节点不可释放（`CannotReleaseRoot`），避免出现无根树；整棵树丢弃后由 GC 统一回收。

## 接线要求 / 待接线接口

- 本模块是独立树结构适配入口，不修改 `contracts/types.mbt`，也不依赖其他未完成模块。
- `ComponentTree` 应在 UI 主线程创建和修改；跨线程传递时不得传 MoonBit GC 指针（只应传序列化的整型 ID/原生数据，按契约由调用方保证）。
- 供布局/事件/绘制模块接线的基础接口：`root_id`、`parent_of`、`children`、`child_by_key`、`child_keys`、`key_of`、`contains`、`is_released`。
- 脏标记接线约定：结构修改（插入/删除/移动/`set_children`）本身**不会自动**置脏；调用方在修改后对受影响节点或其父节点显式调用 `mark_dirty`，再通过 `is_dirty` / `has_dirty` / `dirty_nodes` / `stats` 查询，处理完成后用 `clear_dirty` / `refresh` / `clear_subtree_dirty` / `clear_all_dirty` 清除。
- `set_children` 可直接作为键控重排入口：保留的同键节点 NodeId 不变，移除键的子树整体释放（返回释放节点数可通过 `stats().released_total` 交叉核对）。
- 节点当前仅保存键、父子关系、子节点顺序与脏标记，不包含布局/绘制数据；布局结果、事件目标和绘制指令可在后续模块中以 NodeId 为键独立关联，或在 R2 决定是否扩展节点载荷。

## 契约阻塞

无。`contracts/types.mbt` 已提供 `NodeId`（正整数、0 表示无目标），未发现阻塞本任务实现的契约问题；未修改公共契约。
