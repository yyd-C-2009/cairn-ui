# B04 事件分发 (Event Dispatch) — REPORT

R1 任务 B04。仅 `modules/b04/` 下的文件被修改/新增，未提交。基线 HEAD `27fb2de956103fc324a2572f29ad4dbb710750cd`，分支 `task/b04`。

> **R3.1.1 整改（基线 `311dbbe`）**：`dispatch.mbt` 的节点表改为 ID 哈希索引 + 父子邻接表，子树删除改为显式栈遍历 + 对注册数组做一次稳定过滤 + 一次索引重建，路径定位 O(h)。旧 44 条黑盒断言一字未改；新增 8 条黑盒 + 7 条白盒（访问计数/规模）测试。算法、复杂度、内存、计数、反例、实测输出与 R4 接入点见文末 §11。以下 §1–§10 为 R1 B04 原始记录（其中"逐节点回溯""线性找 ID"等实现描述已由 §11 取代；公开接口与语义规则不变）。

- 目标：从模拟节点矩形与父表命中测试，捕获、目标、冒泡、焦点与指针捕获。验证重叠、停止传播、失焦和节点移除。
- 依赖：仅 MoonBit 标准库与共享契约 `yyd-C-2009/cairn-ui/contracts`（`@c`）。未依赖任何未完成模块，未接线，未改公共契约。

## 1. 文件变动

| 文件 | 状态 | 说明 |
| --- | --- | --- |
| `modules/b04/moon.pkg` | 修改 | 仅添加 `import { "yyd-C-2009/cairn-ui/contracts" @c, }` |
| `modules/b04/dispatch.mbt` | 新增 | 分发引擎实现（命中测试、路由、焦点、指针捕获、移除清理） |
| `modules/b04/dispatch_test.mbt` | 新增 | 44 个黑盒测试（只使用公开 API 与 `contracts`） |
| `modules/b04/pkg.generated.mbti` | 由 `moon check` 自动重生成 | 未手工编辑 |
| `modules/b04/REPORT.md` | 新增 | 本报告 |

`git status --short --untracked-files=all`（最终状态）：

```
 M modules/b04/moon.pkg
 M modules/b04/pkg.generated.mbti
?? modules/b04/REPORT.md
?? modules/b04/dispatch.mbt
?? modules/b04/dispatch_test.mbt
```

即除上面 5 个文件（全部位于 `modules/b04/`）外，工作区没有任何改动。`git diff --check`：exit 0，无输出（无空白/冲突标记问题）。

## 2. 命令与真实结果

在 `C:/workspace/Projects/cairnui/cairn-ui-tasks/B04` 下执行：

### `moon check --target native` — exit 0

```
stdout: (空)
stderr:
Finished. moon: ran 1 task, now up to date (3 warnings, 0 errors)
```

3 条 warning 全部是同一条 lint `[0102] pub_struct_all_private`，出现在本模块三个**故意不透明**的公开类型上：

```
Warning: [0102] dispatch.mbt:81  pub struct NodeEntry { ... }
Warning: [0102] dispatch.mbt:144 pub struct RoutedEvent { ... }
Warning: [0102] dispatch.mbt:247 pub struct Dispatcher { ... }
```

原因：这三个类型必须公开（`Dispatcher`/`RoutedEvent` 是使用入口，`NodeEntry` 出现在公开结构字段类型里，编译器不允许公开定义依赖私有类型），但字段必须对外私有，否则外部代码可以取得 `Array` 引用并 `push` 破坏内部不变量（本版本中 `pub struct` 的字段默认是"外部只读"但仍可读）。实测：去掉 `priv` 后外部可读 `d.entries` 但不可写；加上 `priv` 后外部完全不可见（黑盒测试访问 `d.next_seq` 报 `no field`）。因此保留 `priv` 字段，接受 3 条 lint warning；0 errors。

### `moon test --target native modules/b04` — exit 0

```
Total tests: 44, passed: 44, failed: 0.
```

### 附带验证

- `moon test --target native`（整个工作区）：`Total tests: 45, passed: 45, failed: 0.`（44 个 B04 测试 + 1 个 `mocks` 既有测试），无回归。
- `moon fmt`：已运行，exit 0；`git status` 确认只有 `modules/b04/` 内文件变化，无越界改动。

## 3. 公开接口

定义在 `modules/b04/dispatch.mbt`（完整签名见 `modules/b04/pkg.generated.mbti`）。

### 3.1 几何与滚轮辅助

- `pub fn rect_hit(rect : @c.Rect, x : Double, y : Double) -> Bool` — 左上原点、向右向下、DIP；左闭右开、上闭下开（`[x, x+w) x [y, y+h)`）；`w <= 0` 或 `h <= 0` 的空矩形不命中；NaN 不命中。
- `pub fn wheel_ticks(delta : Double) -> Double` — `delta / 120.0`，向上为正，120 单位为一格。
- `pub fn kind_eq(a : @c.EventKind, b : @c.EventKind) -> Bool`、`pub fn kind_name(k : @c.EventKind) -> String` — 契约的 `EventKind` 未实现 `Eq`/`Debug`，提供等价判定与稳定名字（见 §8）。

