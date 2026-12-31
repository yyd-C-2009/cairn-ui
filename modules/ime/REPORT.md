# D01 Windows 输入法：R3.1 整改 + R3.1.1 复核整改报告 + R3.1.2 最小整改

## R3.1.2 最小整改（基线 138cb94）

- 测试资源隔离：`ime_r311_diag_test.mbt` 与 `ime_native_test.mbt` 中所有成功创建的宿主均在创建后立即 `defer close()`（含 `r31n_run_flow` 内宿主与 `Ok(tsf/h)` 分支），异常 `fail`/raise 也会释放；`ime_r311_diag_test.mbt` 各测试改为记录各自进入时 live counter 基线并要求退出时与基线相等（`r311_expect_live_same`），不再假设前一个测试成功或全局绝对零；`ime_native_test.mbt` 使用 `r31n_live_equal(before, after)` 同理。
- 禁止创建后再禁用私有上下文：`cairn_ime_host_create` 新增 `allow_private` 参数（创建前固定 `himc_private_allowed`），MoonBit 新增 `ImeWindowHost::open_hidden_forced_with_private_policy(...)`；原 `open_hidden_*`/`open_visible_*` 默认 `allow_private=true` 保持兼容。`no context and private creation refused` 测试改用该入口，在创建窗口前禁用私有上下文并先断言 `himc_private_allowed == false`，因此整个生命周期 `himc_private_attempts == 0` 的断言成立，不再在创建窗口后调用 `set_private_context_allowed(false)`。
- 不假设 `ImmCreateContext` 返回 NULL 时 `GetLastError` 非零：删除原“create_error/last_error 必须非零”断言；私有上下文失败分支保留原始 `attempts/create_err/last_err/reget_ok/created_count/owns_private/associated` 打印并标 `D01_IME_BLOCKED`（环境不可用），只对宿主不变量失败报 `HOST ERROR`（允许分支未尝试、失败后仍 created/owned/associated、资源泄漏），注入未生效/阶段不符等报测试错误；候选失败只断言 `ImmContext` 阶段，不要求错误码非零。`no-context` 注入测试明确断言 `himc_borrow_injected >= 1` 并打印原始 `borrow_err/last_imm_err`。
- 目标测试单独复跑（Debug，`--filter` 精确名称，每次 `Total tests: 1, passed: 1`，exit 0）：`ime_r311_diag_test.mbt` 基线 290、440、583、735、976、1105 行对应的 `HIMC borrow lifecycle`、`private HIMC created once`、`no context and private creation refused`、`captured IMM structures`、`TSF activation...`、`mid-creation failure...` 六条。
- 传递复杂度审查：`r3_measure_line_geometry` 已改预计算边界+单遍字符扫描+复用 StringBuilder 增量簇（见 contracts 报告/契约文档）；本轮 D01 生产代码只新增创建参数与策略入口 O(1)，无新增循环/切片/缓存/递归；测试 `defer close` 为 O(1)，live counter 比较为常数 8 字段；`open_hidden_forced_with_private_policy` 调用 `open_host_impl` 一次，无隐式复制展开。
- 完整复验：Debug/Release 全量测试、`moon check/build`、`scripts/check-r3.ps1 -Package ALL` 结果见 `docs/R3.md` R3.1.2 段。

---

- 模块：`modules/ime`（仅本目录；含 `modules/ime/host` 可运行宿主）。
- 负责人：MoonBit365 子会话（r311-ime 整改槽，worktree `.r311-workers/ime`）。
- 基线：`311dbbed9810ded7f39b6b87a80a1ee00eb6da1a`（worktree HEAD，未改动 Git 索引，未提交）。
- 本轮任务：`docs/R3.1.1.md` D01 段（第 42–59 行）五条要求，叠加 `docs/R3.1.md` D01 段。
- 状态：SUBMITTED（创建线程诊断、对照窗口探测、HIMC 借用/私有上下文生命周期、客户区物理像素 IMM 结构、分路径报告均实现并由测试断言；真实 TIP 文本链路与真人输入法验收仍为 BLOCKED，见第 8 节）。
- 变更文件（仅 `modules/ime/`）：`ime_stub.cpp`、`ime_native.mbt`、`host/main.mbt`、`pkg.generated.mbti`（由 `moon check/test` 自动更新）、新增 `ime_r311_diag_test.mbt`、本报告。未改动 `contracts/`、`mocks/`、`runtime/`、`examples/` 或其他模块。

