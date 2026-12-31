# D03 无障碍支持报告

- 模块：`modules/accessibility`（仅本目录）。
- 工作目录：`C:\workspace\Projects\cairnui\worktrees\r31-d03-accessibility`。
- 冻结基线：沿用本包原报告记录 `2fa23bacc398c75a440c3190b589c951e350d116`；本轮按 `docs/R3.1.md` 与 `docs/r3/D03.md` 做 R3.1 整改。
- 状态：SUBMITTED（语义树/生命周期模型 + 真实 Win32/UIA COM 服务端 + 独立 `IUIAutomation` 客户端验证；Debug/Release 原生测试均通过，待父会话复验与独立复验）。
- 本包改动文件：
  - `modules/accessibility/accessibility.mbt`：仅追加 `AccessibilityModel::snapshot` 与 `AccessibilityModel::focused_id`（原模型接口/行为与既有测试保持不变）。
  - `modules/accessibility/uia_native.mbt`（新增）：原生宿主/客户端公开 API、HRESULT/阶段错误、固定宽度 FFI。
  - `modules/accessibility/uia_stub.cpp`（新增）：真实 Win32 隐藏窗口 + UI Automation 服务端 + 独立 `IUIAutomation` 客户端原生桩。
  - `modules/accessibility/uia_native_test.mbt`（新增）：原生提供程序/客户端测试与 100 次创建/查询/销毁循环测试。
  - `modules/accessibility/moon.pkg`：增加 UTF-8 编码导入、`max_concurrent_tests = 1`、`native-stub: ["uia_stub.cpp"]`。
  - `modules/accessibility/pkg.generated.mbti`：由 `moon check` 自动更新公开接口。
  - `modules/accessibility/REPORT.md`：本报告。
  - 既有 `accessibility_test.mbt` 未改动（2 个模型测试原样保留）。

## 1. 真实原生宿主、构建与启动

- 原生宿主代码：`modules/accessibility/uia_stub.cpp`（由 `moon.pkg` 的 `native-stub` 编入 `modules/accessibility` 包，Windows SDK 10.0.26100.0；头文件 `<uiautomation.h>` / `<moonbit.h>`；链接 `uiautomationcore.lib`、`ole32.lib`、`oleaut32.lib`、`user32.lib`、`gdi32.lib`）。
- 隐藏窗口：每个宿主在独立 STA UI 线程创建 `CairnUiUiaHiddenWindow`（`CreateWindowExW`，不调用 `ShowWindow`，无可见/模态界面），窗口过程处理 `WM_GETOBJECT`：当 `lParam == UiaRootObjectId` 时通过 `UiaReturnRawElementProvider(hwnd, wParam, lParam, root)` 返回真实根 raw element provider；根 provider 的 `get_HostRawElementProvider` 通过 `UiaHostProviderFromHwnd(hwnd, ...)` 返回宿主 provider。
- 测试构建产物路径（Debug）：`_build/native/debug/test/modules/accessibility/accessibility.blackbox_test.exe`；Release：`_build/native/release/test/modules/accessibility/accessibility.blackbox_test.exe`。
- 复现命令（从仓库根目录执行）：
  - `moon test --target native modules/accessibility` → 退出码 0。
  - `moon test --target native --release modules/accessibility` → 退出码 0。
  - `moon check --target native modules/accessibility` → 退出码 0（0 error，包内 6 warnings：3 条既有 + 3 条同类 `pub struct` 私有字段提示）。
- 无额外参数、无环境变量、无管理员权限、无弹窗/剪贴板/用户文件写入；测试全部使用隐藏窗口。

## 2. 公开接口（新增，原接口保留）

原模型接口保持不变：`AriaRole`、`SemanticNode`、`AccessibilityEventKind`、`AccessibilityEvent`、`ProviderStats`、`AccessibilityModel::new/add_node/query_node/set_name/remove_node/set_focus/invoke/close/provider_create/provider_add_ref/provider_release/events/stats`。