### 3.2 类型

- `pub(all) enum Phase { Capture; Target; Bubble }`（`Eq` + `Debug`）。
- `pub(all) struct Delivered { node : Int32; phase : Phase; kind : @c.EventKind }` — 事件到达某个节点的一次投递记录（与该节点是否挂了监听无关）。
- `pub(all) struct DispatchReport { target : Int32; delivered : Array[Delivered]; stopped : Bool; stopped_at : Int32 }` + `pub fn DispatchReport::nodes(Self) -> Array[Int32]`（按投递顺序的节点序列）。
- `pub(all) struct FocusChange { focused : Int32; blur_target : Int32; focus_target : Int32; deliveries : Array[Delivered] }`。
- `pub(all) struct RemovalReport { removed : Array[Int32]; blurred : Int32; released_captures : Array[Int32]; deliveries : Array[Delivered] }`。
- `pub struct RoutedEvent`（不透明，仅访问器）：
  `node() -> Int32`、`target() -> Int32`、`target_id() -> @c.NodeId`、`kind() -> @c.EventKind`、`phase() -> Phase`、`x() -> Double`、`y() -> Double`、`delta() -> Double`、`code() -> Int32`、`time_us() -> Int64`、`stop_propagation() -> Unit`、`stop_immediate_propagation() -> Unit`、`propagation_stopped() -> Bool`。
- `pub struct Dispatcher`（不透明，全部字段私有）+ `pub struct NodeEntry`（内部存储记录，字段私有，仅供 `Dispatcher` 的公开字段类型使用，不属于使用面）。

### 3.3 `Dispatcher` 方法

节点与父表：
- `new() -> Dispatcher`
- `add_node(id, rect, parent? = 0, z? = 0) -> Bool` — `id` 必须为正且未注册；`parent` 为 0 表示根；`z` 为层叠序（大者在上面）。
- `remove_node(id, time_us? = 0L) -> RemovalReport` — 删除节点及其整棵子树（见 §6）。
- `set_rect(id, rect) -> Bool`、`set_z(id, z) -> Bool`、`set_parent(id, parent) -> Bool`（拒绝自环与任何会成环的父节点）。
- `has_node(id) -> Bool`、`node_count() -> Int32`、`rect_of(id) -> @c.Rect?`、`parent_of(id) -> Int32?`、`z_of(id) -> Int32?`、`children_of(parent) -> Array[Int32]`。
- `path_to_root(id) -> Array[Int32]` — `[id, parent, ..., root]`，只包含已注册节点；`0`/未知 id/未注册父节点/环都会终止链（未知 id 返回空数组）。
- `capture_path(id) -> Array[Int32]` — 根到 `id` 的顺序（捕获顺序）。

命中测试：
- `hit_test(x, y) -> Int32`（无命中返回 0）。
- `hit_test_node(x, y) -> @c.NodeId`。

监听与分发：
- `on(node, handler : (RoutedEvent) -> Unit) -> Bool`（节点未注册返回 false；同节点多个监听按注册顺序执行）。
- `off(node) -> Bool`、`listener_count(node) -> Int32`、`clear() -> Unit`。
- `dispatch(ev : @c.InputEvent) -> DispatchReport`（指针 id 固定为 0）。
- `dispatch_pointer(pointer_id, ev) -> DispatchReport`（指针捕获按 pointer id 独立）。
- `dispatch_to(target, ev) -> DispatchReport`（显式目标，跳过目标解析）。

焦点：
- `focused() -> Int32`、`focused_id() -> @c.NodeId`。
- `set_focus(node, time_us? = 0L) -> FocusChange?` — `node` 为 0 表示清除焦点；节点不存在或为负返回 `None` 且不改状态。
- `clear_focus(time_us? = 0L) -> FocusChange`。

指针捕获：
- `capture_pointer(pointer_id, node) -> Bool`（节点未注册返回 false；覆盖该指针的原捕获）。
- `release_pointer(pointer_id) -> Bool`、`captured_node(pointer_id) -> Int32`（未捕获为 0）。

## 4. 已声明的语义规则

1. **命中重叠规则**：命中集合中取 `z` 最大者；`z` 相同取"后添加"（注册序号更大）者。被移除后重新添加的节点获得新的注册序号，因此重新位于同 `z` 的顶部。空矩形（`w <= 0` 或 `h <= 0`）永不命中，也不遮挡下面的节点。
2. **目标解析顺序**（`dispatch` / `dispatch_pointer`）：
   - `ev.target.value != 0` → 直接作为目标（显式目标优先于命中测试与指针捕获；供键盘、焦点事件与合成测试使用）；
   - `KeyDown` / `KeyUp` / `Focus` / `Blur` 且 `target` 为 0 → 焦点节点（无焦点则目标为 0，事件不投递）；
   - `Move` / `Down` / `Up` / `Wheel` → 该 pointer id 有捕获则取捕获节点，否则用 `hit_test(ev.x, ev.y)`；
   - 解析结果为 0 或未注册节点 → 不投递任何事件（`delivered` 为空）。