## 1. R3.1.1 现场与本机复现情况（先记录，不掩饰）

R3.1.1 任务书描述的现象是：原版 8/10，失败在 `ime_native_test.mbt` 764、850；192 DPI 下三个 `--selftest` 均在候选框失败；隔离探针 `ImmGetContext` 与 `ImmCreateContext` 均返回空。

**本 worktree / 本会话实测与任务书描述不一致，必须先如实记录**：

- 改动前的基线（`moon test --target native modules/ime`）：`Total tests: 10, passed: 10, failed: 0.`，`imm_get_ok=1 imm_get_fail=0 himc_held=true`，`D01_IME_PATH auto=Tsf`。即 764/850 两条测试在本会话**未复现失败**，`ImmGetContext` 正常返回 HIMC。
- 改动前的宿主自检：`--selftest --imm32`、`--selftest --auto`、`--selftest --tsf` 三个均 exit 0（`path=Imm32` / `Tsf` / `Tsf`），未出现“候选框失败”。
- 因此本轮**不能把失败归因于错误码 0/6**，也不能声称复现了无上下文环境；按要求把 R3.1.1 的五条要求全部落实为**可诊断**的结构，并用注入故障（仅跳过借用步骤，不伪造句柄）在真实 `ImmCreateContext`/`ImmAssociateContext`/`ImmGetContext`/`ImmDestroyContext` 上验证私有上下文分支（见第 3、4 节）。

## 2. 创建线程诊断（第 1 条）

新增 `ImeHostDiagnostics`（`ImeWindowHost::diagnostics()`，FFI `cairn_ime_host_diagnostics`），全部在创建线程、窗口创建后、任何后端动作之前记录，**判定一律基于 API 返回值/句柄/BOOL，`GetLastError` 仅作为随行记录**：

- 身份与线程：`hwnd_value`（另 `host.hwnd()` 为 64 位）、`window_thread_id`（`GetWindowThreadProcessId`）、`calling_thread_id`（`GetCurrentThreadId`）、`same_thread`、`is_window`/`hwnd_is_window`（`IsWindow`）、`class_name_ok`（`GetClassNameW` 与 `CairnImeHostWindow` 逐字符比较）、`class_registered`（`RegisterClassExW` 返回值，只有 `ERROR_CLASS_ALREADY_EXISTS` 视为已注册）、实际后端 `actual_path`。
- 初始化顺序：`init_order_mask` 位图（1 DPI 感知 → 2 类注册 → 4 窗口创建 → 8 诊断采集 → 16 对照窗口探测 → 32 路径选定 → 64 取得并释放输入上下文），测试断言 `== 127`。
- 输入区域设置：`user_lcid`、`system_lcid`、`user_uilang`、`keyboard_layout`（HKL 低 32 位）、`layout_langid`、`layout_primary_lang`、`imm_is_ime`（`ImmIsIME`）+ `imm_is_ime_error`、`default_ime_wnd`（`ImmGetDefaultIMEWnd` 的值与 `IsWindow` 结果）+ `default_ime_wnd_error`。
- 是否交互桌面：`winsta_visible`/`desktop_visible`（`GetUserObjectInformationW(UOI_FLAGS)` 的 `WSF_VISIBLE`，失败记 -1）、`input_desktop_ok`（`OpenInputDesktop` 句柄是否非空，用后 `CloseDesktop`）、`session_id`（`ProcessIdToSessionId`，失败记 -1）、`remote_session`（`SM_REMOTESESSION`），并派生 `ImeHostDiagnostics::interactive_desktop()`；只记事实，不假设。
- 每个 API 返回值与错误码：`ImmGetContext`（`imm_get_ok`/`imm_get_fail`/`imm_get_last_error`）、`ImmReleaseContext`（`imm_release_ok`/`imm_release_fail`/`imm_release_last_error`）、`ImmCreateContext`（`himc_private_ok`/`himc_private_attempts`/`himc_private_create_error`）、`ImmAssociateContext`（`himc_associate_calls`/`himc_associate_ok`/`himc_associate_prev_nonnull`）、验证重取（`himc_reget_ok`/`himc_reget_matched`）、`ImmSetCompositionWindow`（`comp_form_ret` + `imm_set_composition_last_error`）、`ImmSetCandidateWindow`（`cand_form_ret` + `imm_set_candidate_last_error`）、TSF（`tsf_create_hr`/`tsf_activate_hr`/`tsf_docmgr_hr`/`tsf_context_hr`/`tsf_advise_ok`）、窗口创建（沿用 `ImeHostError{stage, code}`）。
- 本机会话实测（`D01_IME_DIAG`，与 `moon test` 输出同源）：
  - `hwnd=1049626 is_window=true window_thread=32832 calling_thread=32832 same_thread=true class_ok=true class_registered=true dpi_awareness=1 path=Imm32`
  - `desktop_visible=0 winsta_visible=1 input_desktop=true session=1 remote=false user_lcid=1033 system_lcid=1033 uilang=2052 hkl=134481924 langid=2052 primary_lang=4 imm_is_ime=true imm_is_ime_err=0 default_ime_wnd=5112478 default_ime_wnd_is_window=true default_ime_wnd_err=0`
  - `D01_IME_DESKTOP interactive_desktop=true winsta_visible=1 desktop_flags=0 input_desktop_ok=true session=1`（注：`WSF_VISIBLE` 对桌面句柄本身返回 0，对窗口站返回 1；交互性结论以窗口站可见 + `OpenInputDesktop` 成功 + 会话号为准，全部留痕）