新增：
- 模型快照接入：`AccessibilityModel::snapshot() -> Array[SemanticNode]`（深复制 arrays）、`AccessibilityModel::focused_id() -> Int32`。
- 原生提供程序宿主 `UiaNativeHost`：
  - `new(width_px : Int32, height_px : Int32) -> Result[UiaNativeHost, String]`
  - `hwnd() -> UInt64`
  - `publish(nodes : Array[SemanticNode], focused_id : Int32) -> Result[Unit, String]`
  - `publish_model(model : AccessibilityModel) -> Result[Unit, String]`
  - `close() -> Unit`（失效并销毁窗口/释放宿主根引用，保留 UI 线程泵以服务迟到调用）
  - `destroy() -> Unit`（断开 provider 树、泵出待处理 COM 释放、停止 UI 线程并释放句柄；需在释放客户端旧引用之后调用）
  - `stats() -> UiaHostStats`（UI 线程 ID、`WM_GETOBJECT` 次数/线程、迟到/删除调用、快照发布、跨线程/UI线程动作、超时/错配、事件尝试/成功/最后 HRESULT、COM create/destroy/addref/release 计数、存活 provider 对象数、property/pattern 调用数、closed、focused_id）
  - `actions() -> Array[UiaActionRecord]`（action kind/node_id/on_ui_thread/success/name）
  - 测试钩子：`test_provider_invoke(node_id)`（从调用线程直接调 provider `Invoke`，验证跨线程转交）、`test_provider_get_name(node_id)`（直接调 provider `GetPropertyValue(UIA_NamePropertyId)`，验证迟到/删除返回）、`test_set_action_delay_ms(ms)`（在 UI 动作处理器内持锁延时，验证等待方不持锁）。
- 独立 UIA 客户端 `UiaClient` / `UiaElement`：
  - `UiaClient::new() -> Result[UiaClient, String]`、`element_from_handle(hwnd : UInt64) -> Result[UiaElement, UiaError]`、`release() -> Unit`。
  - `UiaElement::name/control_type/bounding_rect/runtime_id/has_keyboard_focus/is_keyboard_focusable/is_enabled/set_focus/invoke/find_by_name(name)/release`，全部返回保留阶段与精确 HRESULT 的 `Result[..., UiaError]`（`UiaError { stage : UiaStage, hresult : Int32 }`，`is_element_not_available()` 判断 `UIA_E_ELEMENTNOTAVAILABLE`）。
- 常量：`UIA_E_ELEMENTNOTAVAILABLE = -2147220991`（0x80040201）、`UIA_E_ELEMENTNOTENABLED`、`UIA_E_NOTSUPPORTED`、`UIA_E_TIMEOUT`、`UIA_BUTTON_CONTROL_TYPE = 50000`、`UIA_WINDOW_CONTROL_TYPE = 50032`、`UIA_TEXT_CONTROL_TYPE = 50020`。
- 全局诊断：`uia_global_stats() -> UiaGlobalStats`（live host/window/provider/client element/client、COM 总 create/destroy/addref/release、总 `WM_GETOBJECT`、总超时、按 root/child/event/hook 分类的存活 provider）与 `uia_test_wait_live_zero(timeout_ms)`。

## 3. 原生提供程序与线程/生命周期实现要点