3. **路由**：捕获为 根 → 目标的父节点，然后目标阶段，然后冒泡为 目标的父节点 → 根。祖先链完全由父表决定，只包含已注册节点。`DispatchReport.delivered` 记录链上每一个节点（无论是否挂了监听）。
4. **停止传播**：任一监听调用 `stop_propagation()` 后，当前阶段剩余节点与后续所有阶段都不再收到事件；同一节点上已注册的其余监听仍会执行（快照语义）。`stop_immediate_propagation()` 额外跳过当前节点剩余的监听（本节点后续投递也随之终止）。
5. **监听快照**：每次投递开始时对监听列表取快照；分发过程中新增的监听不在本次投递内执行（`on` 在下一阶段/下一次分发才生效）。
6. **所有 `EventKind` 都走"捕获 + 目标 + 冒泡"三段路由**（包括 `Focus` / `Blur`；不实现 DOM 的"焦点事件不冒泡"特例），以便父节点也能观察焦点变化。这是本模块对契约缺口的明示简化。
7. **焦点**：
   - `set_focus(b)`（原来聚焦 a）→ 先把焦点记录清为 0，向 a 投递 `Blur`（target = a）；再把记录设为 b，向 b 投递 `Focus`（target = b）。监听回调中读取 `focused()` 看到的已是新状态。
   - 焦点不变则无事件（`deliveries` 为空）。
   - 焦点事件的位置为 `(0, 0)`、`delta = 0`、`code = 0`，时间取调用方传入的 `time_us`。
8. **指针捕获**：捕获后该 pointer id 的所有指针事件都改投到捕获节点（即使指针移出矩形或其他节点矩形之上）；释放后恢复命中测试。显式目标仍然优先于捕获。
9. **滚轮**：不改变 `delta` 的符号与数值，原样传递给监听；`wheel_ticks` 提供 120 单位一格的换算（向上为正）。

## 5. 测试覆盖（44 个，全部通过）

黑盒测试 `modules/b04/dispatch_test.mbt` 仅经公开 API 与 `@c` 契约访问，未触碰私有成员。测试树：`1 (0,0,100,100)` → `2 (10,10,50,50)` → `3 (20,20,10,10)`。

| 主题 | 用例（测试名） |
| --- | --- |
| 矩形边界 | `rect_hit: left/top inclusive, right/bottom exclusive`、`rect_hit: empty rectangles never hit`、`hit test works with negative coordinates` |
| 重叠与 z 序 | `hit test: later added node wins when z is equal`、`hit test: larger z wins over registration order`、`hit test: empty top node does not block the node below`、`hit test: removing and re-adding a node puts it back on top`、`set_rect moves the hit region` |
| 滚轮 | `wheel_ticks: 120 units per notch, positive is up`、`wheel event keeps its sign and delta through dispatch` |
| 节点/父表 | `add_node validates ids, duplicates and parents`、`parent table defines the ancestor chain`、`set_parent rejects cycles and reparenting changes routes` |
| 捕获/目标/冒泡 | `capture, target, bubble order on a deep node`、`single root node receives only the target phase`、`listeners observe every phase in order`、`dispatch to a point outside every rectangle delivers nothing`、`explicit target bypasses hit testing`、`event payload reaches listeners` |
| 停止传播 | `stop propagation in capture stops target and bubble`、`stop propagation at the target stops the bubble phase`、`stop propagation during bubble keeps the remaining bubble nodes out`、`stop_propagation still runs the other listeners on the same node`、`stop_immediate_propagation skips the remaining listeners on the node`、`listeners added during a dispatch do not run in the same delivery` |
| 焦点 | `focus and blur: blur the old node, then focus the new node`、`focus and blur events carry the target and the timestamp`、`set_focus rejects unknown nodes and keeps the current focus`、`set_focus on the focused node is a no-op`、`clear_focus blurs the focused node`、`key events route to the focused node`、`key events without focus are dropped` |
| 指针捕获 | `pointer capture routes pointer events to the capture node`、`pointer captures are independent per pointer id`、`drag flow: capture on Down, route Moves, release on Up`、`capture_pointer rejects missing nodes`、`hit testing does not take over a captured pointer` |
| 节点移除 | `removing a node removes its subtree and stops hit testing`、`removing the focused node fires Blur and clears focus`、`removing an ancestor of the focused node also blurs it`、`removing a node releases the pointer captures held on it`、`removing a node drops its listeners` |
| 资源/枚举 | `off, listener_count and clear release listeners`、`kind_eq and kind_name cover every EventKind` |

