# D01 Windows 输入法 R3.1 整改报告

- 模块：`modules/ime`（仅本目录；含 `modules/ime/host` 可运行宿主）。
- 负责人：MoonBit365 子会话（r31-d01-ime 整改槽）。
- 基线：R3 冻结 `2fa23bacc398c75a440c3190b589c951e350d116`，按 `docs/R3.1.md` D01 段整改。
- 状态：SUBMITTED（纯状态机与 Win32 原生宿主已完成，Debug/Release 自动化测试全部通过；真实 TSF TIP 文本服务组合与真人中文输入法验收标 BLOCKED/待人工，见“未测项”）。
- 本包未修改 `contracts/`、`mocks/`、`runtime/`、`examples/desktop` 或任何其他模块；未操作 Git 索引。

## 1. 整改内容概要

1. **独立 Win32 窗口 + TSF / IMM32 双路径**：新增 `ime_stub.cpp` 原生宿主。每个宿主独立创建 Win32 窗口（单测用隐藏窗口，绝不弹框或调用 `SetFocus` 抢焦点），实际探测/初始化 TSF 或 IMM32 回退，并在 `actual_path` 与统计中记录真实路径：
   - TSF：动态加载 `msctf.dll` 的 `TF_CreateThreadMgr`，真实创建 `ITfThreadMgr`、`Activate`、`ITfDocumentMgr`、`ITfContext`（`CreateContext`/`Push`），通过 `ITfSource::AdviseSink` 注册 `ITfThreadMgrEventSink` 并记录 HRESULT；销毁时 `UnadviseSink`、`Pop`、Release、`Deactivate`、`CoUninitialize`。
   - IMM32 回退：真实 `ImmGetContext`/`ImmReleaseContext` 配对（每次返回值检查并计数），消息由窗口过程处理 `WM_IME_STARTCOMPOSITION`、`WM_IME_COMPOSITION`、`WM_IME_ENDCOMPOSITION`、`WM_IME_SETCONTEXT`、`WM_IME_NOTIFY`、`WM_IME_CHAR`、`WM_CHAR`、`WM_KEYDOWN`、`WM_SETFOCUS`、`WM_KILLFOCUS`、`WM_DESTROY`、`WM_DPICHANGED`。
   - 支持 `auto`（优先 TSF，失败清理后回退 IMM32 并记录失败 HRESULT）、强制 `Tsf`、强制 `Imm32` 三种模式；强制 TSF 失败时返回明确 stage + code，不静默降级。
2. **同一组合只有一个提交来源**：`ImeBridge` 增加 `composition_seq`、`ImeSource`（`Tsf`/`Imm32`/`Char`）。同一组合序号下重复提交（即使来自另一来源）被抑制并计入 `duplicate_commits`，跨来源时另计 `source_conflicts`；新组合 Start/Update 递增序号。
3. **按组合序号、来源和紧随字符合并去重，同时保留连续两次合法相同输入**：
   - `ImeBridge::handle_from(source, space, ev)` 记录最近提交 `(seq, source, text)` 与紧随字符回显状态 `(seq, source, text, matched_utf16)`。
   - 紧随的 `WM_CHAR`/`WM_IME_CHAR`（支持多 code unit、代理对、完整前缀+额外后缀）匹配提交文本时被抑制；不匹配则正常交付；新 Start/失焦/取消/销毁清除回显暂存。
   - 新组合序号下相同文字再次提交、或没有待去重回显时的连续相同字符输入都完整保留，不误删合法重复文字。
4. **失焦、取消、销毁清空暂存**：桥与原生宿主两侧都清除 preedit、光标、候选矩形/坐标空间、提交记录、回显暂存、代理对半态和 test payload；失焦释放 HIMC，销毁释放 HIMC/TSF COM 对象/窗口并排队 Destroy 事件。
5. **候选框坐标**：DIP 只转换一次。`ImeCoordSpace::Client`/`Screen` 显式区分；原生侧客户区用一次 `dpi/96` 转换后 `ClientToScreen` 加屏幕原点像素（不二次缩放），屏幕区 DIP 直接一次缩放且不加原点，反算客户区只做像素平移。IMM32 应用分别使用 `CFS_POINT`（客户区）与 `CFS_CANDIDATEPOS`（屏幕区），`ImmSetCompositionWindow`/`ImmSetCandidateWindow` 返回值全部核对并计数。
6. **可运行中文输入窗口**：新增 `modules/ime/host` 可执行宿主，默认可见窗口走 IMM32（真实系统输入法兼容路径），支持 `--tsf`、`--auto`、`--imm32` 与隐藏自检 `--selftest`；窗口用 GDI 显示已提交文本、预编辑文本和候选框边框，并随光标位置调用 `set_candidate_window_dpi` 设置候选位置。

