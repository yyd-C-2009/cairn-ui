# B05 绘制指令报告

工作区：`C:/workspace/Projects/cairnui/cairn-ui-tasks/B05`
分支：`task/b05`
基线 HEAD：`27fb2de956103fc324a2572f29ad4dbb710750cd`
实现范围：仅 `modules/b05`，未提交，未修改公共契约或其它目录。

## 修改/新增文件

- `modules/b05/moon.pkg`：仅添加 `import { "yyd-C-2009/cairn-ui/contracts" @c }`。
- `modules/b05/display_list.mbt`：绘制列表构建器、校验状态机、几何与栈校验、快照深复制发布。
- `modules/b05/batching.mbt`：材质/资源键、校验摘要与相邻批次划分。
- `modules/b05/b05_test.mbt`：8 个可执行测试（MoonBit test，native target）。
- `modules/b05/pkg.generated.mbti`：由 `moon check` 自动更新，未手工修改。
- `modules/b05/REPORT.md`：本报告。

## 公开接口

来自 `pkg.generated.mbti`：

### 错误类型

- `DrawError`
  - `InvalidRect(String op, x, y, w, h)`（宽高为负或坐标/宽高非有限）
  - `InvalidLine(x1, y1, x2, y2, width)`（非有限或线宽为负）
  - `InvalidTextSize(Double)`（非有限或 <= 0）
  - `InvalidOffset(dx, dy)`（非有限或累加溢出）
  - `PopClipUnderflow` / `PopClipTypeMismatch`
  - `PopOffsetUnderflow` / `PopOffsetTypeMismatch`
  - `UnclosedStacks(depth)`
- 派生 `Eq` / `Debug`。

### 几何与工具

- `intersect_rect(Rect, Rect) -> Rect`：DIP 半开矩形交集，结果宽高钳制到非负，空交集返回 0 宽高矩形。
- `rect_is_empty(Rect) -> Bool`：宽或高 <= 0（契约：空矩形不命中）。

### 构建器 `DisplayListBuilder`

- `DisplayListBuilder::new()`
- 绘制操作（每次校验后才追加，失败不改状态、不追加指令）：
  - `fill(Rect, UInt32) -> Result[Unit, DrawError]`
  - `line(x1, y1, x2, y2, width, UInt32) -> Result[Unit, DrawError]`
  - `text(String, Rect, Double fontSizeDip, UInt32) -> Result[Unit, DrawError]`
  - `image(ResourceId, Rect) -> Result[Unit, DrawError]`
- 栈操作：
  - `push_clip(Rect) -> Result[Unit, DrawError]`
  - `pop_clip() -> Result[Unit, DrawError]`
  - `push_offset(dx, dy) -> Result[Unit, DrawError]`
  - `pop_offset() -> Result[Unit, DrawError]`
- 状态追踪：
  - `clip() -> Rect?`（当前有效裁剪交集，`None` 表示无裁剪）
  - `effective_clip_within(Rect bounds) -> Rect`（有效裁剪与表面边界取交）
  - `offset() -> (Double, Double)`（当前累加偏移）
  - `stack_depth() -> Int`
  - `state() -> PaintState`（`clip`, `offset_x`, `offset_y`, `stack_depth`）
  - `op_count() -> Int`
- 完成与发布：
  - `finish() -> Result[DisplayList, DrawError]`（栈不平衡报 `UnclosedStacks`；复制数组）
  - `publish(seq, scale, DamageRegion) -> Result[FrameSnapshot, DrawError]`（校验栈平衡并深复制）

### 校验与批次

- `validate(DisplayList) -> Result[ValidationSummary, DrawError]`
  - `ValidationSummary { op_count, draw_op_count, stack_op_count, max_stack_depth, final_offset_x, final_offset_y, batches }`
  - `ValidationSummary::batch_count()`
- `partition_batches(DisplayList) -> Result[Array[Batch], DrawError]`（内部走同一校验器）
- `Batch { start, end, clip : Rect?, offset_x, offset_y, key : BatchKey }`
  - `Batch::op_count()`, `Batch::contains(index)`
  - `start` 含、`end` 不含，索引直接指向 `DisplayList.items`；批次内不包含栈操作（栈操作会中止前一批次）。
- `BatchKey`：
  - `SolidFill(UInt32)`（Fill 颜色）
  - `StrokeLine(UInt32)`（Line 颜色）
  - `GlyphRun(UInt32 color, Double fontSize)`（Text 颜色与字号）
  - `ImageResource(Int32 slot, Int32 generation)`

### 快照与数组隔离

- `clone_display_list(DisplayList) -> DisplayList`（复制 items 数组）
- `clone_damage_region(DamageRegion) -> DamageRegion`（复制 rects 数组）
- `publish_snapshot(seq, scale, DisplayList, DamageRegion) -> FrameSnapshot`（同时深复制命令与损伤数组，发布后源数组修改不影响快照）