任务要求逐项对应：重叠（z / 后添加优先 / 空矩形不遮挡）、停止传播（捕获、目标、冒泡三个阶段 + immediate + 同节点其余监听）、失焦（焦点转移触发 Blur、清除焦点触发 Blur、移除触发 Blur）、节点移除（不再命中、子树移除、焦点清理、捕获释放、监听释放）、指针捕获路由与释放、边界矩形左闭右开/空矩形不命中、Wheel 符号/120 一格。

## 6. 节点移除语义

`remove_node(id, time_us?)`：

1. 收集 `id` 及其全部后代（按注册顺序），已在 `RemovalReport.removed` 返回；`id <= 0` 或未注册时返回空报告且不改状态。
2. 若当前焦点落在被移除子树内：先把焦点记录清 0，在**树仍完整**时向原焦点节点投递一次 `Blur`（走正常三段路由，祖先链与监听都还在），投递记录写入 `RemovalReport.deliveries`，原焦点写入 `blurred`。
3. 释放指向被移除子树的所有指针捕获（pointer id 写入 `released_captures`），指针回到命中测试。
4. 丢弃被移除节点的监听（释放闭包引用），再从节点表与父表中移除条目。

## 7. 资源释放说明

- 全部状态都由 `Dispatcher` 独占拥有：节点表、父表、监听表、焦点记录、指针捕获表；无 FFI、无原生句柄、无全局表、无 `unsafe`。
- 释放路径：
  - `remove_node` 释放该子树的条目、监听与捕获（§6）；
  - `off(node)` 释放单节点监听；
  - `clear()` 一次性清空全部状态（节点、父表、监听、焦点、捕获、注册序号），`Dispatcher` 之后仍可继续使用（测试覆盖）；
  - `Dispatcher` 值本身被 GC 回收时，其内部数组与 Map 随之回收；监听闭包在 `remove_node` / `off` / `clear` 后不再被持有。
- 分发过程中取监听快照，因此监听在回调里增删监听或移除节点都不会破坏当前投递的迭代。
- 线程约束：按 CONTRACTS.md，UI 树仅主线程修改；`Dispatcher` 非线程安全，只在主线程使用，跨线程传递由调用方负责（本模块不创建线程、不跨线程传 GC 指针）。

## 8. 契约观察与阻塞

**契约阻塞：无。** 未修改 `contracts/` 任何文件，未遇到必须停下的阻塞。以下为在不改契约前提下的适配决定，供 R2 接线时确认：

1. `@c.EventKind` 未派生 `Eq`/`Debug` → 任何比较/打印都需要在本包侧实现，故导出 `kind_eq` / `kind_name`。
2. `@c.NodeId` 未派生 `Eq`/`Debug` → 节点比较统一用 `NodeId.value : Int32`；`Dispatcher` 内部一律使用 `Int32`（0 = 无），并在 `hit_test_node` / `focused_id` / `RoutedEvent::target_id` 三个出口转回 `@c.NodeId`。
3. `@c.InputEvent.target : NodeId` 的双重用途：`value != 0` 视为"已解析目标"（优先于命中测试与指针捕获）；`value == 0` 视为"未指定，请分发器解析"。这需要 A01 `@c.Window::poll` 产出的鼠标事件把 `target` 填 0（见 §9）。
4. 指针捕获按 pointer id 分离，但 `InputEvent` 没有 pointer id 字段 → 捕获路由通过 `dispatch_pointer(pointer_id, ev)` 的额外参数区分；单指针场景（鼠标）用默认 `dispatch`（pointer id 0）即可。`InputEvent.code` 未被本模块挪作 pointer id 使用，保持"后端定义的按钮/键码"含义。
5. `Focus`/`Blur` 作为 `EventKind` 的成员，本模块统一走三段路由（见 §4.6）；若 R2 要求焦点事件不冒泡，需要契约侧区分或接线层过滤，届时以契约为准。
6. `InputEvent.time_us` 在合成事件（`Focus`/`Blur` 与移除时的 `Blur`）中由调用方通过 `time_us?` 传入；未传时为 0。分发器自身不读时钟，保持可注入、可测试。

## 9. 接线要求 / 待接线接口

本模块未接线（任务禁止）。R2 组合时需要：

1. **事件源 → 分发器**：A01 `@c.Window::poll` 返回的 `InputEvent` 直接喂给 `Dispatcher::dispatch(ev)`（鼠标/滚轮，`target = 0`）；键盘事件的 `target` 建议填 0，由分发器按焦点解析。
2. **布局 → 节点表**：B02/B03 的 `LayoutResult.{node, bounds}` 与父关系映射到 `add_node(node.value, bounds, parent=parent.value, z=...)`；布局更新后调用 `set_rect`（增量）或重建；节点删除/子树释放时调用 `remove_node`（B03 的"已删节点不可访问"由这里保证事件也不再到达）。
3. **组件监听**：组件把处理器挂到 `on(node.value, handler)`，在 `RoutedEvent` 上按 `phase()` 区分捕获/目标/冒泡，需要时调用 `stop_propagation()` / `stop_immediate_propagation()`。
4. **焦点**：文本输入/按键聚焦组件调用 `set_focus(node.value, time_us=micros)`；失焦清理或节点删除无需手工清焦点（`remove_node` 会触发 `Blur` 并清理）。
5. **指针捕获**：需要拖拽抓取的组件在 `Down` 回调里调用 `capture_pointer(pointer_id, node.value)`（回调闭包可捕获 `Dispatcher`，测试 `drag flow: capture on Down, route Moves, release on Up` 已验证此流程），在 `Up` 里 `release_pointer(pointer_id)`。
6. **悬停/进入离开**：契约的 `EventKind` 没有 `Enter`/`Leave`，R2 若需要应在接线层用 `Move` + `hit_test` 差分实现，或扩契约。
7. **重绘**：`dispatch` 的返回报告（`delivered`）可用于决定哪些节点需要失效/重排；本模块不产生 `DamageRegion`，不调用 `@c.Window::invalidate`。

