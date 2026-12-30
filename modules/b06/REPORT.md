# B06 动画（modules/b06）报告

## 1. 范围与文件

只写入 `modules/b06/`，未修改 `contracts/`、`mocks/`、其他 `modules/`、根目录配置或 `AGENTS.md`。

- `modules/b06/animation.mbt`：实现（新增）
- `modules/b06/animation_test.mbt`：独立测试（新增，15 个测试）
- `modules/b06/moon.pkg`：未改（本模块不依赖 `contracts` 或其他未完成模块，无需导入）
- `modules/b06/pkg.generated.mbti`：由 `moon` 在 check/test 时自动重新生成，未手工编辑
- `modules/b06/REPORT.md`：本报告（新增）

实现语言：MoonBit native，仅使用标准库（`Double`、`Int64`、`Array`、`Map` 等），无 FFI、无真实系统时钟、无第三方库。单线程模型，不跨线程传递 MoonBit GC 指针。

## 2. 公开接口

### 缓动 `Easing`

`pub(all) enum Easing { Linear; EaseIn; EaseOut; EaseInOut; CubicIn; CubicOut; CubicInOut; Custom((Double) -> Double) }`

- `Easing::eval(Self, Double) -> Double`：输入夹到 `[0, 1]`；内置曲线端点精确为 0/1。
- 独立函数：`ease_linear`、`ease_in_quad`、`ease_out_quad`、`ease_in_out_quad`、`ease_in_cubic`、`ease_out_cubic`、`ease_in_out_cubic`。
- `EaseIn/EaseOut/EaseInOut` 使用二次缓动，`Cubic*` 使用三次缓动；`Custom` 接收夹紧后的归一化进度。

### 时钟

- `pub(open) trait MicrosecondClock { fn now_us(Self) -> Int64 }`
- `pub struct ManualClock`（可注入、可控推进、不读真实系统时钟）
  - `ManualClock::new(start_us : Int64) -> Self`
  - `ManualClock::now(Self) -> Int64`
  - `ManualClock::advance(Self, Int64) -> Int64`：负增量忽略并计入回退尝试
  - `ManualClock::set(Self, Int64) -> Int64`：回退值被夹到当前时间并计入回退尝试
  - `ManualClock::rollback_attempts(Self) -> Int`
  - `impl MicrosecondClock for ManualClock`
- 任意时钟实现可通过 `Timeline::sample(now_us)` 直接注入微秒时间戳，或调用 `Timeline::sample_with_clock(clock)`。

### 时间轴 `Timeline`

- `Timeline::new() -> Self`
- 轨道创建（`start_us` 为绝对微秒起始时间，`end_us = start_us + duration_us`；负时长夹为 0）：
  - `Timeline::add_track(start_us, duration_us, from, to, easing, on_complete?) -> TrackId`
  - `Timeline::add_track_with_callback(..., on_complete) -> TrackId`
  - `Timeline::add_track_now(now_us, delay_us, duration_us, from, to, easing, on_complete?) -> TrackId`（负 delay 夹为 0）
- 采样：`Timeline::sample(Self, Int64) -> FrameUpdate`
  - `FrameUpdate { seq, now_us, samples : Array[TrackSample], completed : Array[TrackId], needs_more : Bool, callback_invocations : Int }`
  - `TrackSample { id, phase : TrackPhase, progress, value, completed }`
  - `TrackPhase { Pending; Running; Paused; Completed; Cancelled }`
- 暂停/恢复：`pause_track(id, now_us) -> Bool`、`resume_track(id, now_us) -> Bool`、`pause_all(now_us) -> Int`、`resume_all(now_us) -> Int`
- 取消：`cancel(id) -> Bool`、`cancel_all() -> Int`
- 查询与控制：`contains`、`is_paused`、`track_value(id) -> Double?`、`track_progress(id) -> Double?`、`track_count`、`is_idle`、`pending_work_count`、`has_pending_work`
- 调度观测：`request_frame() -> Bool`、`wake_request_count() -> Int`（仅在确有非暂停活动轨道时返回 true 且递增；空闲或全暂停时返回 false 且不递增）
- 计数器：`frame_seq`、`rollback_count`、`completed_count`、`cancelled_count`、`live_callback_count`、`released_callback_count`、`callback_invocation_count`

## 3. 命令与真实结果

在 `C:/workspace/Projects/cairnui/cairn-ui-tasks/B06` 运行：

- `moon check --target native`
  - 退出码 0
  - 实际输出：`Finished. moon: no work to do`（增量检查；编辑后即时检查结果为 `moon check: ok — 0 errors, 0 warning(s)`）
- `moon test --target native modules/b06`
  - 退出码 0
  - 实际输出：`Total tests: 15, passed: 15, failed: 0.`
- `moon fmt`
  - 退出码 0

测试数为 15，全部通过，无失败、无警告。

## 4. 已验证行为与测试覆盖

15 个测试覆盖：

