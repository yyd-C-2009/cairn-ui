# D02 系统集成报告

- 模块：`modules/system_services`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED（Provider 契约与模拟实现已验证；真实 Win32 剪贴板/文件对话框/拖放未实机接线）。
- 公开接口：`FileDialogRequest`、`FileDialogResult`、`DropEvent`、`trait SystemProvider`（`clipboard_get`/`clipboard_set`/`open_files`/`save_file`）、`MockSystemProvider`（结果/失败注入、操作计数、`open_handles`/`release`）、`parse_drop_payload`、`utf16_clipboard_roundtrip`。
- 模拟输入：中文 emoji 组合字符剪贴板、空文本、剪贴板拒绝；打开/保存取消、拒绝、长路径、多文件、单选截断；NUL 分隔多文件拖放与超长路径。
- 已验证：Unicode 往返一致；空文本清空；失败不修改原文本；取消不产生路径；拒绝错误透传；长路径与多文件完整保留；单选最多返回一条；句柄计数与 `release` 清零、重复释放安全；拖放空负载取消、多路径保留空格、长路径不截断。测试不触碰真实用户剪贴板/文件。
- 复现：`moon test --target native modules/system_services`、`--release`。
- 复杂度：剪贴板 O(文本长度)；路径解析 O(负载长度)。
- 资源释放：Mock 通过 `open_handles`/`release` 验证；真实实现需在 R4 保证全局内存/COM 句柄成对释放。
- 未测项/缺口：未实现 Win32 `OpenClipboard/GetClipboardData` 与 `IFileOpenDialog`/`IFileSaveDialog` COM，亦未处理真实 `WM_DROPFILES`/HDROP；未做跨进程剪贴板权限与 UAC 提权场景。
- R4 接入要求：提供 `NativeSystemProvider` 实现 trait，在 UI 线程打开剪贴板并锁定时限；文件对话框用 COM STA 并持有释放；拖放用 `DragAcceptFiles`/`HDROP` 解析后转 `DropEvent`。