## 10. 未测项与已知限制

- **未验证**：真实 Win32 消息（`WM_MOUSEMOVE` / `WM_LBUTTONDOWN` / `WM_MOUSEWHEEL`）到 `InputEvent` 的映射、DPI 缩放到物理像素、以及与 A01 事件队列的时序——属 A01 与 R2 接线验收，本模块只用模拟节点矩形与父表，不得当作硬件验收。
- **未实现**：`Enter`/`Leave`/`DragOver` 等契约中不存在的语义；事件优先级/被动监听；键盘焦点环（Tab 导航）与可聚焦性判定；滚动偏移/裁剪对命中测试的影响（命中测试直接用节点矩形，未叠加祖先裁剪或偏移；若 R2 有裁剪容器，需要先把裁剪与平移折算进 `rect` 或用 `PushOffset`/`PushClip` 的对偶逻辑预处理坐标）。
- **未测**：极端规模（数千节点）命中测试性能（线性扫描，O(n)，未做空间索引——B07 的空间索引在接线层可复用）；并发/跨线程使用（本模块明确仅主线程）；`NaN`/`±Inf` 输入（实现用 `!(w > 0.0)` 这类写法保证不命中，但未写用例覆盖 NaN 与 Inf）。
- 已知限制：一次投递的监听快照拷贝，热路径上有小量分配；`dispatch_to` 对每个投递节点新建一个 `RoutedEvent`（每个节点一个可变标志位），未做对象复用。
- `NodeEntry` 作为 `pub struct` 出现在 `pkg.generated.mbti` 中但字段全私有，仅为满足"公开定义不得依赖私有类型"的编译器约束；不属于对外使用面，R2 不应依赖它。

## 11. R3.1.1 整改：ID 索引、父子邻接表与栈式子树删除

基线 `311dbbe`，worktree `C:/workspace/Projects/cairnui/.r311-workers/input`，仅修改 `modules/input/` 下三个文件（`dispatch.mbt`、`dispatch_test.mbt`、新增 `dispatch_wbtest.mbt`）与本报告。公共契约、其他包、`pkg.generated.mbti` 均未改动。

### 11.1 输入规模、频率与硬上限

- 图规模：V = 注册节点数，E = 父子边数（E ≤ V，根无父）。本包**没有**硬上限：`entries` 是只追加的注册顺序数组，节点 id 为任意正 `Int32`（与 `NodeId.value` 同域，因此上限受 `NodeId` 约束）。
- 调用频率：`dispatch` / `dispatch_pointer` / `dispatch_to` 每次事件调用一次 `path_to_root`（O(h)）；`remove_node` 只在树结构变化时调用；`children_of` / `path_to_root` 供布局与测试读取；`on` / `off` / `capture_pointer` 属配置路径。
- 顺序与稳定性：`entries` 始终保持注册顺序（尾部追加 + 一次稳定过滤）；`children_of` 按注册顺序；`remove_node.removed` 按注册顺序（不是 DFS 顺序）；`hit_test` 的"z 大者胜、同 z 后者胜"仍依赖 `seq`（注册序号），删除后不重排。外部顺序一律由数组保证，不依赖哈希表迭代顺序（`captures.each` 仅在 `remove_node` 中用于保序释放，与旧实现相同）。
- 哈希：`index`、`children`、`listeners`、`captures` 为哈希表，其复杂度均为**期望值**；下文所有 O(·) 对哈希项按期望值计算。
- 溢出边界：`visit_gen` 为 `Int32`，达到 `2147483647` 时清零戳数组并从 1 继续（需 2^31 次走链才触发）；三个计数器为 `Int64` 单调累加。id 比较与数组下标均为 `Int32`，节点数超过 `Int32` 上界前 `entries` 本身就先溢出，属既有接口限制。

### 11.2 算法与数据结构

`Dispatcher` 新增四个私有字段（不改变 `pkg.generated.mbti`，公开结构只显示 `// private fields`）：

