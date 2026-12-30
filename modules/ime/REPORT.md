# D01 Windows 输入法报告

- 模块：`modules/ime`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED（后端桥接策略与状态机已测；真实 TSF 事件接收/候选窗未实机验证）。
- 公开接口：`ImeBackend`、`ImeAction`、`ImeOutcome`、`ImeBridge`（`new`、`handle`、`focus`、`blur`、`key_consumed`、`candidate_px` 及状态读取器）、`select_backend`。
- 模拟输入：TSF/IMM32 可用性组合、Start/Update/Commit/Cancel 事件序列、失焦、代理对预编辑光标、双提交、96/192 DPI 候选矩形。
- 已验证：TSF 优先与 IMM32 回退选择；未聚焦忽略输入；预编辑/取消；组合期 Enter/Space 等按键被消费；代理对光标钳制到合法边界；提交去重（重复提交不重复插入，新组合重置）；失焦清理预编辑/候选；候选矩形按 DIP→物理像素换算且 192 DPI 线性放大。
- 复现：`moon test --target native modules/ime`、`--release`。
- 复杂度：O(1) 事件处理 + 候选坐标 O(1)。
- 资源释放：纯值类型，无原生句柄。
- 未测项/缺口：未实现真实 TSF `ITfThreadMgr`/`ITfDocumentMgr`/`ITfContext` 事件接收与 IMM32 `ImmGetContext` 消息转换；未在独立宿主实机验证中文候选框位置；未创建 TSF COM 键事件请求；真实输入法留待 R4 人工验收。
- R4 接入要求：在 UI 线程注册 TSF 文本服务（或回退 IMM32）并将通知转换为 `@c.ImeEvent` 送入 `ImeBridge`，再转交 C06 `EditorEvent::Ime`；候选框坐标用 `candidate_px(window_dpi)`；切记不要让 Win32 字符消息与 IME 提交重复插入。
