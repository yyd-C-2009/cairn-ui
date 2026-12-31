# D02 系统集成报告

- 模块：`modules/system_services`（仅本目录）。
- 负责人：MoonBit365（R3.1 D02 整改）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED（R3.1 D02 整改完成：真实 Win32 剪贴板/COM 文件对话框/HDROP 拖放后端、原生资源所有权与释放、原生测试 hooks 已实现并验证；默认测试不触碰用户剪贴板/文件/弹窗。真实交互式对话框 Show 与 Explorer 拖放消息需 R4 人工验收，标为未验/BLOCKED）。
- 范围：仅修改 `modules/system_services/` 下文件；未改公共契约、`mocks/`、其他模块或接线；未提交。

## 变更文件

- `modules/system_services/moon.pkg`：导入 `contracts` 与 `moonbitlang/core/encoding/utf8`；`supported_targets = "native"`；`max_concurrent_tests = 1`；声明 `native-stub: ["system_services_stub.cpp"]`。
- `modules/system_services/system_services.mbt`：保留原有 Provider 契约、类型、mock 与 `parse_drop_payload`/`utf16_clipboard_roundtrip` 接口。
- `modules/system_services/native.mbt`：新增 `NativeSystemProvider`、`NativeSystemStats` 与 `SystemProvider` 实现，所有结果句柄在包装层立即消费并配对释放。
- `modules/system_services/system_services_stub.cpp`：新增 Win32/C++ 原生宿主（`windows.h`/`objbase.h`/`shobjidl.h`/`shellapi.h`/`shlobj.h`，`#pragma comment(lib, "ole32.lib"/"shell32.lib"/"user32.lib"/"uuid.lib")`），含生产路径与仅白盒测试使用的原生测试 hooks。
- `modules/system_services/native_wbtest.mbt`：新增原生白盒测试（真实 GlobalAlloc/GlobalFree、HDROP/DragQueryFileW/DragFinish、COM 对话框对象与配置、注入取消/错误/多选/长路径、opt-in 真实剪贴板）。
- `modules/system_services/system_services_test.mbt`：保留原有 3 项 mock 测试（`moon fmt` 仅整理格式）。
- `modules/system_services/pkg.generated.mbti`：由 `moon check` 重新生成并包含新增公开接口。
- `modules/system_services/REPORT.md`：本报告。

## 公开接口

原有（保持不变）：
- `FileDialogRequest { title; filters; multiple }`、`FileDialogResult { paths; cancelled }`、`DropEvent { paths; canceled }`。
- `pub(open) trait SystemProvider`：`clipboard_get`、`clipboard_set`、`open_files`、`save_file`。
- `MockSystemProvider` 与 `parse_drop_payload`、`utf16_clipboard_roundtrip`。

新增：
- `NativeSystemProvider`（拥有不透明 C++ 上下文 `raw : UInt64`，实现 `SystemProvider`）：
  - `new() -> Result[Self, String]`、`with_owner(UInt64) -> Result[Self, String]`（owner HWND 借用校验）。
  - `set_owner_hwnd(Self, UInt64) -> Bool`（`0` 清除 owner；借用，不销毁 HWND）。
  - `is_released(Self) -> Bool`、`release(Self) -> Unit`（幂等，禁用的 provider 方法返回 `Err("native provider released")`）。
  - `stats(Self) -> NativeSystemStats`（释放后全零）。
  - `handle_drop(Self, UInt64) -> Result[DropEvent, String]`：入参为 `WM_DROPFILES` 的 `wParam`（HDROP）或等价握手；接管所有权并总是 `DragFinish`（成功/解析失败均释放，空 HDROP 参数不调用）。
  - `impl SystemProvider for NativeSystemProvider`：剪贴板 `CF_UNICODETEXT`、`IFileOpenDialog`/`IFileSaveDialog` 文件选择。