- `priv index : Map[Int32, Int32]` —— id → `entries` 下标，期望 O(1)。`index_of` 由线性扫描改为一次哈希查找。
- `priv children : Map[Int32, Array[Int32]]` —— 父 id → 直接孩子 id，列表按**注册位置**排序。`add_node` 尾部追加（新节点必为最后一项）；`set_parent` 从旧父表删除、按注册位置插入新父表（O(兄弟数)）；`remove_node` 在重建阶段一次性重建，不逐条维护。
- `priv mut visit : Array[Int32]` + `priv mut visit_gen : Int32` —— 访问戳（与 `entries` 等长、按 entry 下标索引）。`path_to_root`、`set_parent` 判环、`collect_subtree`、`rebuild_index` 共用；不再为每次走链分配 `Map`。旧实现每次 `path_to_root` / `set_parent` 都新建一个 `Map[Int32, Bool]`。
- `priv mut id_lookups / walk_steps / entry_scans : Int64` —— 单调工作计数器（见 §11.5），只为白盒测试提供访问计数，每步只多一次常量加法。

关键函数：

- `collect_subtree(node) -> Map[Int32, Bool]`：用 `Array[Int32]` 作**显式栈**沿 `children` 邻接表遍历，每节点只戳记一次（`add_node` 允许把父写成尚未注册的 id，因此可以构造出环，戳记保证遍历终止）。返回 doomed 集合；成本 O(V_sub + E_sub)，深度任意不爆调用栈。
- `rebuild_index()`：一次 O(V + E) 遍历按当前 `entries` 顺序重建 `index`、`children`、`visit` 与 `visit_gen`；因为 `entries` 已是注册顺序，重建出的孩子表天然保序，无需排序。
- `remove_node` 流程（顺序与旧实现逐步对应）：
  1. `node <= 0` 或未注册 → 空报告（1 次 `has_node`）。
  2. `doomed = collect_subtree(node)` —— **在 blur 之前**取快照，与旧实现"先算 `subtree` 再投递 blur"一致。
  3. 焦点落在 doomed → 先清焦点、树仍完整时投递 `Blur`，记录写入 `report.deliveries`（走正常三段路由，`path_to_root` 现在是 O(h)）。
  4. 一次遍历 `captures`，释放指向 doomed 的捕获（保持 Map 插入顺序）。
  5. 对 `entries` 做**一次稳定过滤**：doomed 条目丢弃并各做一次 `listeners.remove_and_get`（每个监听表一次擦除，不是逐个 `remove_node`），其余按原顺序进入 `kept_entries`；`removed` 在此按注册顺序产生。
  6. `entries = kept_entries` 后调用一次 `rebuild_index()`。
  删除后续逻辑中没有逐个 `remove_node` 调用，也没有"对每个节点重扫全表"或"对每个节点重建索引"。

### 11.3 复杂度（整改前后）

| 操作 | 整改前 | 整改后 |
| --- | --- | --- |
| `has_node` / `rect_of` / `parent_of` / `z_of` / `set_rect` / `set_z` / `on` / `capture_pointer` | O(V) 线性查找 | 期望 O(1) |
| `children_of(p)` | O(V) | O(deg(p)) |
| `path_to_root` / `capture_path` | O(h·V)（每步 `has_node` + `parent_of` 各扫一次表），链形 Θ(V²) | O(h)（每节点 1 次 id 查找 + 1 次戳记） |
| `set_parent` 判环 | O(h·V) + 每次分配一个 Map | O(h)（戳记，无分配）+ O(兄弟数)（维持孩子表顺序） |
| `remove_node`（子树 s 个节点、表内 V 个、孩子边 E_s、监听 L、捕获 C） | 对每个节点沿父链逐节点回溯且每步线性找 ID：Θ(V·h·V)，链形 Θ(V³) | O(s + E_s) 遍历 + O(C) 捕获 + O(V) 稳定过滤 + O(V) 重建 = **O(V + E + L + C)** |
| `dispatch_to` / `dispatch` 路由 | O(h·V) + 命中 O(V) | O(h) + 命中 O(V)（命中测试未改，见 §11.8） |
| `hit_test` | O(V) | O(V)（未改；空间索引属 `modules/spatial_index`，R4 接线） |
| `emit` 监听快照 | O(该节点监听数) | 未改 |

复杂度结论：批量删除（一次 `remove_node` 删整棵子树）为 O(V + E + 监听器数 + 捕获数)；路径定位 O(h)。**反例边界**：单个叶子的 `remove_node` 仍为 O(V)，因为稳定过滤与重建各扫一次全表（这是任务书指定的"过滤一次并重建索引"方案）；`set_parent` 的老/新父孩子表更新为 O(兄弟数)，大扇出父下频繁重挂可能退化（见 §11.8）。

### 11.4 内存

