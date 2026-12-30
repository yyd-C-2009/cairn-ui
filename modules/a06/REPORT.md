# A06 线程调度报告

## 范围与实现

仅修改 `modules/a06/`。实现有界原生任务队列、取消、关闭、最新帧替换与显式释放，供 R2 接线使用。

- 原生队列与工作线程全部由 `modules/a06/queue.c` 管理（C heap/Windows API；非 Windows 提供 pthread 兼容分支）。
- 跨线程只传 C 侧 `malloc` 拥有的字节副本：MoonBit `Bytes` 只在提交 FFI 调用期间借入并立即复制；工作线程不接触任何 MoonBit GC 指针。完成时再次复制为 MoonBit `Bytes` 后释放原生完成记录。
- 时间来自单调微秒时钟：Windows 使用 `QueryPerformanceCounter`/`QueryPerformanceFrequency` 换算微秒；`finished_us` 与 `monotonic_time_us()` 均使用该时钟。
- 最新帧使用独立的单槽 `latest_pending`：新帧原子替换尚未开始的旧帧；若旧帧正在运行，则设置取消标志并在可中断等待中尽快退出；帧序号必须严格递增（<=0 或 <=上次已接受序号返回 `InvalidFrameSequence`）。
- 队列容量限制等待中的任务数（pending，包含最新帧槽）；完成队列容量为 `capacity + worker_count`，满时工作线程等待，关闭/释放时唤醒并丢弃，避免死锁。

## 公开接口

模块路径：`yyd-C-2009/cairn-ui/modules/a06`（`modules/a06/pkg.generated.mbti` 已更新）。

- `pub fn monotonic_time_us() -> Int64`
- `pub fn checksum64(Bytes) -> UInt64`（FNV-1a 64；与工作线程计算一致）
- `pub fn sleep_us(Int64) -> Unit`（测试/支持用阻塞睡眠）
- `pub(all) enum QueueError { InvalidArgument, CreateFailed, OutOfMemory, Closed, Full, Timeout, InvalidFrameSequence }`
- `pub(all) enum CompletionStatus { Succeeded, Cancelled }`
- `pub(all) enum CancelOutcome { NotFound, CancelledPending, CancelRequestedRunning }`
- `pub(all) struct TaskCompletion { task_id: Int64, frame_seq: Int64, status: CompletionStatus, payload: Bytes, checksum: UInt64, finished_us: Int64 }`
- `pub(all) struct QueueStats { capacity, workers, pending, pending_latest, running, queued_completions, completed, cancelled, replaced, submitted, full_rejects, held_bytes : Int64 }`
- `pub struct TaskQueue`
  - `TaskQueue::new(capacity: Int32, worker_count: Int32) -> Result[TaskQueue, QueueError]`
  - `submit(payload: Bytes, delay_us: Int64) -> Result[Int64, QueueError]`（非阻塞，满返回 `Full`）
  - `submit_wait(payload: Bytes, delay_us: Int64, timeout_us: Int64) -> Result[Int64, QueueError]`（`timeout_us < 0` 永久等待，0 非阻塞）
  - `submit_latest_frame(frame_seq: Int64, payload: Bytes, delay_us: Int64) -> Result[Int64, QueueError]`
  - `cancel(task_id: Int64) -> CancelOutcome`
  - `pull_completion() -> TaskCompletion?`
  - `wait_completion(timeout_us: Int64) -> Result[TaskCompletion, QueueError]`（`<0` 永久等待；超时 `Timeout`，关闭后无更多完成返回 `Closed`）
  - `stats() -> Result[QueueStats, QueueError]`
  - `shutdown() -> Unit`（幂等：停止接收、丢弃 pending、取消运行中任务并 join 工作线程）
  - `release() -> Unit`（幂等：必要时 shutdown，释放完成队列与原生同步对象/线程句柄，清空 wrapper 句柄）
  - `is_released() -> Bool`

FFI 仅使用固定宽度整数/句柄（`Int64` 句柄、`Int32` 长度/状态、`Int64` 时间与计数、`UInt64` 校验和），不暴露裸指针。

## 验证命令与真实结果

在 `C:/workspace/Projects/cairnui/cairn-ui-tasks/A06` 执行：

