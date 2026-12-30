# B04 事件分发 (Event Dispatch) — REPORT

R1 任务 B04。仅 `modules/b04/` 下的文件被修改/新增，未提交。基线 HEAD `27fb2de956103fc324a2572f29ad4dbb710750cd`，分支 `task/b04`。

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
