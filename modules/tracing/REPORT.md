# D06 性能追踪报告

- 模块：`modules/tracing`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED（帧关联/异步查询/时钟域/编码模型已验证；真实 ETW 写入与 GPU 时间戳 API 未接入）。
- 公开接口：`TraceClock`、`PhaseTiming`、`FrameTiming`、`TraceQuery`、`Tracer`（`new`/`begin_frame`/`record_cpu_phase`/`begin_gpu_query`/`resolve_gpu_query`/`device_lost`/`dropped_queries`/`frame_timing`/`anomalies`/`close`/`is_closed`）、`encode_trace_event`。
- 模拟输入：帧 1 CPU 阶段（正常/倒退）、GPU 双查询乱序回包、重复/未知查询、设备丢失挂起查询、帧 2 丢弃、关闭后迟到事件。
- 已验证：CPU/GPU 时钟域分别记录，未混减；乱序 GPU 结果按查询 ID 正确归帧；缺失结果计入 `pending_queries` 并报异常；倒计时长记为 0 并标记 invalid（不产生负时长）；重复/未知查询拒绝；设备丢失丢弃挂起查询不阻塞且不再计 pending；确定性二进制 ETW 风格编码（头、帧号、时钟域、时长）与倒退归零；关闭后迟到事件拒绝且存储清空。
- 复现：`moon test --target native modules/tracing`、`--release`。
- 复杂度：查询/阶段记录 O(1) 追加，帧汇总 O(事件数)。
- 资源释放：纯值/数组，无系统句柄。
- 未测项/缺口：未调用 `EventRegister`/`TraceEvent` 真实 ETW 提供程序，未创建 D3D11 `ID3D11Query` 时间戳/异步回收，未做真实事件样本与开销测量；Present 时长仅作为 CPU 阶段，不替代 GPU 时间。R4/R5 接入真实 ETW 与 GPU 查询后再补实机证据。
- R4 接入要求：在 UI 线程为每帧调用 `begin_frame`，各阶段 CPU 区间送入 `record_cpu_phase`；D3D11 查询对象池按 `begin_gpu_query` 异步解析（不得每帧同步等待），设备丢失时调用 `device_lost`；ETW 后端把 `encode_trace_event` 数据写入真实提供程序并用帧序号关联。