1. `easing endpoints and clamping`：所有内置缓动端点 0/1、越界夹紧、各独立缓动函数端点。
2. `easing midpoints and custom`：线性/二次/三次中点与四分点（0.25/0.5/0.75），`Custom` 回调与夹紧。
3. `timeline sampling`：绝对 start 时间、进度/值采样（0/25/50/100）、完成移除、帧序号递增。
4. `zero duration completes at start without division by zero`：零时长在 `now == start` 立即完成、进度 1、值精确为 `to`、不除零；负时长夹为 0。
5. `skipped frames reach final value and callback once`：单帧跳过整个动画得到最终值、回调仅一次；从 start 前跳到 end 后同样正确。
6. `repeated sampling at same timestamp is stable`：同一时间重复采样结果稳定、不重复完成、不重复回调、seq 仍递增。
7. `pause and resume freeze and shift progress`：暂停冻结进度/值、暂停时不完成、恢复扣除暂停墙钟时间、暂停于 start 前会顺延开始时间；非法 id 返回 false。
8. `pause_all and resume_all`：批量暂停/恢复计数、全暂停时 `needs_more=false` 且 `request_frame=false`、恢复后正确进度。
9. `cancel prevents callback and scheduling`：取消后移除轨道、回调不触发、`live_callback_count` 归零、`request_frame=false`、`wake_request_count=0`；`cancel_all` 批量释放。
10. `completion callback fires exactly once per track`：两轨同帧完成、回调顺序/最终值/id、重复采样不重复触发。
11. `callback reentrancy is safe`：回调中取消另一轨不误触发其回调；回调中新增轨道可被下一帧采样。
12. `idle timeline has zero scheduling work`：空时间轴 `is_idle`、`pending_work_count=0`、`request_frame=false`、`wake_request_count=0`、空闲采样无样本/无回调；活动轨道才请求帧，完成后不再请求；全暂停也不请求。
13. `manual clock is monotonic and counts rollbacks`：手动时钟推进、负增量忽略、回退夹紧与计数。
14. `timeline clock rollback clamps time`：注入时间戳回退被夹到历史最大值、`rollback_count` 递增、值不回退、完成后回退不二次完成。
15. `sample with injected clock and add_track_now`：`MicrosecondClock` 注入采样、`add_track_now` 延迟开始、负延迟夹 0。

关键语义：

- 时间策略：`Timeline` 记录 `sample/pause/resume` 中见过的最大时间戳；更小时间戳夹到该最大值并计入 `rollback_count`，保证进度不回退、完成不重复触发。
- 完成条件：`effective_now >= start_us` 且有效经过时间 `>= duration_us`；零时长在 `effective_now >= start_us` 时完成，不做除法。
- 完成回调在当帧轨道状态全部更新并移除轨道后统一派发，回调内再次操作时间轴安全；回调字段先清空再调用，保证恰好一次。

## 5. 未测项

- 真实系统单调时钟（如 QPC/`QueryPerformanceCounter`）适配：本模块按要求不依赖真实时钟，仅提供 `MicrosecondClock` 注入与 `ManualClock`，真实时钟接线由后续集成/其他模块提供。
- 多线程并发访问：本模块为单线程设计，未做线程安全测试（契约要求跨线程禁止传 GC 指针）。
- 与真实渲染帧循环/A06 调度器、B01 状态、B03 节点树、B05 绘制指令的实际接线和性能测试。
- 极端 `Int64` 时间戳溢出/跨微秒到 Double 精度极限的边界未单独测试（正常帧时间尺度内无问题）。
- 回调内部抛出异常/panic 时的清理策略未定义、未测试（当前无异常捕获）。
- 自定义缓动函数在 `(0,1)` 区间出现超调（overshoot）的行为未做限制（`progress == 1` 时仍强制取 `to`），未测试。

## 6. 资源释放说明

- 轨道完成时：先 `on_complete = None`，`live_callback_count -= 1`，`released_callback_count += 1`，从 `tracks` 移除后再调用回调；闭包不再被时间轴持有，可被 GC 回收。
- 取消时：`cancel`/`cancel_all` 直接清空 `on_complete` 且不调用，`live_callback_count` 递减、`released_callback_count` 递增，轨道移除/清空，不保留句柄。
- 无操作系统句柄、无 FFI 资源、无分配器所有权需要手工释放；生命周期由 MoonBit GC 管理。
- 测试通过 `live_callback_count`、`released_callback_count`、`callback_invocation_count` 验证完成/取消后的回调和状态清理。

## 7. 接线要求 / 待接线接口

- 宿主帧循环需提供单调微秒时间戳（例如 QPC 转微秒），每次采样调用 `timeline.sample(now_us)`，或提供实现 `MicrosecondClock` 的时钟调用 `timeline.sample_with_clock(clock)`。
- 调度器先调用 `timeline.request_frame()`：返回 false 时不要为该时间轴安排下一帧；需要下一帧时使用返回的 `FrameUpdate.needs_more`（暂停-only 为 false）。
- `FrameUpdate.samples` 中的 `id/progress/value/phase` 用于把动画值写回 B01/B03/绘制属性；`completed` 事件用于触发最终状态落盘。
- `pause_track`/`resume_track`/`cancel` 需由交互或节点销毁逻辑传入当前单调时间；销毁节点或属性时应调用 `cancel` 或 `cancel_all` 释放回调。
- 本模块未与任何其他模块直接依赖；待集成阶段由组合层将 `Timeline`、真实时钟、帧调度、状态与绘制接线。

## 8. 契约阻塞

无契约阻塞。未修改公共契约；本任务不依赖 `contracts/types.mbt` 中现有类型，`modules/b06/moon.pkg` 未新增导入。若后续 R2 需要把动画值接入 `FrameSnapshot`/`DisplayList`，由集成层决定适配，不在本模块内改动契约。