- 常驻（相对旧实现新增）：`index` 约 V 个哈希项；`children` 约 V 个键 + E 个头 + 每键一个数组对象（含空表清理）；`visit` V × 4 B。全部由 `Dispatcher` 独占持有，`clear()` 与 `remove_node` 的重建会释放旧表，`Dispatcher` 被回收时一并释放；无 FFI、无全局表、无 `unsafe`。
- 临时：`collect_subtree` 的 doomed `Map`（O(s)）与显式栈（最坏 O(s)）；`remove_node` 的 `kept_entries`（O(V - s)）；`path_to_root` 结果数组 O(h)。旧实现在 `path_to_root` / `set_parent` / `subtree` 里每次调用都分配 `Map`，改后这些分配消失。
- 监听器闭包：被删节点在过滤阶段即从 `listeners` 表移除，引用可被回收（与旧实现一致）。

### 11.5 访问计数（白盒）

`modules/input/dispatch_wbtest.mbt`（新增，编译进 `input.internal_test`，不改变公开接口）读取三个私有计数器：

- `id_lookups`：`index_of` 调用次数（每次 = 一次期望 O(1) 的 id→下标查找）。
- `walk_steps`：父/子链走链步数（`path_to_root`、`set_parent` 判环、`collect_subtree`）。
- `entry_scans`：被检查的 `entries` 项或孩子表项数（`hit_test`、`children_of`、`collect_subtree` 读孩子、删除过滤、`rebuild_index`）。

7 条白盒测试与断言（全部通过）：

| 测试 | 构造 | 断言（实测） |
| --- | --- | --- |
| `wb: path localisation is one step per ancestor` | 链 n=300 | `path_to_root` 后 `id_lookups == n`、`walk_steps == n`、`entry_scans == 0`；`capture_path` 后各为 `2n`、`2n`、`0`；再查中间节点只多 `n/2` 步 |
| `wb: long chain removal is traversal plus one filter pass` | 链 n=400 删根 | `removed` 升序 400 项；`id_lookups == n+1`；`walk_steps == n`；`entry_scans == 2n-1`（= n-1 孩子表访问 + n 过滤扫描 + 0 重建） |
| `wb: removal work scales linearly from n to 8n` | 链 n=100/200/400/800 | 每次加倍三个计数 ≤ 2×（+8 常数），路径定位同理；旧 O(n³) 在此曲线为 8× / 64× |
| `wb: batch subtree removal costs V plus E` | 根 + 40 分支 × 15 叶（V=641，E=640） | `removed` = 注册顺序 1..641；`id_lookups == V+1`；`walk_steps == V`；`entry_scans == V+E` |
| `wb: middle branch removal keeps the surviving order` | 同上，删中间分支（11 节点：mid + 10 叶，V=331） | 遍历步 == 11；`entry_scans == 2V-1`（= 10 孩子表访问 + V 过滤扫描 + (V-11) 重建 ⇒ 661）；`children_of(1)` 保持注册顺序且不含被删分支 |
| `wb: children_of reads only its own children` | 3 个孩子的父 + 3000 节点长链（V=3005） | `children_of(1) == [2,3,4]`，`id_lookups == 0`、`walk_steps == 0`、`entry_scans == 3`（旧实现扫 3005 项） |
| `wb: reentrant remove during blur keeps counters and table consistent` | 5 节点链，Blur 监听里再 `remove_node(2)` | 内层 `removed` 4 个、外层 `removed == [1]`、`blurred == 5`；`walk_steps == 14`、`id_lookups == 16`、`entry_scans == 14`；表重建后可继续使用 |

### 11.6 反例（静态推导为准，未测墙钟时间）

1. **链形 O(V³)（旧 `subtree`）**：V=n、h=n，对每个 `entries[i]` 沿父链上溯至多 h 步，每步 `parent_of` → `index_of` 线性扫描 V ⇒ Θ(V²h)=Θ(n³)。n=400 约 6.4×10⁷ 次 id 比较，n=800 约 5.1×10⁸。新实现同形状为线性（见 §11.5 精确计数）。
2. **路径 O(V²)（旧 `path_to_root`）**：每步 `has_node` + `parent_of` 各扫一次表 ⇒ Θ(hV)。新实现每节点恰好 1 次查找、1 步、0 次表扫描。
3. **`children_of` 全表扫描**：3 个孩子却扫 V 项（V=3005 时为 3005 次比较）。现在只读该父的孩子表。
4. **重入反例（blur 中再删/再加）**：旧实现按 blur 前算出的 id 集合过滤；新实现保持"blur 前快照"语义。测试 `a blur listener may remove nodes...`（外层 `removed == [1]`、内层 2 个）、`a blur listener may add a node...`（blur 中新增的节点存活、重新索引后可命中）锁定行为。
5. **分发中重入**：监听器在目标阶段删除自身（`a listener may remove its own node during dispatch`）或在捕获阶段删除目标（`a capture listener may remove the target before the target phase`）：`delivered` 仍是先解析好的链快照 `1C 2C 3T 2B 1B`，被删节点监听已随节点移除而不再执行；`hit_test` / `children_of` / `path_to_root` 之后完全一致。
6. **环**：`add_node` 只拒绝 `parent == id`，允许 `parent` 指向未注册/后注册的 id，可构造 20→10→…→20 的环。旧实现靠 `seen` Map 终止；新实现靠访问戳，`path_to_root` 结果与旧实现一致（在重复节点之前停止），`collect_subtree` 每节点只访问一次。（注：`set_parent` 另有完整判环，故环只能经 `add_node` 构造。）
7. **注册顺序反例**：先注册子（20, parent=10）后注册父（10），再注册 21、11；DFS 顺序为 `[10,20,21,11]`，`removed` 必须是注册顺序 `[20,10,21,11]`（测试断言）。重挂较早注册的节点（`set_parent(8,1)`）后 `children_of(1) == [2,7,8]`，仍是注册顺序而非追加顺序。
8. **差分测试（固定种子）**：`randomized differential: indexed node table matches the naive reference` 用 LCG（seed 20240517）跑 400 步随机操作（add / remove / set_parent / path / children_of / set_focus / capture_pointer），每步与测试内独立写的朴素参考（仅用 `parent_of` / `has_node` 的逐项上溯）比对 `removed`、`blurred`、`deliveries` 是否为空、捕获是否被释放、`path_to_root`、`capture_path` 长度、`children_of`、`node_count`、`hit_test`。这覆盖了环、悬空父、删除后的重挂等退化状态。