- `NativeSystemStats`：`clipboard_opens/open_failures/closes/close_failures/empties/empty_failures/sets/set_failures/set_transfers/gets/get_failures`、`global_allocs/alloc_failures/frees/transfers/owned_live`、`dialog_creates/create_failures/live/releases/configures/configure_failures/shows/cancels/errors/successes/paths`、`com_path_allocs/frees`、`shell_array_releases/shell_item_releases`、`drop_received/query_calls/finishes/successes/cancels/errors`（均为 `Int64`）。
- 错误统一为包含阶段名与 `HRESULT 0x...` 的字符串（Win32 `GetLastError` 映射为 `HRESULT_FROM_WIN32`，COM HRESULT 原样保留）；未空壳成功，失败路径仍释放资源。
- 原生测试 hooks 仅为 C 导出符号（`cairn_sys_test_*`），在 `native_wbtest.mbt` 中声明，不属于公开 MoonBit ABI，不改变 `SystemProvider` 契约，无需 `REQUEST.md`。

## 实现要点与所有权

### 剪贴板 `CF_UNICODETEXT`

- 生产路径 `clip_set_impl`：
  1. UTF-8→UTF-16（`MultiByteToWideChar(CP_UTF8)`，保留代理对），`GlobalAlloc(GMEM_MOVEABLE)` + `GlobalLock` 拷贝 + NUL 终止 + `GlobalUnlock`（检查 `GetLastError()` 语义）。
  2. `OpenClipboard(NULL)`（短暂重试）→ `EmptyClipboard` → `SetClipboardData(CF_UNICODETEXT, h)` → `CloseClipboard`。
  3. **所有权**：`SetClipboardData` 返回非空即成功移交，之后绝不 `GlobalFree(h)`；即使随后 `CloseClipboard` 失败也只报错不释放已移交句柄。`SetClipboardData` 返回空则 `GlobalFree(h)` 并 `CloseClipboard`；`OpenClipboard`/`EmptyClipboard`/`GlobalLock` 失败也 `GlobalFree(h)`（已打开时 `CloseClipboard`）。空文本按既有语义通过 `EmptyClipboard` 清空，不创建垃圾句柄。
- `clip_get_impl`：`OpenClipboard` → `IsClipboardFormatAvailable(CF_UNICODETEXT)`（不可用返回 `Ok("")`）→ `GetClipboardData`（句柄归剪贴板，不加引用、不释放）→ `GlobalLock`/`GlobalSize` 拷贝到自有 `std::wstring`（遇 NUL 截断）→ `GlobalUnlock` → `CloseClipboard`（成功/失败均关闭）→ UTF-16→UTF-8。
- 计数：`global_allocs == global_frees + global_transfers`，`global_owned_live == 0` 每次调用后成立；`clipboard_opens == clipboard_closes + clipboard_open_failures`。
- 空文本、中文/emoji/组合字符、超长文本均通过真实 `GlobalAlloc`/`GlobalLock`/`GlobalUnlock`/`GlobalFree`（测试用 provider 内置假剪贴板后端接收 `SetClipboardData` 转移的句柄，不触碰系统剪贴板）。

### 文件对话框 `IFileOpenDialog` / `IFileSaveDialog`