## 2. 公开接口（保留原 R3 API 并扩展）

保留下来的原接口（签名不变）：
- `ImeBackend { Tsf, Imm32, None }`、`select_backend(tsf_available, imm32_available, prefer_tsf)`
- `ImeAction { None, Preedit, Commit(String), Cancel }`、`ImeOutcome { action, consumed, candidate_px }`
- `ImeBridge::new/backend/is_composing/preedit/preedit_cursor/commit_count/duplicate_commits/focus/blur/candidate_px/key_consumed/handle`

新增纯状态机接口（`modules/ime/ime.mbt`）：
- `ImeSource { Tsf, Imm32, Char }`、`ImeCoordSpace { Client, Screen }`
- `ImeBridge::new_with_dpi(backend, dpi)`、`set_dpi`、`dpi`、`is_destroyed`、`destroy`
- `ImeBridge::composition_seq`、`source_conflicts`、`suppressed_chars`、`char_commit_count`、`awaiting_char_echo`、`pending_echo_source`、`last_commit_source`
- `ImeBridge::set_candidate(rect_dip, space)`、`candidate_dip`、`candidate_space`、`candidate_px_for(space, dpi)`
- `ImeBridge::handle_from(source, space, ev)`、`handle_key(code)`、`handle_char(text)`、`handle_char_code(code_utf16)`
- 语义修正：`ImeOutcome.candidate_px` 现在按桥 DPI（默认 96，`new_with_dpi`/`set_dpi` 可配）从规范 DIP **只转换一次** 为像素，旧实现在 96 DPI 数值相同但实质是未转换 DIP；`candidate_px(dpi)` 仍对每个 dpi 从同一份 DIP 一次转换，`candidate_px_for` 只在坐标空间匹配时返回。

新增原生宿主接口（`modules/ime/ime_native.mbt`）：
- `ImeHostStage`、`ImeHostError { stage, code }`（保留阶段与 Win32 错误/HRESULT）、`ImeHostStage::name/is_tsf_unavailable`
- `ImeWindowEventKind`、`ImeWindowEvent { kind, source, space, text, cursor_utf16, code, candidate, outcome }`
- `ImeHostStats`（路径、DPI、窗口尺寸、窗口过程计数、IMM/TSF HRESULT 与返回值计数、HIMC/TSF 释放、候选转换结果、虚拟屏幕/显示器数等）
- `ImeLiveCounters`（hosts/windows/HIMC/TSF tm/dm/ctx/sink/COM 初始化全局存活计数 + `all_zero`）
- `ImeWindowHost`：
  - 创建：`open_hidden`、`open_hidden_auto`、`open_hidden_forced`、`open_visible_auto`、`open_visible_forced`
  - 查询：`hwnd`、`actual_path`、`dpi`、`stats`、`bridge_dpi`、状态/计数委托（`preedit`、`commit_count`、`duplicate_commits`、`source_conflicts`、`suppressed_chars`、`char_commit_count`、`composition_seq`、`candidate_px`、`candidate_px_for` 等）
  - 操作：`set_candidate(rect, space, dpi_override)`、`set_candidate_window_dpi`、`set_display`、`pump`、`wait_for_message`、`poll_event`、`poll_events`、`destroy_window`、`close`
  - 确定性模拟（仅隐藏窗口/自有窗口，发送真实 `WM_IME_*`/`WM_CHAR`/`WM_KEYDOWN`/`WM_SETFOCUS` 消息）：`test_focus/test_blur/test_start/test_update/test_commit/test_cancel/test_char_code/test_key/test_move_window/test_dpi_change`
- `ime_live_counters()`

## 3. 原生宿主路径、构建与命令

- 原生 stub：`modules/ime/ime_stub.cpp`（`moon.pkg` 的 `options("native-stub": ["ime_stub.cpp"])`，`max_concurrent_tests = 1`）。
- 使用 Windows SDK 头文件 `windows.h`/`imm.h`/`msctf.h`，`#pragma comment(lib, "user32.lib"/"gdi32.lib"/"imm32.lib"/"ole32.lib")`；`msctf.dll` 动态加载 `TF_CreateThreadMgr`（SDK 目录无 `msctf.lib`，故不静态链接）。
- 句柄均为固定宽度 `UInt64` 不透明指针（magic 校验）；字符串入参为借入 UTF-8 `Bytes + len`，事件文本由 C 侧 `moonbit_make_bytes` 返回；未跨线程，未把 MoonBit GC 指针存入原生内存。
- 可运行中文输入窗口入口：`modules/ime/host/main.mbt`（包 `yyd-C-2009/cairn-ui/modules/ime/host`）。

