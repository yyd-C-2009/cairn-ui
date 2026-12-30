# C01 基础控件报告

- 模块：`modules/controls`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行，未启用外部工作树/DSH）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED。
- 公开接口：`ControlKind`、`ControlEvent`、`ControlAction`、`ControlProps`、`ControlStyle`、`ControlOutput`、`Control`、`Control::new`、`new_button`、`new_checkbox`、`new_slider`、`set_disabled`、`set_bounds`、`handle_event`、`draw`、`hit` 及状态读取器。
- 模拟输入：`mocks.FixedMeasure`、`mocks.mock_theme`、`ControlEvent` 指针/键盘/取消序列。
- 已验证：悬停/焦点/按下状态、点击和键盘各只发一次激活、禁用忽略输入、复选切换、滑块拖动捕获、值域钳制与步长吸附、取消恢复并释放捕获、非法配置拒绝。
- 复现：`moon test --target native modules/controls`、`moon test --target native --release modules/controls`。
- 复杂度：事件处理与绘制 O(1)（固定少量 DrawOp），无外部资源。
- 资源释放：无原生句柄；值类型即可回收。
- 未测项：真实 D2D 像素与真实 Win32 焦点/DPI 事件留待 R4 接线；未做任何实机断言。
- R4 接入要求：控件树按稳定 `Control::id` 路由输入；主题来自 `modules/theme` 或冻结快照；`draw` 输出直接并入 display list；拖动捕获需与输入分发器指针捕获同步。