## 命令与真实结果

初始校验（符合任务前提）：

- `git branch --show-current` -> `task/b05`
- `git rev-parse HEAD` -> `27fb2de956103fc324a2572f29ad4dbb710750cd`
- `git status --short --untracked-files=all` -> 空（初始干净）

实际执行（工作区 `C:/workspace/Projects/cairnui/cairn-ui-tasks/B05`）：

- `moon check --target native`
  - exit code 0
  - 输出：`Finished. moon: ran 33 tasks, now up to date`（0 errors, 0 warnings）
- `moon check --target native --deny-warn`
  - exit code 0
  - 输出：`Finished. moon: ran 33 tasks, now up to date`
- `moon test --target native modules/b05`
  - exit code 0
  - 输出：`Total tests: 8, passed: 8, failed: 0.`
- `moon fmt`
  - exit code 0
  - 输出：`Finished. moon: ran 22 tasks, now up to date`
  - 格式化后仅 `modules/b05` 文件有变化，未触及目录外文件。

## 已验证行为与测试覆盖（8 个测试）

1. `empty and stack-only lists`
   - 空 `DisplayList` 校验成功，计数全 0、批次为空。
   - 仅 Push/Pop 栈操作（无绘制指令）校验成功，`draw_op_count=0`、`stack_op_count=4`、`max_stack_depth=2`、最终偏移 0、批次为空。
2. `unbalanced and mismatched stacks report explicit errors`
   - 空栈 `PopClip` -> `PopClipUnderflow`，空栈 `PopOffset` -> `PopOffsetUnderflow`。
   - `PushClip` 后 `PopOffset` -> `PopOffsetTypeMismatch`，且失败不弹栈、不追加指令、状态不变；随后正确 `PopClip` 成功。
   - `PushOffset` 后 `PopClip` -> `PopClipTypeMismatch`，偏移保持不变。
   - 未闭合栈在 `finish` / `publish` 中报 `UnclosedStacks(1)` / `UnclosedStacks(2)`。
   - 手工构造 `DisplayList` 交给独立 `validate`，同样报告 underflow / type mismatch / unclosed。
3. `geometry validation errors and empty rectangles`
   - Fill 负宽/负高 -> `InvalidRect`；非有限坐标 -> `InvalidRect`；零宽高矩形合法（空矩形）。
   - Line 负线宽 / 非有限坐标 -> `InvalidLine`；0 线宽合法。
   - Text 字号 0、负、非有限 -> `InvalidTextSize`；Text 非法矩形 -> `InvalidRect("Text", ...)`；合法文本通过。
   - Image 非法矩形 -> `InvalidRect("Image", ...)`；合法通过。
   - PushClip 非法矩形 -> `InvalidRect("PushClip", ...)`。
   - PushOffset 非有限 deltas -> `InvalidOffset`；有限 deltas 累加溢出 -> `InvalidOffset`，且失败原子性保持旧偏移和栈深度。
4. `nested clip intersection and offset accumulation`
   - 裁剪嵌套取交：`(0,0,100,100) ∩ (50,50,100,100) = (50,50,50,50)`，再与 bounds `(0,0,80,80)` 取交得 `(50,50,30,30)`。
   - 偏移累加：`(10,20) + (5,5) = (15,25)`，逐层 Pop 精确恢复。
   - 类型交替嵌套 `PushClip / PushOffset / PushClip / PushOffset` 与逆序 Pop 成功，`stack_depth` 与 `PaintState` 正确。
   - 非相交裁剪交集得到 `(20,20,0,0)` 空矩形，`rect_is_empty` 为 true。
   - 说明：本实现将 PushClip 矩形视为显示空间矩形，直接取交；PushOffset 不改变裁剪矩形坐标空间（按契约“偏移累加、裁剪取交”字面实现）。
5. `transparent draws preserve array order`
   - 不透明、半透明（`0x80...`）、低透明度（`0x40...`）、全透明（`0x00...`）Fill/Line/Text/Image 按写入顺序原样保留在 `items`，不重排、不丢弃。
   - 相邻同色半透明 Fill 合并为同一批次且保持原始项顺序；颜色变化切分新批次。
6. `snapshot deep copy isolates source arrays`
   - `publish_snapshot` 后 `physical_equal(snapshot.commands.items, source.items) == false`，损伤数组同样为独立副本。
   - 修改/追加源 `source.items` 与 `damage.rects` 后，已发布快照长度、矩形、颜色保持不变。
   - `clone_display_list` / `clone_damage_region` 返回独立数组。
   - `finish` 复制 items：继续向 builder 追加不影响先前返回的 DisplayList。
   - `builder.publish` 深复制；发布后继续向 builder 追加、修改 `damage.rects` 不影响已发布快照。