复现命令与实测退出码（本 worktree 实际运行）：
```powershell
moon test --target native modules/ime
# exit 0: Total tests: 10, passed: 10, failed: 0.

moon test --target native --release modules/ime
# exit 0: Total tests: 10, passed: 10, failed: 0.

moon run --target native modules/ime/host -- --selftest
# exit 0:
# HOST SELFTEST path=Imm32 dpi=192
# HOST SELFTEST PASS path=Imm32 commits=3 tsf_released=false

moon run --target native modules/ime/host -- --selftest --tsf
# exit 0:
# HOST SELFTEST path=Tsf dpi=192
# HOST SELFTEST PASS path=Tsf commits=3 tsf_released=true

moon run --target native --release modules/ime/host -- --selftest
# exit 0: HOST SELFTEST PASS path=Imm32 commits=3 tsf_released=false
moon run --target native --release modules/ime/host -- --selftest --tsf
# exit 0: HOST SELFTEST PASS path=Tsf commits=3 tsf_released=true
```
人工中文输入窗口启动命令（可见窗口；普通单测不会调用该入口）：
```powershell
moon run --target native --release modules/ime/host -- --imm32
# 或 --auto / --tsf；关闭窗口后进程 exit 0。
```
参数：`--imm32`（默认，真实系统 IME 兼容路径）、`--tsf`（强制 TSF）、`--auto`（优先 TSF，失败回退 IMM32）、`--selftest`（隐藏窗口自检，成功 0 失败 1）。失败路径：创建/TSF 强制失败打印 `HOST OPEN FAILED: <stage> failed (code <code>)` 并 exit 1；自检断言失败打印 `HOST SELFTEST FAIL: ...` 并 exit 1。

## 4. 模拟输入、断言与覆盖

纯状态机测试（`ime_r31_test.mbt`，另保留原 `ime_test.mbt` 2 项）：
1. **commit dedupe**：同组合序号跨来源重复提交被抑制并计入 `source_conflicts`；紧随字符回显被抑制（含多 code unit、完整前缀+额外后缀）；不匹配字符交付；新 Start 清除回显；两次不同组合提交相同“文字”都保留；两次相同字符输入都保留。
2. **代理对**：preedit 光标落在代理对中间被钳制到合法 UTF-16 边界；超界/负光标钳制；提交 `😀中文`；`handle_char_code` 高/低代理重组成 `😀` 匹配回显，再输入同一对仍交付。
3. **失焦/取消/销毁**：preedit、组合状态、候选、提交记录、回显暂存全部清空；销毁后所有输入被忽略；组合期 Enter(13)/Space(32) 被消费，普通键不消费，提交/取消后不再消费。
4. **候选坐标**：96/144/192 DPI 下 client `(10,20,32,18)` → `(10,20,32,18)/(15,30,48,27)/(20,40,64,36)`；screen 空间独立存储，`candidate_px_for(space)` 不串空间；断言 192 DPI 不是二次转换的 `(40,80,128,72)`；`ImeOutcome.candidate_px` 也只转换一次；提交清空候选。
5. **handle 返回/空提交**：未聚焦返回显式忽略；无 Start 的 Update 开启新组合序号；空提交回退当前预编辑；同组合重复提交计数。