### 同线程最小对照窗口

`CairnImeControlWindow`（独立窗口类、`DefWindowProc` 窗口过程、64×48 隐藏窗口、同线程创建并立即销毁）分别在**宿主创建时**与**独立调用 `ime_probe_control_window()`** 时探测默认 HIMC，结果记为 `ImeControlProbe`（`created/create_error/is_window/same_thread/himc_nonnull/himc_error/release_ok/private_attempted/private_ok/private_error/destroyed`）：

- 本机实测：`D01_IME_CONTROL created=true create_error=0 is_window=true same_thread=true himc_nonnull=true himc_error=0 release_ok=true private_attempted=false private_ok=false private_error=0 destroyed=true`
- 规则写进断言：**对照窗口能拿到默认 HIMC 而宿主拿不到即测试失败**（“对照可用而宿主失败必须修代码”）；宿主内部那次对照探测同样参与该断言。
- 激活 TSF 前后的默认 HIMC 探测：`D01_IME_TSF_PROBE before_tsf_himc=true after_tsf_himc=true changed_by_tsf=false before_err=0 after_err=0`（分别记录 `host_himc_before_tsf`、`host_himc_after_tsf`、`host_himc_after_tsf_probed`、`host_himc_changed_by_tsf` 及各自错误码与 `ImmReleaseContext` 配对结果）。

## 3. HIMC 获取策略与生命周期（第 2 条）

`cairn_ime_acquire_himc` / `cairn_ime_release_himc` / `cairn_ime_release_himc_ownership`：

1. **先借用**：`ImmGetContext`，成功后每次释放都配对 `ImmReleaseContext`（`imm_get_ok == imm_release_ok`、失败计数为 0 被断言）。候选框应用在上下文未持有时借用后立即归还（`owned_himc`）。
2. **再无默认上下文且允许时创建私有上下文**（独立宿主 `himc_private_allowed=1`）：`ImmCreateContext` → `ImmAssociateContext(hwnd, priv)`（保存返回的原关联，`himc_associate_prev_nonnull` 记录其是否为空，NULL 是合法“原本没有”）→ **重新 `ImmGetContext` 验证**（`himc_reget_ok`、`himc_reget_matched`）；验证失败立即恢复原关联并 `ImmDestroyContext`，不留下半成品状态。`ImmAssociateContext` 的返回值与 `GetLastError` 均不作为唯一判据。
3. **禁止重入重复创建**：`himc_create_in_progress` 重入闸门（在 IMM 调用内部被泵出的消息再次请求获取时记 `himc_reentrant_blocked` 并直接失败，不新建）；`himc_private_associated` / `himc_private_created_count > 0` 使私有上下文至多创建一次；已关联后再次获取走真实 `ImmGetContext`（此时返回自己的上下文，`himc_source` 仍记 `private`）。
4. **销毁顺序**：`WM_DESTROY` / `cairn_ime_host_release` 调用 `cairn_ime_release_himc_ownership` → 先 `ImmReleaseContext` 释放借用句柄 → `ImmAssociateContext(hwnd, prev)` 恢复原关联并**用 `ImmGetContext` 复核**（原关联为空时要求复核也为空，记录 `himc_restore_ok`）→ 仅销毁自有上下文 `ImmDestroyContext`（`himc_private_destroy_calls/ok`）。
5. 失焦：`WM_KILLFOCUS` 只释放当前持有句柄（关联保持，便于重新聚焦复用），不销毁私有上下文。