```text
moon fmt
→ exit 0, Finished. moon: ran 21 tasks, now up to date
```

```text
moon check --target native
→ exit 0, Finished. moon: ran 3 tasks, now up to date (0 errors, 0 warnings)
```

```text
moon test --target native modules/a06
→ exit 0, Total tests: 10, passed: 10, failed: 0.
```

额外连续重跑 3 次 `moon test --target native modules/a06`，每次均 `Total tests: 10, passed: 10, failed: 0.`。

测试用例（`modules/a06/scheduler_test.mbt`，本地确定性夹具，不依赖未完成模块）：

1. `monotonic clock advances in microseconds`
2. `bounded queue enforces capacity and blocking timeout`
3. `submit_wait blocks until a pending slot frees`
4. `out-of-order completion with owned payload copies and monotonic time`
5. `owned byte copies are isolated from caller mutation`
6. `latest frame replaces pending and cancels stale running frame`
7. `cancel pending task and interrupt running task`
8. `shutdown cancels work, joins workers, and is idempotent`
9. `shutdown does not deadlock when completion buffer is full`
10. `stress concurrent submit and completion`（240 任务、4 工作线程、混合零长度/多长度负载）

## 资源释放与生命周期

- 提交：`Bytes` 仅在同步 FFI 调用中借入，立即复制到 C `malloc` 缓冲；队列/finish 记录跟踪 `held_bytes`。
- 取消：pending 任务立即移出并释放原生缓冲；运行中任务置取消标志，工作线程退出等待后释放（取消完成会把负载转移给完成记录）。
- 最新帧替换：旧 pending 帧立即释放负载；旧运行帧被标记取消并由工作线程释放。
- 完成：工作线程把任务负载所有权转给完成记录；`pull_completion`/`wait_completion` 在 MoonBit 主线程复制成新的 MoonBit `Bytes` 后立即 `completion_release` 释放原生记录；从完成队列弹出时扣减 `held_bytes`。
- `shutdown`：清空 pending 并释放，取消运行中任务，唤醒所有条件变量等待者（含满完成队列等待），join 所有工作线程；已入队完成记录仍可读直到 `release`，随后 `wait_completion`/`pull_completion` 返回 `Closed`/`None`。
- `release`：调用或复用 `shutdown`，释放剩余完成记录、线程句柄、条件变量/锁和队列结构；MoonBit 句柄置 0，重复 `release` 与释放后调用安全返回 `Closed`/`None`/`NotFound`。

## 未测项

- 非 Windows 的 pthread 兼容分支未在本机运行验证（当前为 Windows；仅 Windows 分支经过本轮实测）。
- 多个调用线程并发对同一 `TaskQueue` 执行 `shutdown`/`release` 的管理并发未作为支持契约测试（设计为由拥有者线程调用；提交/取消/等待与工作线程并发已测）。
- 超大负载、长时间运行压力与真实渲染帧序列化/反序列化未测；测试使用本地字节夹具与毫秒级延迟模拟乱序。
- 未接入 `contracts` 的 `Renderer`/`FrameSnapshot` 或真实 UI 线程；A06 只提供独立传输/调度入口，R2 才决定组合方式。

## 接线要求

- 在 R2 由主/计算线程创建 `TaskQueue`，通过 `submit`/`submit_wait`/`submit_latest_frame` 提交已序列化的拥有字节副本；在主线程用 `wait_completion`/`pull_completion` 取回 `TaskCompletion`。不得把 MoonBit GC 对象（数组、字符串、trait 对象等）直接当作跨线程任务数据。
- 最新帧序号须单调递增；建议直接把 `FrameSnapshot.seq` 作为 `frame_seq` 并确保生产者发布快照前自行深复制/序列化为字节。
- 当前包不 import `contracts`/`mocks` 或其他任务模块；接线时由组合层负责把帧快照转换为字节并调用本模块，不要把本模块当作 `@c.Renderer` 实现直接替换。
- 退出路径必须对每个成功 `new` 的 `TaskQueue` 调用一次 `release()`（可先 `shutdown()`）；释放后不可再使用该 wrapper。

## 阻塞项

无。