原生宿主测试（`ime_native_test.mbt`，全部隐藏窗口 + `SendMessageW` 模拟 `WM_IME_*`）：
1. 探针：自动路径实际记录 `Tsf`（`TF_CreateThreadMgr`/`Activate`/`CreateDocumentMgr`/`CreateContext`/`AdviseSink` 全部 HRESULT 0），强制 IMM32 记录 `Imm32`，强制 TSF 记录 `Tsf`；关闭后 live counters 全 0。
2. 独立窗口分别跑 TSF 与 IMM32 回退（`auto`、`forced_imm32`、`forced_tsf` 三个独立宿主）：Start/Update/Commit/Cancel/Char/Key/Focus/Blur/Destroy 全链路；重复提交同组合被抑制；紧随 `WM_CHAR`/`WM_IME_CHAR` 回显被抑制、重复相同字符保留；两次相同文字组合都保留；代理对预编辑光标钳制与提交；代理对 `WM_CHAR` 高/低单元重组去重与再次输入保留；组合期 Enter/Space 消费、提交后不消费；取消/失焦/销毁后原生统计与桥两侧暂存清空；每次 `ImmGetContext`/`ImmReleaseContext`、`ImmSetCandidateWindow`/`ImmSetCompositionWindow` 返回值核对（fail=0），销毁时 HIMC、TSF 对象、sink、COM 全部释放，live counters 全 0。
3. 候选 DPI/跨屏/句柄：隐藏窗口移到虚拟桌面负坐标（`origin=(-307,-182)`）与远端正坐标（`origin=(3333,2258)`）；96/144/192 DPI 下 client DIP 只转换一次，screen=origin+client_px（不二次缩放，例如 192 DPI client x=20 而非 40）；screen 空间候选 `(300,200,20,16)` 在 192 DPI → `(600,400,40,32)`，apply_space=2（`CFS_CANDIDATEPOS`），client 仅平移；`WM_DPICHANGED` 96/144/192 更新窗口 DPI 后 `dpi_override=0` 转换正确；`candidate_px(dpi)` 与原生转换一致；NaN 候选返回 `InvalidArgument` 且不触发 IMM 失败计数；关闭后 `hwnd=0`，`stats/set_candidate/destroy_window` 返回 `InvalidHandle`；资源计数全 0。

## 5. 实测证据（本机 Windows 11 / MSVC 14.44 / moon 0.1.20261218）

- 系统实际 DPI：`system_dpi=192`、`host_dpi=192`（本会话实测；任务上下文写的 96 未在本机复现，但 96/144/192 通过显式 DPI 覆盖和 `WM_DPICHANGED` 均已测）。虚拟桌面 `3120x2080`，`monitors=1`。
- 路径记录实测：
  - `D01_IME_PATH auto=Tsf tsf_create_hr=0 tsf_activate_hr=0 tsf_docmgr_hr=0 tsf_context_hr=0 tsf_advise_ok=true tsf_context_created=true`
  - `D01_IME_PATH forced_imm32=Imm32`
  - `D01_IME_PATH forced_tsf=Tsf tsf_create_hr=0 tsf_activate_hr=0 tsf_docmgr_hr=0 tsf_context_hr=0 tsf_context_created=true`
  - 流程摘要（auto/TSF、forced_imm32、forced_tsf 三宿主一致）：`commits=4 chars=4 dups=1 suppressed=3 imm_get_ok=2 imm_rel_ok=2 tsf_released=true`（IMM32 宿主 `tsf_released=false`，因未尝试 TSF）。
- 候选转换实测：
  - `dpi=96 client=(10,20,32,18) screen=(-297,-162,32,18) origin=(-307,-182) scale=1`
  - `dpi=144 client=(15,30,48,27) screen=(-292,-152,48,27) scale=1.5`
  - `dpi=192 client=(20,40,64,36) screen=(-287,-142,64,36) scale=2`
  - screen 空间：`D01_IME_SCREEN_CAND dpi=192 client=(907,582,40,32) screen=(600,400,40,32) origin=(-307,-182) apply_space=2`
  - 跨屏远端：`D01_IME_CROSSSCREEN origin=(3333,2258) client=(15,30,48,27) screen=(3348,2288,48,27) monitors=1`
- 资源释放实测：所有测试结束均断言 `live hosts=0 windows=0 himc=0 tsf_tm=0 tsf_dm=0 tsf_ctx=0 tsf_sink=0 com=0`；`ImmGetContext`/`ImmReleaseContext` 成功数平衡、fail=0；`ImmSetCandidateWindow`/`ImmSetCompositionWindow` 成功计数递增、fail=0；TSF 对象在销毁窗口时释放并 `tsf_released=true`；宿主释放后句柄包装清零并拒绝后续调用。
- 测试退出码与输出：`moon test --target native modules/ime` → exit 0，`Total tests: 10, passed: 10, failed: 0.`；`--release` 同样 exit 0，10/10。宿主自检 Debug/Release 两种路径均 exit 0（见上）。
- 注意：`pkg.generated.mbti` 由 `moon check/test` 自动更新，未手工编辑；请父会话复核接口差异。

## 6. 复杂度与线程/资源