- 生产路径：每次调用 `CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE)`，按 `SUCCEEDED`（含 `S_FALSE`）配对 `CoUninitialize`；`RPC_E_CHANGED_MODE` 等失败保留阶段 `COM initialize` 与 HRESULT，不泄漏 COM 对象。
- `CoCreateInstance(CLSID_FileOpenDialog/CLSID_FileSaveDialog, ..., IID_IFileOpenDialog/IFileSaveDialog)` 创建真实 COM 对象；`SetTitle`、`COMDLG_FILTERSPEC` 解析（`描述|模式1;模式2`，NUL 分隔多组）、`SetFileTypes` + `SetFileTypeIndex(1)`、`GetOptions`/`SetOptions`（`FOS_FORCEFILESYSTEM`、`FOS_PATHMUSTEXIST`、打开 `FOS_FILEMUSTEXIST`，按 `multiple` 设/清 `FOS_ALLOWMULTISELECT`，保存 `FOS_OVERWRITEPROMPT`）、保存 `SetFileName`。
- `Show(owner_hwnd)`：`HRESULT_FROM_WIN32(ERROR_CANCELLED)` 映射为 `Ok(FileDialogResult{cancelled:true, paths:[]})`；其他失败 HRESULT 映射为 `Err` 且保留 `dialog show` 阶段与 HRESULT（拒绝/访问拒绝不再与取消混淆）。
- 结果提取：打开用 `IFileOpenDialog::GetResults` 得 `IShellItemArray`，逐项 `GetItemAt`（AddRef）→ `GetDisplayName(SIGDN_FILESYSPATH)`（`CoTaskMemAlloc`）→ UTF-16→UTF-8 → `CoTaskMemFree` → `Release` 每项 → `Release` 数组；保存用 `IFileDialog::GetResult` 单项 + `CoTaskMemFree` + `Release`。单选框提取后截断为第一项；空结果报错不返回假成功。所有失败路径都释放已取得的 COM 接口与路径内存（`com_path_allocs == com_path_frees`、`dialog_live == 0`、`dialog_creates == dialog_releases`）。
- 测试 hooks：默认测试不弹窗，使用**真实** COM `IFileOpenDialog`/`IFileSaveDialog` 对象完成创建/配置/选项/过滤索引/释放，并注入 `Show` 的取消/错误/成功 HRESULT；成功结果通过实现了真实 `IShellItem`/`IShellItemArray` vtable 的测试替身返回（内部用真实 `CoTaskMemAlloc`，让生产提取路径实际执行 `GetDisplayName`/`CoTaskMemFree`/`AddRef`/`Release`），不访问用户文件。`configure_probe` 在真实 COM 对象上回查 `GetOptions` 位与 `GetFileTypeIndex` 验证配置生效。

### 拖放 `HDROP` / `WM_DROPFILES`

- `handle_drop(hdrop)` 按真实 HDROP 处理：`DragQueryFileW(h, 0xFFFFFFFF, ...)` 取数量，逐项 `DragQueryFileW` 取长度与 UTF-16 路径（保持 shell 顺序，支持中文/空格/超长路径，不截断），转 UTF-8 生成 `DropEvent`。
- **释放**：只要 `hdrop != 0`，无论解析成功或失败都恰好调用一次 `DragFinish(hdrop)`；`hdrop == 0` 返回带 `drop invalid handle` 阶段/HRESULT 的错误且不调用 `DragFinish`。空文件列表 HDROP 映射 `DropEvent{canceled:true, paths:[]}`。
- 测试 hooks 用 `GlobalAlloc` 构造真实 `DROPFILES`（`fWide=TRUE`）+ UTF-16 双 NUL 列表的 HDROP，经生产 `DragQueryFileW`/`DragFinish` 解析释放；`drop_created - drop_finishes == 0`，`result_live == 0`。
- `WM_DROPFILES` 的窗口接线（`DragAcceptFiles` 与 WndProc 中把 `wParam` 传入 `handle_drop`）留给 R4；消息层真实拖拽未自动化。

### 资源计数与释放验证

所有结果句柄由 C++ 结果对象承载（`ok/cancelled/stage/hresult/text/paths`），由 MoonBit 包装层在同一调用内读取后 `cairn_sys_result_release` 释放；白盒测试断言 `STAT_RESULT_LIVE == 0`。每次操作后测试断言：