本机实测两种配置：

- 借用路径（真实会话）：`himc borrow=1/1 borrow_err=0 private=0/0 created=0 source=borrowed acquire_calls=1 last_acquire_ok=true`；`ImmGet/Release` 全程平衡（`imm_get_ok=3 imm_rel_ok=3`）。
- 私有上下文路径（注入“借用不可用”，真实 IMM 调用）：`himc borrow=1/2 borrow_injected=1 borrow_err=6 private=1/1 created=1 associate=1/1 prev_nonnull=true reget_ok=true reget_matched=true reentrant_blocked=0 source=private private_allowed=true held=true owns_private=true associated=true`；销毁后 `restore=true/1`、`destroy=1/1`、`live himc=0`。循环 3 轮 focus/blur/start/update/cancel/候选应用后 `created` 仍为 1、`associate_calls` 仍为 1。
- 无上下文且禁止私有（注入）：`himc borrow=1/2 borrow_injected=1 borrow_err=6 private=0/0`，`set_candidate` 返回 `Err{stage: ImmContext, code: 6}`，`imm_set_candidate_fail == 0`、`imm_set_candidate_ok == 0`（不会在没有上下文时假称成功），资源计数归零。
- 相关测试：`ime r311 diag: HIMC borrow lifecycle, blur, repeated close`、`ime r311 diag: private HIMC created once, restored and destroyed`、`ime r311 diag: no context and private creation refused fails honestly`。

## 4. 候选/组合坐标统一与“实际传入结构”捕获（第 3 条）

`cairn_ime_apply_candidate` 改为**一个坐标系**：客户区物理像素。

- DIP → 物理像素只转换一次（`dpi = dpi_override > 0 ? dpi_override : 窗口 DPI`）。
- `Client` 输入：`client = dip*scale`、`screen = ClientToScreen 原点 + client`（不再二次缩放）。
- `Screen` 输入：`screen = dip*scale`、`client = screen - 原点`（纯像素平移、不缩放）。
- 组合窗：**恒为 `CFS_POINT`**，`ptCurrentPos = (round(client.x), round(client.y))`。删除了旧代码 `else { comp_form.dwStyle = CFS_CANDIDATEPOS; ... screen ... }` 的混用分支。
- 候选窗：**恒为 `CFS_CANDIDATEPOS`**，`dwIndex=0`，`ptCurrentPos = (round(client.x), round(client.y))`。旧代码把 `screen_x/screen_y` 传给候选窗的行为已删除。
- 捕获真正传给 API 的结构（不再只存自算矩形）：`comp_form_called/comp_form_style/comp_form_x/comp_form_y/comp_form_ret`、`cand_form_called/cand_form_style/cand_form_x/cand_form_y/cand_form_index/cand_form_ret`。
- 测试断言直接读这些捕获值：`comp_form_style == CFS_POINT(2)`、`cand_form_style == CFS_CANDIDATEPOS(64)`、两者坐标都等于期望的**客户区物理像素**，且**不等于屏幕坐标**（窗口原点非零时才断言，避免误判）。

本机实测（窗口原点 `(514,461)`，矩形 DIP `(10,20,32,18)`）：

```
D01_IME_FORM client dpi=96  comp(style=2,x=10,y=20) cand(style=64,x=10,y=20)
D01_IME_FORM client dpi=144 comp(style=2,x=15,y=30) cand(style=64,x=15,y=30)
D01_IME_FORM client dpi=192 comp(style=2,x=20,y=40) cand(style=64,x=20,y=40)
D01_IME_FORM screen dpi=96  comp_style=2 cand_style=64 comp=(10,20) cand=(10,20)
D01_IME_FORM screen dpi=144 comp_style=2 cand_style=64 comp=(15,30) cand=(15,30)
D01_IME_FORM screen dpi=192 comp_style=2 cand_style=64 comp=(20,40) cand=(20,40)
```