- COM 接口：`CairnUiaElement` 实现 `IRawElementProviderSimple`、`IRawElementProviderFragment`、`IRawElementProviderFragmentRoot`（仅根节点 QI 成功）及 `IInvokeProvider`（仅带 `Invoke` pattern 的节点通过 `GetPatternProvider` 提供）。`QueryInterface`/`AddRef`/`Release` 使用 `std::atomic<LONG>` 并统计 COM 计数。
- 属性/模式：`ProviderOptions_ServerSideProvider | ProviderOptions_UseComThreading`；提供 `Name`、`ControlType`（Window/Button/Text/List/ListItem/CheckBox/Slider/Group 映射 UIA control type）、`IsEnabled`、`IsKeyboardFocusable`、`HasKeyboardFocus`、`IsInvokePatternAvailable`、`IsControlElement`、`IsContentElement`、`IsOffscreen`、`ProcessId`、`AutomationId`、`ClassName`、`FrameworkId`、`ProviderDescription`、`BoundingRectangle`；Fragment 提供 `Navigate`（父子/兄弟）、`GetRuntimeId`（`{UiaAppendRuntimeId, session_id, node_id}`，稳定）、`get_BoundingRectangle`（DIP 按窗口 DPI 转屏幕像素）、`GetEmbeddedFragmentRoots`、`SetFocus`、`get_FragmentRoot`；FragmentRoot 提供 `ElementProviderFromPoint`、`GetFocus`；`get_HostRawElementProvider` 根节点调用 `UiaHostProviderFromHwnd`。
- 不可变快照：`publish` 在 C++ 构建 `std::shared_ptr<const Snapshot>`（节点表、children 由 parent/顺序重建、稳定 `root_id`、generation），UI 线程原子替换指针；provider 方法只在短互斥锁内复制共享指针后无锁读取不可变数据。快照差异（节点增删、名称变化、焦点失效）在 UI 线程调用 `UiaRaiseStructureChangedEvent` / `UiaRaiseAutomationPropertyChangedEvent` / `UiaRaiseAutomationEvent`，事件调用不持锁。
- 跨线程动作：provider 的 `SetFocus`/`Invoke` 若调用线程不是 provider UI 线程，则通过 `SendMessageTimeoutW(hwnd, custom_action, ..., 5000ms)` 把动作转交 UI 线程；等待期间不持宿主互斥锁（测试中 UI 动作处理器持锁 `Sleep(40ms)` 仍成功返回、超时 0）。动作在 UI 线程执行并记录 action log；`SetFocus`/`Invoke` 成功后在 UI 线程触发焦点/属性/Invoke 事件。`cross_thread_actions`、`ui_thread_actions`、`action_mismatches`、`action_timeouts` 精确计数。
- 关闭/迟到调用：`close()` 先将 `invalidated` 置真，再通过 UI 线程销毁隐藏窗口并释放宿主根 provider 引用，但保留 STA UI 线程继续泵消息，因此客户端持旧引用的迟到查询会进入 provider 并得到 `UIA_E_ELEMENTNOTAVAILABLE`（`late_calls` 计数增加）。`destroy()` 在 UI 线程调用 `UiaDisconnectAllProviders()`，泵出 UIA COM 代理异步释放消息直到 `live_provider_objects == 0`（有界 1s），停止线程并释放宿主句柄；测试断言释放完成后无存活对象且 COM 引用计数严格平衡（最终 `creates == destroys` 且 `creates + addrefs == release_calls`）。
- FFI 约定：所有导出符号 C ABI 固定宽度整数/不透明句柄；字符串 UTF-8 `Bytes` + 字节长度，C 侧转换 UTF-16 不保存 MoonBit GC 指针；跨线程只传固定宽度载荷；返回值/错误保留 HRESULT 与阶段；`#borrow` 用于借入字节参数。
- 独立客户端：C++ 使用真实 `CoCreateInstance(__uuidof(CUIAutomation), ...)` 获取 `IUIAutomation`，`ElementFromHandle` 拿根，`IUIAutomationTreeWalker`（RawViewWalker）按名称查找按钮，`get_CurrentName`/`get_CurrentControlType`/`get_CurrentBoundingRectangle`/`GetRuntimeId`/`get_CurrentHasKeyboardFocus`/`get_CurrentIsKeyboardFocusable`/`get_CurrentIsEnabled`/`SetFocus`/`GetCurrentPattern(UIA_InvokePatternId)->IUIAutomationInvokePattern::Invoke` 均为真实 UIA 客户端调用；每次客户端/元素释放都调用 COM `Release` 并更新全局存活计数。

## 4. 测试与断言

`uia_native_test.mbt`（总计 4 个测试：2 个既有模型测试 + 2 个原生测试）：
1. `native UIA provider and independent client: name, focus, invoke, lifetime`
   - 通过 `publish_model` 发布含 Window `Main`、Button `OK`（`Invoke`）、Text `Hint` 的模型快照与模型焦点；验证模型 `snapshot/focused_id`、宿主 `focused_id`。
   - 隐藏窗口 `ElementFromHandle` 后验证根名称 `Main`、Window control type、RawViewWalker 找到 `Hint`（Text、无焦点）与 `OK`（Button、name、enabled、focusable、初始模型焦点可见）；验证按钮 bounding rect 非空、runtime id 含稳定 node id；重复查询 runtime id 不变；重新发布快照后根 runtime id 不变（稳定 ID）。
   - `SetFocus` 后验证 `HasKeyboardFocus` 与宿主 `focused_id`；`Invoke` 后验证 provider 动作日志/计数；从非 UI 测试线程直接调 provider `Invoke`（测试钩子，UI 动作内 40ms 持锁延时）验证跨线程转交、`cross_thread_actions == 1`、`ui_thread_actions == invoke + focus`、`action_mismatches == 0`、`action_timeouts == 0`；验证 `WM_GETOBJECT` 计数 >0 且全部发生在 provider UI 线程；验证 `events_raised > 0`。
   - 持旧引用从快照删除按钮后：`button.name()` 返回精确 `UIA_E_ELEMENTNOTAVAILABLE`；`button.invoke()` 返回错误（UIA 客户端对失效 pattern 返回 `UIA_E_NOTSUPPORTED`，见限制）；直接 provider `Invoke` 返回精确 `UIA_E_ELEMENTNOTAVAILABLE`；根仍可查询 `Main` 且 runtime id 稳定。
   - `close()` 后：旧根/旧按钮 `name()` 均返回精确 `UIA_E_ELEMENTNOTAVAILABLE`；直接 provider `GetPropertyValue(Name)` 与 `Invoke` 均返回精确 `UIA_E_ELEMENTNOTAVAILABLE`；`late_calls > 0`；释放旧引用/客户端/destroy 后全局 `live_hosts/live_windows/live_provider_objects/live_client_elements/live_clients` 全为 0，全局 COM `creates == destroys` 且 `creates + addrefs == release_calls`，全局超时 0；`uia_test_wait_live_zero` 确认异步释放（settle_ms=0）。