- `global_owned_live == 0` 且 `global_allocs == global_frees + global_transfers`（成功转移的句柄计为 transfer，测试 fake 剪贴板释放计入独立 `fake_clip_live_handles`/`fake_clip_releases`，证明未重复 `GlobalFree`）。
- `clipboard_opens == clipboard_closes + clipboard_open_failures`；`clipboard_set_transfers` 仅在 `SetClipboardData` 成功后递增。
- `dialog_live == 0`、`dialog_creates == dialog_releases`、`com_path_allocs == com_path_frees`；测试替身 `fake_item_live/fake_array_live == 0`。
- `drop_created - drop_finishes == 0`、`result_live == 0`。
- 测试覆盖失败注入：打开/清空/设置/关闭/读取剪贴板失败、非法 HDROP、COM Show 取消与访问拒绝/E_FAIL、单选框截断、多选长路径。
- 复杂度：剪贴板 O(文本字节数)（分配+拷贝+两次编码转换）；HDROP O(路径字节数+文件数)；对话框 O(过滤串长度+结果路径数)+系统 UI。

### Opt-in 隔离真实剪贴板测试

- 测试 `"real clipboard isolated opt-in is skipped unless explicitly enabled"` 默认只打印 `REAL_CLIPBOARD_SKIPPED`，不调用任何真实剪贴板 API。
- 显式设置环境变量 `CAIRN_SYSTEM_SERVICES_REAL_CLIPBOARD=1` 才执行：
  - 快照当前剪贴板所有格式；遇到非 HGLOBAL/GDI/调色板/增强图元/owner-display/private 等无法安全复制的格式时**直接放弃且不修改剪贴板**。
  - 对可快照格式复制字节，随后调用生产 `clipboard_set`/`clipboard_get`（Unicode 文本往返 + 空文本清空往返），最后**无论成功失败**都以原始格式顺序重建 HGLOBAL 并 `EmptyClipboard`+`SetClipboardData` 恢复；恢复失败如实报错。
  - 只支持 HGLOBAL 内存格式的字节级恢复；不保留原剪贴板 owner、延迟渲染或序列号；仅在显式隔离会话使用。
- 本机显式运行结果（Debug 与 Release 各一次）：`REAL_CLIPBOARD_RESULT: ok=1 detail=[prior_formats=6 restored=6 roundtrips=2] snapshot_formats=6 restored_formats=6 roundtrips=2`，退出码 0，8/8 通过；运行后 `global_owned_live=0`、`result_live=0`，原有 6 个剪贴板格式已恢复。

## 验证命令与真实结果

工作目录：`C:/workspace/Projects/cairnui/worktrees/r31-d02-system`（MoonBit `moon 0.1.20261218`，MSVC 14.44.35207，Windows SDK 10.0.26100.0）。

1. `moon fmt --check modules/system_services`：退出码 **0**（`Finished. moon: ran 5 tasks, now up to date`）。
2. `moon check --target native`：退出码 **0**（`Finished. moon: ran 37 tasks, now up to date (339 warnings, 0 errors)`；警告为全仓既有风格提示）。
3. `moon test --target native modules/system_services`：退出码 **0**，`Total tests: 8, passed: 8, failed: 0.`；输出 `REAL_CLIPBOARD_SKIPPED: set CAIRN_SYSTEM_SERVICES_REAL_CLIPBOARD=1 in an isolated session to run snapshot/restore roundtrip`。3 项原有 mock 测试 + 5 项原生白盒测试。
4. `moon test --target native --release modules/system_services`：退出码 **0**，`Total tests: 8, passed: 8, failed: 0.`（同上跳过真实剪贴板）。
5. `CAIRN_SYSTEM_SERVICES_REAL_CLIPBOARD=1 moon test --target native modules/system_services`（通过 `@shell.Cmd(..., env=...)` 显式隔离启动）：退出码 **0**，`Total tests: 8, passed: 8, failed: 0.`，输出 `REAL_CLIPBOARD_RESULT: ok=1 detail=[prior_formats=6 restored=6 roundtrips=2] snapshot_formats=6 restored_formats=6 roundtrips=2`。
6. 同上 `--release` + 显式环境变量：退出码 **0**，8/8，同样 `prior_formats=6 restored=6 roundtrips=2`。

默认测试边界：`system_services_test.mbt` 只使用 `MockSystemProvider`；`native_wbtest.mbt` 只使用测试 fake 剪贴板后端、注入 Show/结果的真实 COM 对话框对象、内存 HDROP 与 COM 接口替身；不显示窗口/对话框，不读写用户文件，不触碰系统剪贴板（除非显式设置上述环境变量）。