- 事件处理 O(1)；字符回显去重 O(提交文本 UTF-16 长度)，且仅匹配紧随序列；候选坐标 O(1)，DIP→像素每空间一次；原生事件队列固定 256，满时计数 `queue_dropped` 不覆盖已排事件。
- 线程：所有窗口/TSF/IMM 对象仅在创建线程（UI/测试线程）访问，不跨线程传 GC 指针；`msctf.dll` 在宿主销毁时 `FreeLibrary`；`CoInitializeEx`/`CoUninitialize` 配对（自动回退时也清理部分 TSF 对象）。
- 释放配对：`cairn_ime_host_create`/`cairn_ime_host_release`（MoonBit `ImeWindowHost::close` 幂等置 0）；`ImmGetContext`/`ImmReleaseContext`；TSF `CreateDocumentMgr`/`Release`、`CreateContext`/`Release`、`AdviseSink`/`UnadviseSink`、sink/`ITfSource` 引用计数；`DestroyWindow` 一次（重复销毁返回 `InvalidHandle`）。

## 7. 未测项 / BLOCKED 与限制（不冒充实机）

1. **真实 TSF TIP 组合事件（BLOCKED/未实现）**：TSF 线程管理器、文档管理器、上下文与 `ITfThreadMgrEventSink` 已真实创建（HRESULT 0），但未实现完整 `ITfTextStoreACP`/`ITfContext` 文本存储与真实 TIP 编辑会话，因此真实 TSF 输入法的组合/候选通知未接入；原生 TSF 路径的自动化验证使用模拟 `WM_IME_*` 消息驱动同一窗口过程。须在 R4/后续补齐文本存储后实测。
2. **真人中文输入法验收（待人工）**：自动测试只发送模拟 `WM_IME_*`/`WM_CHAR` 消息，未由真人输入法实际输入中文、空格/回车确认和观察系统候选框视觉位置；`modules/ime/host` 可见窗口与 `--imm32` 启动路径已交付，等待集中人工验收（建议中文输入法连续两次输入同一词，分别用空格与回车确认，检查候选框跟随、切窗取消和跨屏位置）。
3. **物理多显示器跨屏（环境不可用）**：本会话 `GetSystemMetrics(SM_CMONITORS)=1`，无第二物理显示器；已用隐藏窗口在虚拟桌面负坐标与超出虚拟桌面正坐标验证 `ClientToScreen` + 单次缩放数学，但未在真实多显示器/不同 DPI 显示器间拖动实测。
4. **真实系统 IME 候选窗口外观/输入法差异**：IMM32 `ImmSetCandidateWindow`/`ImmSetCompositionWindow` 返回值已核对成功，但系统候选窗是否按预期绘制由具体输入法实现决定，未逐个输入法验证。
5. 任务上下文提及 DPI 96，本机实测系统/窗口 DPI 为 192；测试以 96/144/192 显式覆盖，记录真实值为 192。

## 8. R4 接入点

1. 在 UI 线程创建 `ImeWindowHost`（建议 `open_visible_forced(..., Imm32)` 作为真实输入法兼容路径；TSF 待文本存储补齐后切换），把 `poll_event`/`poll_events` 返回的 `ImeWindowEvent` 送入 C06 编辑器提交/预编辑逻辑；`outcome.action` 中 `Preedit`/`Commit`/`Cancel` 对应事务，绝不再把 `WM_CHAR` 重复插入（`ImeBridge` 已按组合序号/来源/紧随字符序列去重，同时保留合法重复文字）。
2. 组合期按键消费使用 `ev.outcome.consumed` / `key_consumed`，禁止把组合期 Enter/Space 当编辑器命令。
3. 光标矩形变化时调用 `host.set_candidate_window_dpi(rect_dip, Client)`（DIP 只转换一次；跨屏使用 `Client` + 原生 `ClientToScreen` 或直接传 `Screen` 空间）；候选像素核对用 `host.candidate_px(dpi)` / `candidate_px_for(space, dpi)`。
4. 失焦/取消/销毁沿用当前清理路径：`WM_KILLFOCUS`、`WM_IME_ENDCOMPOSITION`、`WM_DESTROY` 已清空桥与原生暂存；窗口关闭时必须调用 `ImeWindowHost::close()` 释放 HWND/HIMC/TSF COM 并确认 `ime_live_counters().all_zero()`。
5. TSF 真实接入需要补充 `ITfTextStoreACP`/`ITfInputProcessorProfile` 与编辑会话回调，把 TSF 通知转换为 `ImeEvent` 仍走本包 `ImeBridge::handle_from(Tsf, ...)`；在此之前真实 TSF 组合能力保持 BLOCKED，不能以模拟测试宣称已实机验证。
