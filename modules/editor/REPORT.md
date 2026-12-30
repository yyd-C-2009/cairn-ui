# C06 编辑器逻辑报告

- 模块：`modules/editor`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED。
- 公开接口：`KeyMods`、`EditorEvent`、`EditorOutcome`、`Editor`（`new`、`handle_event`、`text`、`selection`、`selection_text`、`caret`、`anchor`、`is_composing`、`preedit`、`preedit_cursor`、`candidate_rect`、`cursor_rect`、`scroll_offset`、`set_viewport_height`）。
- 模拟提供方：`mocks.MockTextStore`（实现 `@c.TextStore`）、`mocks.MockClipboard`（实现 `@c.Clipboard`）、`mocks.FixedMeasure`（实现 `@c.Measure`）；IME 事件来自 `@c.ImeEvent`。
- 已验证：中英 emoji 混排、组合字符整簇左右/删除、代理对不被切分、Home/End、上下移动、跨行选区复制/剪切/跨行粘贴、撤销重做、剪贴板失败不修改文本；IME Start/Update/Cancel/Commit、组合期间 Space/Enter 不编辑、提交与随后重复文本输入去重、失焦清理状态、预编辑代理对光标钳制；固定度量下的多行点击定位与光标矩形、视口跟随滚动；非法字号拒绝。
- 复现：`moon test --target native modules/editor`、`--release`。
- 复杂度：文本操作与存储同阶；指针定位按行前缀测量 O(行字符数)；光标几何 O(行前缀)。
- 资源释放：引用调用方提供的存储/剪贴板/测量对象，不拥有外部资源；无原生句柄。
- 未测项：未接真实 Win32 字符/按键消息与 DirectWrite 命中（R4）；组合期间更多快捷键行为未覆盖；未实现双击选词/拖选。
- R4 接入要求：将 Win32 char/keydown（避免按键与字符重复插入）和 D01 `ImeEvent` 映射到 `EditorEvent`；工作表命令（如 Ctrl+Enter/Ctrl+D）必须在外层先判断 `is_composing()` 后路由，不能硬编码在编辑器；`cursor_rect` 用于 IME 候选定位。