7. `adjacent batch boundaries by clip, offset and material`
   - 18 条指令（14 绘制 + 4 栈操作）产生 12 个批次，逐个验证 `start/end/key/clip/offset` 边界：
     - 同材质相邻绘制合并；
     - PushClip 改变裁剪状态 -> 新批次；
     - Fill 颜色变化 -> 新批次；
     - PushOffset 改变偏移 -> 新批次；
     - Fill -> Line 材质/图元变化 -> 新批次；
     - Text 字号变化 -> 新批次；
     - 同 ResourceId（slot+generation）相邻 Image 合并，资源变化新批次；
     - PopOffset / PopClip 恢复状态后的绘制进入新批次。
   - `ValidationSummary` 计数（op/draw/stack/max_depth/final offset）正确。
   - `partition_batches` 与 `validate` 返回相同边界；`Batch::contains` / `op_count` 验证。
8. `stack operations terminate adjacent batches`
   - 即使零增量 PushOffset 后状态视觉相同，栈操作仍终止前一批次；同一状态被栈操作隔开的三段 Fill 形成 3 个独立批次。这是“连续指令划分”的确定性边界。

## 未测项与已知限制

- 未做真实 GPU / Direct2D 渲染验收（B05 只产生并校验 CPU 侧 `DisplayList` / `FrameSnapshot`；硬件绘制由 A03 负责）。
- 未校验 `ResourceId` 的 slot/generation 是否存在于 A05 资源池；B05 仅直通并用于批次键，生命周期/代际由 A05 负责。
- 未校验 `DamageRegion` 矩形几何（`publish_snapshot` 仅深复制）；损伤区域合法性可在后续接线层校验。
- 不支持利用 `PushOffset` 变换裁剪矩形的局部坐标语义；当前按契约字面为显示空间交集（见接线要求）。
- 未实现帧序号递增、时间戳或快照不可变性的强制封装：按契约快照发布后不可变由生产者保证；B05 通过 `finish` / `publish` / `publish_snapshot` 的数组复制保证隔离。
- 未做超大规模/性能/随机模糊测试或多线程传递测试；B05 未使用 FFI，全部为 MoonBit GC 管理的值/数组/字符串。
- 未对 `Text` 内容做空串/UTF-8 验证（内容由 A04 测量与渲染处理）。

## 资源释放说明

B05 不创建任何 OS 句柄、GPU 资源、线程或 FFI 原生内存，仅使用 MoonBit GC 管理的 `Array` / `String` / 值类型结构体。没有显式 free/destroy 接口或资源泄漏面；`DisplayList`、`FrameSnapshot`、批次数组随 GC 回收。`ResourceId` 仅为借用标识，不拥有资源；纹理/字体资源释放归 A03/A04/A05。

## 接线要求 / 待接线接口

- 生产者（UI 布局/绘制阶段）应通过 `DisplayListBuilder` 追加 `Fill/Line/Text/Image` 与 `PushClip/PopClip/PushOffset/PopOffset`，每步处理 `DrawError`；栈必须平衡后才能 `finish()` 或 `publish()`。
- 发布 `FrameSnapshot` 应使用 `builder.publish(seq, scale, damage)` 或 `publish_snapshot(...)`，确保命令与 damage 数组在发布前深复制；不要把源数组交给渲染线程。
- 渲染器（A03）应从 `FrameSnapshot.commands.items` 按数组顺序执行：遇 `PushClip` 与当前有效裁剪取交、`PopClip` 恢复；`PushOffset` 累加偏移、`PopOffset` 恢复；半透明绘制必须保持数组顺序与混合顺序，不得按颜色/透明度重排。颜色为直通 sRGB `0xAARRGGBB`，后端需转预乘 BGRA。
- 本模块的裁剪矩形按显示空间直接取交，不随偏移栈变换。若 A03/Direct2D 适配需要“PushClip 矩形经当前偏移变换”的局部语义，请在接线阶段与父会话确认并统一；当前实现遵循 CONTRACTS.md “偏移累加、裁剪取交”的字面约定。
- `partition_batches` / `validate` 可作为渲染器或统计端的可选校验/批次优化入口；批次区间只覆盖连续绘制指令，栈操作位于批次之间，消费批次时需按 `Batch.clip` / `Batch.offset_x/y` / `Batch.key` 恢复状态或同时顺序处理栈操作。
- 文本度量与字体资源由 A04 提供；B05 的 `Text` 只记录字符串、矩形、字号 DIP 与颜色，不调用 `Measure`。

## 契约阻塞

无。未修改 `contracts/types.mbt`、`CONTRACTS.md`、`TASKS.md`、`AGENTS.md` 或任何公共/其它模块文件；仅在 `modules/b05` 内实现与测试。唯一需在接线阶段对齐的是裁剪矩形与偏移栈的坐标空间约定（见上），不阻塞本任务交付。