### 11.7 实测命令与结果（worktree `.../input`，HEAD `311dbbe`）

| 命令 | 退出码 | 输出 |
| --- | --- | --- |
| `moon check --target native` | 0 | `Finished. moon: ran 39 tasks, now up to date (456 warnings, 0 errors)`；`modules/input` 只有既有 3 条 `pub_struct_all_private` lint（`NodeEntry` / `RoutedEvent` / `Dispatcher`），无新增告警 |
| `moon test --target native modules/input` | 0 | `Total tests: 59, passed: 59, failed: 0.`（旧 44 + 新黑盒 8 + 新白盒 7） |
| `moon test --target native --release modules/input` | 0 | `Total tests: 59, passed: 59, failed: 0.` |
| `moon test --target native runtime` | 0 | `Total tests: 24, passed: 24, failed: 0.`（`runtime` 是唯一依赖 `modules/input` 的包，兼容） |
| `moon fmt` | 0 | 已运行；它同时改动了仓库内与本包无关的既有格式漂移，已用 `git restore` 全部还原，最终 `git status --short` 只有 `modules/input/` 三个文件 |

未删除、未弱化任何旧断言：`dispatch_test.mbt` 原 44 条测试（第 1–907 行）保持不变，新测试全部追加在其后。`pkg.generated.mbti` 未变（公共接口不变）。新增黑盒测试 8 条：`removing a subtree reports registration order even when a child was added before its parent`、`removing a middle node keeps registration order for the survivors`、`a listener may remove its own node during dispatch`、`a capture listener may remove the target before the target phase`、`a blur listener may remove nodes while an outer removal is in progress`、`a blur listener may add a node while an outer removal is in progress`、`a long chain keeps the same routing and removal semantics`（n=200，深路由 2n-1 次投递）、`randomized differential: indexed node table matches the naive reference`。

### 11.8 未测项、剩余风险与 R4 接入点

- **命中测试仍是 O(V)**：`hit_test` 每次事件线性扫 `entries`。本任务书只要求节点表索引化与删除/路径复杂度；热路径命中测试应在 R4 接 `modules/spatial_index`（保持 z/seq 比较谓词，仅替换候选枚举）。
- **单节点删除仍 O(V)**：每次 `remove_node` 都会做一次稳定过滤 + 一次索引重建，因此"大量叶子逐个删除"是 O(kV)。R4 若确实需要该模式，可改墓碑 + 批量压缩（与 `reactive/runtime.mbt` 的方案一致）；当前按任务书要求只做一次过滤/重建，未预先引入更复杂结构。
- **`set_parent` 维持孩子表顺序为 O(兄弟数)**：注册顺序语义要求按 entry 下标有序插入，故不能 O(1) 换位删除。已有测试锁定语义；若 R4 出现大扇出父下的高频重挂，可加"节点→兄弟槽位"的辅助索引。
- **未测**：真实 Win32 事件时序与 DPI（属 A01/R2 接线）；数千节点下 `hit_test` 的墙钟时间（本次以访问计数替代毫秒阈值，符合 R3.1.1 §复验"计数器优先于易抖动的毫秒阈值"）；跨线程使用（本包明确仅主线程）。
- **接入方式不变**：`add_node` / `set_rect` / `set_z` / `set_parent` / `remove_node` / `dispatch*` / `on` / `off` / `set_focus` / `capture_pointer` 的签名与语义均未变，R2/R4 既有接线与 §9 的接线要求继续有效；批量删除子树仍是一次 `remove_node(root)`。
- **诊断计数器**：三个计数器为私有字段，未进入 `pkg.generated.mbti`；若 R4 需要运行时遥测（每次事件统计 `id_lookups` / `walk_steps`），需先在契约层评审再提升为公开访问器，本包不擅自扩大接口。