覆盖：非零原点；负虚拟桌面坐标（窗口移到 `(vx-320, vy-240)`，此时屏幕坐标为负而捕获的客户区坐标仍为正，192 DPI 仍为 20/40）；96/144/192 DPI 且 192 断言为 20/40 而非二次缩放的 40/80；**移动窗口前后客户区捕获值不变而屏幕矩形随窗口改变**（直接证明结构里不再是屏幕值）；Screen 空间输入先换算到客户区像素再使用同一结构。

**已知风险（必须在人工验收中确认）**：Win32 文档把 `CANDIDATEFORM` 的 `CFS_CANDIDATEPOS` 描述为屏幕坐标，而 R3.1.1 第 3 条明确要求统一到客户区物理像素并写死 `CFS_POINT`/`CFS_CANDIDATEPOS` 分工。本轮按任务书实现（两结构都传客户区物理像素，屏幕矩形另存在 `candidate_screen_px` 供诊断）。若真人验收发现某输入法候选框出现在屏幕原点附近，只需把候选窗的 `ptCurrentPos` 换成 `candidate_screen_*`（一处），坐标换算与测试结构不受影响。

## 5. 分路径报告：TSF 激活 / 文本存储与组合事件 / 候选定位 / IMM32 回退（第 4 条）

分字段记录，不再用一个“TSF 成功”掩盖缺口：

| 报告项 | 字段 | 本机实测 |
|---|---|---|
| TSF 是否尝试/激活 | `tsf_attempted`、`tsf_activated`、`tsf_*_hr` | `true/true`，HRESULT 全 0 |
| TSF 文本存储 | `tsf_text_store_available` | `false`（未实现 `ITfTextStoreACP`/TIP 编辑会话，如实为 false） |
| TSF 组合事件 | `tsf_composition_events` | `0` |
| TSF 候选定位 | `tsf_candidate_positioning` | `false` |
| IMM32 回退 | `imm32_fallback_used`、`auto_select_reason` | `true`、`2`（TSF 已激活但不可完成组合） |
| 实际后端 | `actual_path` / `host.actual_path()` / `bridge.backend()` | `Imm32` |

行为变化（都是要求内的诚实化）：

- **自动模式只选能完成组合的路径**：`auto` + `prefer_tsf` 会真实探测 TSF（保留全部 HRESULT/前后 HIMC 探测记录），因缺少文本链路而清理 TSF 对象并选 IMM32，`auto_select_reason=2`；`auto` + 不偏好 TSF 则完全不碰 TSF（`auto_select_reason=1`）。两条路径都由测试跑通 Start→Update→Commit，并断言提交来源为 `Imm32`。
- **强制 TSF 明确返回不支持**：`open_*_forced(..., Tsf)` 在 TSF 激活成功后返回 `Err{stage: TsfTextStore, code: -2147467263 (E_NOTIMPL)}`，`ImeHostStage::name()` 为 `TSF text store/composition (unsupported)`，`ImeHostError::is_tsf_unavailable()` 为 true（旧测试 `ime_native_test.mbt:764` 的既有断言因此仍成立），不再借 IMM32 的 `WM_IME_*` 消息冒充 TSF。`ime_tsf_text_store_unsupported_code()` 供调用方比对。
- 保留原 `ImeBridge` 的合法连续同词与回声去重语义：`ime_r31_test.mbt` / `ime_test.mbt` 未改动，`ime_native_test.mbt` 的旧断言（含“合法连续同词保留”“紧随 `WM_CHAR`/`WM_IME_CHAR` 回声抑制”“再次输入相同字符保留”“代理对重组去重”）均原样通过。

## 6. 命令与实测退出码（本 worktree 实际运行）

