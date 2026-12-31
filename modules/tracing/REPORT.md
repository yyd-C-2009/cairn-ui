# D06 性能追踪报告（R3.1）

- 模块：`modules/tracing`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- R3.1 基线：`b9e863ca546b31889e9a30d4270ab3a4c9cbac3a`（`work/desktop-r21-r3`）。
- 状态：SUBMITTED（真实 ETW Provider、QPC、D3D11 timestamp/disjoint 环形查询与硬件/WARP 实测已完成；ETW 实时会话消费者受权限 BLOCKED）。

## 公开接口

- 保留：`TraceClock`、`PhaseTiming`（新增 `device_generation`）、`FrameTiming`、`TraceQuery`、`Tracer`（`new`/`begin_frame`/`record_cpu_phase`/`begin_gpu_query`/`resolve_gpu_query`/`device_lost`/`dropped_queries`/`frame_timing`/`anomalies`/`close`/`is_closed`）、`encode_trace_event`。
- 新增：`TraceCounters`、`Tracer::counters`、`resolve_gpu_query_with_frequency`、`record_gpu_completion`、`etw_enable`/`etw_enabled`、`device_generation`、`TraceEventRecord`、`etw_take_captured`、`etw_capture_count/dropped`、`etw_session_probe`、`qpc_frequency/now_ticks/now_us`、`sleep_ms`、`GpuTimestampRing`（`create`/`adapter_name`/`is_warp`/`capacity`/`begin`/`poll`/`take_ready`/`counters`/`release`）、`GpuQueryCompletion`、`GpuRingCounters`、`EtwSessionProbe`。

## R3.1 实现

- ETW：`EventRegister` 注册固定 GUID provider，`EventWrite` 写入带帧号、设备代际、时钟域（CPU/GPU）、起止时间、时长、有效位与阶段名的载荷；真实写入同时进入原生导出队列供按帧核对。`close()` 调用 `EventUnregister` 并清理查询/阶段，关闭后迟到调用单独计 `close_rejected`。
- CPU 时钟：QPC（`QueryPerformanceFrequency`/`QueryPerformanceCounter`），提供微秒与 tick 接口；CPU 阶段使用 QPC 域微秒，GPU 阶段使用 GPU timestamp 纳秒域，不混减；Present 仅作为 CPU 阶段。
- GPU 查询：D3D11 `D3D11_QUERY_TIMESTAMP` + `D3D11_QUERY_TIMESTAMP_DISJOINT`，环形 16 槽；`begin` 只取空闲槽，环满返回错误并计 `dropped_no_slot`，不覆盖在途结果；`poll` 仅用 flags=0 非阻塞 `GetData` + `Flush` 提交，未就绪保持 in-flight；`take_ready` 复制完成后回收槽。分别统计 dropped_no_slot、disjoint_invalid、invalid_frequency、backward_timestamp、begin_errors、poll_errors；Tracer 另行分开计数 dropped_samples、out_of_order、invalid_frequency、close_rejected、etw_events、etw_write_errors。
- 设备丢失：`device_lost()` 丢弃挂起查询、递增设备代际并计入 dropped_samples；新事件携带新代际。

## 实机证据与结果

硬件/环境：Windows 11，Intel(R) Core(TM) Ultra X7 358H，Intel(R) Arc(TM) B390 GPU + Microsoft Basic Render Driver(WARP)，DPI 96，非管理员会话。

- `moon test --target native modules/tracing`：Debug 6/6；`--release` 6/6，均 `failed: 0`。
- 适配器记录：`D06_GPU adapter=Intel(R) Arc(TM) B390 GPU warp=false capacity=16`；`D06_GPU adapter=Microsoft Basic Render Driver warp=true capacity=16`。
- 真实 ETW：`EventRegister` 成功，逐帧核对 3 个事件（layout/present CPU 与 draw GPU）帧号=10、设备代际=2、时长分别为 30us/50us/800000ns，`EventWrite` 返回 0；3 轮开关追踪每轮 300 事件、write_errors=0。
- ETW 实时会话消费者探测：`D06_ETW_SESSION started=false error=5 blocked=true`（ERROR_ACCESS_DENIED，非管理员不能创建真实 ETW 会话并 ProcessTrace）；已实现合法 `StartTraceW` 参数并明确标 BLOCKED，不声称为真实 ETW 消费端往返。Provider 注册/写入与原生载荷导出均已实跑。
- GPU 异步环：两种适配器均填满 16 槽并验证第 17 个被拒绝（dropped_no_slot=1、in_flight=16），随后全部回收（in_flight=0、ready=0、begin/poll/backward 错误均为 0），实际 GPU 查询完成并产生有效时长；单条完成写入 Tracer 后按帧 7 关联并生成 GPU ETW 事件（device_generation=2）。
- 同场景开关追踪三轮（150 帧，每帧 400 次合成计算+两次 CPU 阶段与真实 ETW 写入；QPC ticks 换算纳秒，Release 串行实测）：

| 轮 | off P50/P95 (ns) | on P50/P95 (ns) | events | write_errors | dropped |
|---|---|---|---|---|---|
| 1 | 0 / 100 | 800 / 3100 | 300 | 0 | 0 |
| 2 | 0 / 100 | 800 / 1000 | 300 | 0 | 0 |
| 3 | 0 / 100 | 800 / 900 | 300 | 0 | 0 |

（QPC 分辨率约 100ns；该短帧场景 off P95=100ns，开启追踪+真实 EventWrite 后 P95 0.9–3.1us，三轮均 300 事件、write_errors=0、dropped=0。GPU 查询时长与错误计数见上条实测；未将 CPU/Present/GPU 时钟混减。）

## 资源释放与未测项

- 原生 stub：每槽查询对象在 `take_ready` 回收时 Release，`release` 释放全部查询、RTV、纹理、上下文、设备；重复 release 安全；ETW 注册在 `close` 注销；无跨线程 MoonBit 指针。
- 未测项/阻塞：非管理员无法启动实时 ETW 会话消费者（BLOCKED error=5）；未接入 runtime/GPU 设备代际自动采集，需 R4 接线；GPU 时间戳依赖驱动，WARP 下时长仅代表 WARP 执行。
- R4 接入要求：在 UI 线程调用 `begin_frame`/`record_cpu_phase`；D3D11 查询通过 `GpuTimestampRing` 异步 begin/poll/take 后喂给 `record_gpu_completion`；设备丢失调用 `device_lost`；ETW 后端在权限具备时用完整会话消费者验证 payload。