2. `native UIA 100 create/query/destroy cycles without leaks or hangs`
   - 独立客户端每轮新建并在关闭后释放；100 轮各自创建隐藏窗口宿主、发布模型、`ElementFromHandle`、find `OK`、校验 name/control type、`SetFocus`+`HasKeyboardFocus`、`Invoke`、直接跨线程 provider `Invoke`、`close()` 后旧根查询必须得到 `UIA_E_ELEMENTNOTAVAILABLE`；每轮校验无 action timeout/mismatch、`WM_GETOBJECT` 在 UI 线程、动作计数与 UI 线程执行一致、每轮 destroy 后 live 对象全 0（有界等待异步 COM 释放）且全局超时 0。
   - 100 轮结束释放客户端后再次全局校验存活对象全 0、最终 COM 计数严格平衡、100 轮完成、200 次 invoke/100 次 focus/100 次迟到读/400 次 `WM_GETOBJECT`、600 次事件。
3. 既有模型测试：`semantic tree, properties, patterns, focus and removal events` 与 `provider refcount, foreign thread, closed window late calls` 原样保留并通过。

## 5. 实测结果与证据

工作目录：`C:\workspace\Projects\cairnui\worktrees\r31-d03-accessibility`。
- `moon check --target native modules/accessibility` → 退出码 0，0 errors，6 warnings（既有模型 1 + 既有测试 2 + 新 struct 3，均不影响编译）。
- `moon test --target native modules/accessibility` → 退出码 0，`Total tests: 4, passed: 4, failed: 0.`；连续 3 次 Debug 复跑退出码均为 0 且输出一致：
  - `UIA_NATIVE_OK creates=25 addrefs=252 releases=271 live_at_close=6 late=5 wm_getobject=6 events_raised=7 settle_ms=0`
  - `UIA_NATIVE_100_CYCLES_OK cycles=100 creates=1700 addrefs=16600 releases=17700 late=100 wm_getobject=400 invokes=200 focus=200 events=600 timeouts=0 max_settle_ms=0 final_creates=1725 final_destroys=1725 final_addrefs=16852 final_releases=18577`
    （最终引用平衡：`1725 + 16852 = 18577`；无崩溃、无超时、最终存活宿主/窗口/provider/客户端/客户端元素均为 0；每轮 destroy 后均为 0。）
- `moon test --target native --release modules/accessibility` → 退出码 0，`Total tests: 4, passed: 4, failed: 0.`，输出与 Debug 完全相同（`final_creates=1725 final_destroys=1725 final_addrefs=16852 final_releases=18577`）。
- 说明：`UIA_NATIVE_OK` 中 `live_at_close=6` 是关闭窗口后客户端仍持旧根/按钮引用及 UIA 内部缓存引用导致的真实存活对象数；随后释放旧引用并 `destroy()` 后全部归零。关闭后迟到查询确认真实 `IUIAutomation` 客户端返回精确 `UIA_E_ELEMENTNOTAVAILABLE`（窗口已销毁，STA UI 线程泵仍在服务 provider）。
- 已知 UIA 客户端特性：旧按钮被删除后调用 `IUIAutomationElement::GetCurrentPattern(UIA_InvokePatternId)`，UIA 客户端返回 `UIA_E_NOTSUPPORTED`（-2147220988）；直接 provider `IInvokeProvider::Invoke` 以及所有属性查询（`get_CurrentName`）在删除/关闭后均返回精确 `UIA_E_ELEMENTNOTAVAILABLE`。详见第 6 节未测项/限制。