```powershell
moon test --target native modules/ime
# exit 0: Total tests: 17, passed: 17, failed: 0.   (原 10 项 + 新增 7 项)

moon test --target native --release modules/ime
# exit 0: Total tests: 17, passed: 17, failed: 0.

moon check --target native modules/ime
# exit 0 (0 errors)

moon run --target native --release modules/ime/host -- --selftest --imm32
# exit 0: HOST SELFTEST path=Imm32 dpi=192 ; HOST SELFTEST PASS path=Imm32 commits=3 tsf_released=false

moon run --target native --release modules/ime/host -- --selftest --auto
# exit 0: HOST SELFTEST path=Imm32 ... PASS path=Imm32 commits=3 tsf_released=true

moon run --target native --release modules/ime/host -- --selftest --tsf
# exit 1: HOST OPEN FAILED: forced TSF is unsupported in this build
#         (TSF text store/composition (unsupported) failed (code -2147467263)):
#         a real TSF text pipeline (ITfTextStoreACP/TIP composition) is required;
#         use --auto or --imm32 for a path that can complete composition

moon run --target native --release modules/ime/host -- --selftest
# exit 0: HOST SELFTEST path=Imm32 ... PASS path=Imm32 commits=3 tsf_released=false

moon fmt --check modules/ime
# exit 0 (本包格式干净；`moon fmt` 全仓会改动本基线 68 个其他包文件，已用 git restore 还原，未纳入本次改动)
```

`moon run --target native --release modules/ime/host -- --imm32`（可见窗口、交互式，需人手关闭窗口）本轮**未跑到退出**：它是阻塞式消息循环，本自动化会话无法在不留残余 GUI 进程的前提下关闭窗口，故不声称其退出码。该入口的打开/候选/提交/失焦/销毁路径由 `--selftest --imm32`（同代码路径、隐藏窗口）与单元测试覆盖；可见窗口的“启动横幅 + 诊断行”已加入 `run_visible_host`，待人工验收时一并确认。

新增 7 条测试（`modules/ime/ime_r311_diag_test.mbt`）：

1. `ime r311 diag: creation-thread identity, locale, desktop, control probe`（身份/线程/类/初始化顺序/区域设置/桌面/对照窗口/TSF 前后 HIMC 探测/分路径报告，并断言“对照可用则宿主必须可用”）。
2. `ime r311 diag: HIMC borrow lifecycle, blur, repeated close`（借用配对、失焦释放、重聚焦复用、销毁恢复/销毁一次、重复 destroy/close 幂等）。
3. `ime r311 diag: private HIMC created once, restored and destroyed`（注入借用失败 → 真实私有上下文创建/关联/复核/循环不重复创建/销毁恢复，不可用时保留原始错误并标 BLOCKED）。
4. `ime r311 diag: no context and private creation refused fails honestly`（无上下文时 `set_candidate` 返回 `ImmContext` 错误、不发生假成功、不泄漏）。
5. `ime r311 diag: captured IMM structures are client physical pixels`（捕获结构的样式与坐标、非零原点、负坐标副屏、96/144/192 DPI、移动窗口、Screen 输入换算、事件 DIP 透传）。
6. `ime r311 diag: TSF activation, text store, events, candidate, fallback reported separately`（auto 两分支 + 强制 TSF 不支持 + auto 路径可完成组合）。
7. `ime r311 diag: mid-creation failure and invalid arguments leave no leaks`（非法后端/尺寸在原生前后拒绝；强制 TSF 在窗口与 TSF 对象已创建后失败，重复两次均无泄漏）。

## 7. 复杂度与线程/资源

- 事件处理 O(1)；字符回显去重 O(提交文本 UTF-16 长度) 且仅匹配紧随序列；候选坐标 O(1)，DIP→像素每空间一次；原生队列固定 256（满则计数 `queue_dropped`）。
- 诊断采集是创建时一次性 O(1) 组调用（含一次对照窗口创建/销毁），不在热路径；`diagnostics()` 复制 104 个 int。
- 线程：窗口/TSF/IMM 对象仅在创建线程访问；不跨线程传 GC 指针；`msctf.dll` 在销毁时 `FreeLibrary`；`CoInitializeEx`/`CoUninitialize` 配对。
- 释放配对：`cairn_ime_host_create`/`release`；`ImmGetContext`/`ImmReleaseContext`；`ImmCreateContext`/`ImmAssociateContext(prev)`/`ImmDestroyContext`（仅自有）；TSF `CreateDocumentMgr`/`CreateContext`/`AdviseSink` 全部成对；`DestroyWindow` 一次（重复返回 `InvalidHandle`）。R3.1.2 起测试各自记录进入基线并要求退出时与基线相等（不依赖前一个测试成功），宿主 `defer close()` 覆盖异常退出；host selftest 仍断言 `all_zero()`。

