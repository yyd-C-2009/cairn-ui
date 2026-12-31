# C06 编辑器逻辑报告（R3.1.1 整改）

## R3.1.1 整改摘要（父会话）

- 输入规模与硬上限：行数/文本受存储内存限制（UTF-16 偏移 Int32）；测试包含 100,000 行自定义 `TextStore`（不构造巨大字符串），验证连续点击与键盘/光标操作不触发全文导出；行几何停靠点数量为该行合法字素边界数（含首尾）。
- 调用频率与顺序稳定性：热路径不再调用 `TextStore::text()`；所有行读经 `line_count/line_start/line_end/line_of_offset/read_line/read_range`。鼠标命中、光标矩形、视口跟随、上下移动与删除均使用合法字素边界；行范围不含 CR/LF/CRLF；点击命中同距取较早停靠点。
- 算法与数据结构：
  - 契约新增 `LineGeometry`、`r3_measure_line_geometry`、`r3_hit_line_geometry`、可选 `LineHitTester` trait，并扩展 `@c.TextStore` 行索引/范围读接口；`MockTextStore` 与 C05 `TextBuffer` 同步实现，原调用兼容。
  - `r3_measure_line_geometry` 按合法字素簇单次测量并累计 x 停靠点，首次测行 O(L)（含一次整行度量）；记录 `monotonic`。单调时命中用 lower_bound 比较相邻距离（同距取较早位置），非单调布局不假设全局单调，退化为比较全部停靠点。可选原生 `LineHitTester`（`Editor::new_with_hit_tester`）供 R4 DirectWrite 比例/连字/双向文本原生 hit test，返回偏移后仍按合法字素吸附；默认 `Editor::new` 保持兼容使用契约几何。
  - 行缓存 `Map[Int32, @c.LineGeometry]`，以行起始/结束偏移校验复用；失效条件：受影响行编辑（行数不变时仅移除受影响行，行数变化清空）、存储修订号变化、字体大小、视口宽度与 DPI（`Editor::set_layout_metrics`）；行高也缓存避免重复 `"Ag"` 度量。
  - 键盘/删除/上下移动通过 `prev_boundary`/`next_boundary`/`snap_grapheme_offset` 只读当前行文本，跨 CRLF 作为一步并落合法边界；指针命中读取缓存几何并返回合法字素偏移；`cursor_rect` 用缓存停靠点查 x，避免每次测量前缀。
- 复杂度：首次行测量 O(L)（按合法簇累计）；缓存后单调命中 O(log L)，非单调 O(#停靠点)；行定位 O(log n + 叶长)；连续点击/光标矩形缓存命中不新增测量或行读；缓存内存 O(缓存行数×行停靠点数)。
- 溢出/边界：`set_layout_metrics` 拒绝非有限/负宽度与非正 DPI；空行/末行/CRLF 中间偏移均钳制合法边界；IME 预编辑光标仍拒绝代理对切分；组合提交与回声去重、失焦清理保持。
- 反例修复：`audit flag`（🇨🇳 边界 4）、`audit click`（e+U+0301 点击 x=8 同距取较早边界 0，caret 不落入簇内 1）、`audit crlf`（a CR LF b 首行 End 得 1）全部通过。
- 计数器验证：新增计数 `CountingMeasure` 断言连续点击/光标矩形不重复全行测量；编辑其它行不失效当前行缓存；编辑受影响行/修改宽度 DPI 才重测。100k 行 `BigLineStore` 断言 `text_calls=0`、`range_calls=0`、重复点击测量数与行读数不变。
- 验证命令：`moon test --target native modules/editor`、`moon test --target native --release modules/editor`。11/11（Debug/Release）通过（原 4 + 审计回归 3 + 新增 4，含原生 `LineHitTester` 注入吸附测试）。
- 状态：SUBMITTED（R3.1.1 复核用）。R4 接入：Win32 char/keydown 与 D01 `ImeEvent` 映射到 `EditorEvent`；将 DirectWrite 原生 hit test 实现为 `LineHitTester` 并调用 `Editor::new_with_hit_tester`；工作表命令先判断 `is_composing()`；`cursor_rect` 用于候选定位；DPI/宽度变化调用 `set_layout_metrics`。

---

# C06 编辑器逻辑报告（R3）

- 模块：`modules/editor`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 公开接口：`KeyMods`、`EditorEvent`、`EditorOutcome`、`Editor`（`new`、`new_with_hit_tester`、`set_layout_metrics`、`handle_event`、`text`、`selection`、`selection_text`、`caret`、`anchor`、`is_composing`、`preedit`、`preedit_cursor`、`candidate_rect`、`cursor_rect`、`scroll_offset`、`set_viewport_height`）。
- 模拟提供方：`mocks.MockTextStore`（实现 `@c.TextStore` 行/范围接口）、`mocks.MockClipboard`、`mocks.FixedMeasure`；IME 事件来自 `@c.ImeEvent`。
- 已验证：中英 emoji 混排、组合字符整簇左右/删除、代理对不被切分、Home/End、上下移动、跨行选区复制/剪切/跨行粘贴、撤销重做、剪贴板失败不修改文本；IME Start/Update/Cancel/Commit、组合期间 Space/Enter 不编辑、提交与随后重复文本输入去重、失焦清理状态、预编辑代理对光标钳制；固定度量下的多行点击定位与光标矩形、视口跟随滚动；非法字号拒绝；R3.1.1 字素/CRLF/缓存规模与计数器测试。
- 复现：`moon test --target native modules/editor`、`--release`。
- 资源释放：引用调用方提供的存储/剪贴板/测量对象，不拥有外部资源；无原生句柄。
- 未测项：未接真实 Win32 字符/按键消息与 DirectWrite 命中（R4）；组合期间更多快捷键行为未覆盖；未实现双击选词/拖选；非单调比例字体原生 hit 仅通过 `LineHitTester` 接口约定，真实 DirectWrite 实现未接。
- R4 接入要求：将 Win32 char/keydown（避免按键与字符重复插入）和 D01 `ImeEvent` 映射到 `EditorEvent`；工作表命令（如 Ctrl+Enter/Ctrl+D）必须在外层先判断 `is_composing()` 后路由；`cursor_rect` 用于 IME 候选定位；接入 `LineHitTester` 与 `set_layout_metrics`。