## 6. 资源释放、复杂度与未测项/限制

- 资源释放：每次宿主创建 1 个隐藏 HWND + 1 个 UI 线程；`close()` 释放窗口与宿主根引用；`destroy()` 断开 provider 树、泵出 COM 代理释放、join UI 线程、释放宿主；客户端元素/客户端/结果对象均由显式 `release` 释放 COM `Release`/`CoUninitialize`。100 轮循环后全局存活对象 0，COM 创建/销毁与 AddRef/Release 严格平衡，动作超时 0。
- 复杂度：节点查找/快照发布 O(n)（树规模小；R4 可换索引）；provider 属性读取为短锁复制共享指针 + 无锁快照读取；动作跨线程一次 `SendMessageTimeout` + UI 线程短锁处理；引用计数 O(1)。
- 已实现但未独立量化验证：`IRawElementProviderFragmentRoot::ElementProviderFromPoint`（无客户端命中测试断言）、`GetFocus`、`get_HostRawElementProvider` 的调用路径、结构/属性/Focus/Invoke 事件的**客户端订阅接收**（当前仅验证 provider 侧 `UiaRaise*` 返回成功并计入 `events_raised`/`last_event_hresult`，未注册 `IUIAutomation*EventHandler` 客户端回调接收验证）。
- 未测项/限制：
  - 未由独立进程/跨权限（UAC elevated）客户端验证；当前为同进程 `IUIAutomation` 客户端调用真实 UIA 核心与 provider（但客户端与 provider 位于不同线程/STA 泵，走真实 COM/UIA 路径）。
  - 未使用 Narrator/第三方屏幕阅读器人工验收，也未做 UI 像素/可见窗口验收（按要求隐藏窗口、无弹窗）。
  - 仅实现 Invoke pattern；`Toggle`/`RangeValue` 模式仅在快照 pattern mask 中保留标记，尚未暴露 UIA Toggle/RangeValue 接口；Value/Text/List 等更完整 UIA 模式留待 R4 扩展。
  - `UiaDisconnectAllProviders()` 为进程级断开；当前测试串行（`max_concurrent_tests = 1`）且单宿主顺序运行。R4 若并存多个提供程序窗口，应改为按 provider 句柄调用 `UiaDisconnectProvider` 或维护每窗口 provider 注册表，避免互相断开（已记录为 R4 集成注意项）。
  - `WM_GETOBJECT` 仅实现 `UiaRootObjectId`；未实现 `OBJID_CLIENT`/MSAA 兼容回退。
  - DPI 取窗口 DPI 转换 bounds；未专门跑 96/144/192 DPI 多屏组合（D03 自动测试未要求）。
  - 未验证系统级 UIA 事件队列在所有无监听场景下的长期缓存行为；100 轮中通过 UI 线程 pump + `UiaDisconnectAllProviders` 已保证释放稳定（最大等待 0ms，超时 0）。

## 7. R4 接入要求

- R4 真实窗口应在窗口过程处理 `WM_GETOBJECT`（`lParam == UiaRootObjectId`）并调用 `UiaReturnRawElementProvider` 返回根 raw provider；根 provider 通过 `UiaHostProviderFromHwnd` 暴露宿主 provider。
- 语义树更新由 UI 线程（或经同步转交到 UI 线程）将 `AccessibilityModel::snapshot()` + `focused_id()` 发布为不可变快照（`publish_model` 为现成入口），节点保持稳定语义 id（runtime id 含 session + node id）；删除节点/关闭窗口先置失效再释放。
- 动作回调（Invoke/SetFocus）必须在 UI 线程执行；若调用来自其他线程，继续使用 `SendMessageTimeoutW`（不持锁等待）转交 UI 线程，R4 应用可把当前 C++ action 记录替换为对 MoonBit 应用状态的 UI 线程回调（禁止把 MoonBit GC 指针传入其他线程）。
- 关闭流程：先 `close()` 使 provider 失效并销毁窗口；待客户端释放旧引用后调用 `destroy()` 断开 provider 树并停止 UI 线程。R4 多窗口场景应把 `UiaDisconnectAllProviders` 改为按 provider 断开或集中管理 provider 引用。
- 事件：R4 可在快照差异/焦点/Invoke 处继续调用 `UiaRaiseAutomationEvent`/`UiaRaiseAutomationPropertyChangedEvent`/`UiaRaiseStructureChangedEvent`，并补充 UIA 客户端事件订阅测试及 Toggle/RangeValue 等模式。