## 8. 未测项 / BLOCKED 与限制（不冒充实机）

1. **真实 TSF TIP 文本链路（BLOCKED，且现在会显式报不支持）**：未实现 `ITfTextStoreACP` / `ITfContext` 编辑会话与 TIP 组合回调，因此 TSF 路径无法接收真实组合文本、组合事件或做候选定位。本轮把它拆成独立字段并让强制 TSF 明确失败（`TsfTextStore` / `E_NOTIMPL`），自动模式选 IMM32。
2. **真人中文输入法验收（待人工）**：自动化只发模拟 `WM_IME_*`/`WM_CHAR`；需要交互桌面中文输入法下验证：连续两次输入同一词（空格与回车分别确认）、候选框跟随与位置（尤其第 4 节记录的 `CFS_CANDIDATEPOS` 坐标系风险）、切窗取消、跨屏位置；并跑 `--imm32` 可见窗口确认退出码。
3. **无上下文环境（本会话未能复现，保留原证据链）**：任务书描述的 `ImmGetContext`/`ImmCreateContext` 均返回空在本 worktree 会话中无法复现（借用一直成功）。因此“失败环境”的验证依赖**注入故障**（`set_inject_borrow_unavailable`，仅跳过借用步骤、不改系统设置、不伪造句柄），以真实 `ImmCreateContext`/`ImmAssociateContext` 覆盖私有上下文分支；真实无上下文环境如再次出现，宿主会记录 `himc_borrow_last_error` / `himc_private_create_error` 并让 `set_candidate` 返回 `ImmContext` 错误，测试会打印 `D01_IME_BLOCKED ...` 原始证据。
4. **物理多显示器跨屏（环境不可用）**：`GetSystemMetrics(SM_CMONITORS)=1`，仅用负坐标与超出虚拟桌面的正坐标验证数学，未在真实第二显示器上拖动。
5. **系统 IME 实际候选窗绘制**：`ImmSetCandidateWindow`/`ImmSetCompositionWindow` 返回值已核对（`fail=0`），外观与位置由具体输入法决定。

## 9. R4 接入点

1. 在 UI 线程创建 `ImeWindowHost`：默认 `open_visible_forced(..., Imm32)`（可完成组合的路径）；需要 TSF 时先在 R4 补齐 `ITfTextStoreACP` 后再放开自动模式条件。
2. 启动时调用 `host.diagnostics()`，把 `to_string()` 写入诊断日志（含 HWND、线程、区域设置、桌面、默认 HIMC 探测、对照窗口、分路径报告与捕获结构），它是判定“为什么不能输入”的第一手证据。
3. `poll_event`/`poll_events` 的 `ImeWindowEvent` 送入 C06：`outcome.action` 的 `Preedit`/`Commit`/`Cancel` 对应事务，组合期按键消费用 `outcome.consumed`/`key_consumed`，不要再次插入 `WM_CHAR`（去重语义已在 `ImeBridge` 与测试中固定）。
4. 光标矩形变化调用 `host.set_candidate_window_dpi(rect_dip, Client)`；跨屏直接用 `Client` + 原生 `ClientToScreen` 或传 `Screen` 空间；核对用 `host.candidate_px(dpi)` / `candidate_px_for(space, dpi)`；单测断言捕获得 `comp_form_style/cand_form_style/cand_form_x/y`。
5. 关闭流程：`host.destroy_window()`（触发恢复原 HIMC 关联、销毁自有上下文、释放 TSF 对象）→ `host.close()`（幂等）→ 测试比较进入/退出 live counter 基线相等（host selftest 用 `all_zero()`）。
6. 若后续接入 TSF：把 TSF 回调转换为 `ImeEvent` 仍走 `ImeBridge::handle_from(Tsf, ...)`；只有当 `tsf_text_store_available` 为 true 且真实组合链路可端到端提交时，才允许把 `auto` 的 TSF 分支改为可选，并把强制 TSF 的错误映射去掉。