## 未测项 / BLOCKED / 限制

- **BLOCKED（需要交互式桌面/UI）**：真实 `IFileOpenDialog`/`IFileSaveDialog::Show` 的可见窗口、人工选择文件、人工取消、覆盖确认与真实 `IShellItemArray`/`IShellItem` 结果路径未自动化验证（默认测试禁止弹窗）。已用真实 COM 对象验证创建/配置/选项/过滤索引/释放，并用 COM 接口替身与注入 HRESULT 验证取消、访问拒绝/错误、多选、单选截断、长路径、路径释放与全部错误/成功流；R4 仍需人工复测可见对话框。
- **未测（交互式拖放）**：Explorer 真实拖拽、`DragAcceptFiles`/`WM_DROPFILES` 消息派发未实机验证；真实 HDROP 内存格式的 `DragQueryFileW` 顺序解析与 `DragFinish` 释放已用构造的真实 HDROP 验证。
- **未测**：真实剪贴板 `GlobalLock`/`GlobalUnlock` 失败注入、跨进程剪贴板占用竞争、延迟渲染剪贴板；失败路径通过 fake 后端注入覆盖。
- Opt-in 真实剪贴板快照仅支持 HGLOBAL 内存格式；遇到 GDI/owner-display/private 等格式拒绝修改；不保留 owner/延迟渲染/序列号。未显式设置环境变量时从不触碰系统剪贴板。
- 不写入任何用户文件（按设计）；无真实文件写入路径需要验证。
- 仅 Windows 原生目标（`supported_targets = "native"`），无其他平台实现；无 GC finalizer，`NativeSystemProvider` 必须显式 `release()`（幂等），所有临时结果句柄由包装层即时释放。
- 真实对话框 `SetFileTypes` 前 `SetFileTypeIndex(1)` 确保过滤索引处于 1；真实对话框返回路径在 Windows 长路径/别名（`\\?\`、快捷方式）形式上的归一化不在本包处理，R4 按原样使用。

## R4 接入要求

- 在 UI 主线程创建 `NativeSystemProvider::new()`（或 `with_owner(win32_window.hwnd())`），以 `&SystemProvider` 注入编辑器/菜单；`owner_hwnd` 仅借用，provider 不销毁窗口。关闭时先完成所有调用再 `release()`；不要把 provider 的 `raw` 跨线程传递。
- 剪贴板：编辑器复制/粘贴调用 `clipboard_set`/`clipboard_get`。空字符串清除剪贴板；`Err` 显示明确阶段/HRESULT，不静默成功。服务层已完成 GlobalFree/CloseClipboard 配对，业务层不得再调用 Win32 剪贴板释放 API。
- 文件对话框：在 UI/STA 线程调用 `open_files(req)`/`save_file(suggested)`；`Ok{cancelled:true}` 按用户取消处理，`Err` 按错误处理（不得混用）。过滤器格式为 `"描述|*.ext;*.ext2"` 的字符串数组；单选框返回至多一条。
- 拖放：窗口创建后按需 `DragAcceptFiles(hwnd, TRUE)`；WndProc 处理 `WM_DROPFILES` 时把 `wParam` 转为 `UInt64` 传入 `provider.handle_drop(wparam)`，该调用已接管并 `DragFinish`，窗口回调不得再次 `DragRelease`/`GlobalFree`；将 `DropEvent.paths` 送入文件打开流程，`canceled` 时不执行打开。
- `NativeSystemProvider::stats()` 可用于 R4 退出诊断：检查 `global_owned_live == 0`、`dialog_live == 0`、`com_path_allocs == com_path_frees`；`release()` 后计数清零。
- 真实交互对话框/Explorer 拖放/中文输入法仍需按 `docs/R3.1.md` 人工验收一次；默认自动化保持 headless。
