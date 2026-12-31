# R5 性能与验证证据

**结论摘要**：功能自动化可复核；性能**未达标**（原有 `bench-mixed` wall P95 16.88–16.94 ms
仍高于 16 667 µs 门槛，且显示证据仍缺失），不得宣称性能通过；可替换旧前端留待 R6 判定。

## 1. 环境与参数

| 项 | 值 |
| --- | --- |
| CPU | Intel(R) Core(TM) Ultra X7 358H |
| GPU | Intel(R) Arc(TM) B390 GPU（驱动 32.0.101.8864）；另有 IddDesk Device / Honor Virtual Display Device |
| 系统 | Windows 11（Windows NT 10.0.26300.0），中文环境 |
| DPI | 交互桌面 192（200%）；`bench-mixed` 示例窗口 96 DPI / 1560×1040 |
| 工具链 | `moon 0.1.20261218 (6ec65ea 2026-12-18)`，Node `v24.24.0` |
| 主仓 Release bench exe | 7 个 `bench-*` 链接于 2026-12-31 19:07（`moon build --target native --release` 因桌面示例 exe 被用户进程占用仅在 `examples/desktop/desktop.exe` 链接失败） |
| 应用 Release exe | 最新构建于 `apps/cairn-measure/_build/r5-verify/native/release/build/yyd-C-2009/cairn-measure-app/cairn-measure-app.exe`（`--target-dir` 规避默认输出被用户运行中的 app 占用）；原默认 Release 路径为 19:05 构建 |
| 压测参数 | 原五项短压测：seed 1，warmup 10 s，sample 60 s，repeats 3，同机逐轮；另跑 WARP `bench-mixed` 1 轮（10/60/1） |
| 原始日志 | `_build/r4/results-r5/`（.log + .jsonl）、`_build/r4/results-r5-warp/`、`_build/r5-app-bench/`；精简摘要见 `docs/R5/evidence/` |

未用 `Present` 返回值或 DWM 刷新钟冒充已显示帧；未降低 16 667 µs 门槛或放宽 `r4-config.json`。

## 2. 原五项短压测（Release）

原始 `BENCH_RESULT` 摘要见 [`docs/R5/evidence/bench-results-r5.txt`](evidence/bench-results-r5.txt)。

### 2.1 bench-scroll（100 000 行）

| 轮 | frames | active_min/max | created/released | reused | incremental | full | ok |
| --- | --- | --- | --- | --- | --- | --- | --- |
| r1 | 225 575 | 33 / 43 | 194 885 / 194 844 | 10 397 903 | 260 299 | 1017 | true |
| r2 | 230 124 | 33 / 43 | 199 152 / 199 112 | 10 624 860 | 265 984 | 1040 | true |
| r3 | 221 552 | 33 / 43 | 191 924 / 191 883 | 10 237 735 | 256 294 | 1002 | true |

### 2.2 bench-editor（100 000 行）

| 轮 | ops | p50 µs | p95 µs | p99 µs | max µs | checks_ok | ok |
| --- | --- | --- | --- | --- | --- | --- | --- |
| r1 | 15 495 | 519 | 15 510 | 34 921 | 50 975 | 5053 | true |
| r2 | 10 341 | 715 | 21 832 | 26 778 | 47 266 | 3835 | true |
| r3 | 10 509 | 718 | 20 999 | 26 315 | 31 962 | 3854 | true |

`exports_during=0`、`exports_final=1`、`final_line_count=100001`；`avg_measure_calls=0`
（本路径在当前构建未触发额外测量调用，按日志原样记录）。

### 2.3 bench-chart（1 000 000 原始点）

| 轮 | visible | sampled | drawn | segments / breaks | avg_build µs | max_build µs | frames | cache_hit | ok |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| r1 | 276 622 | 2000 | 1997 | 3 / 2 | 14 257 | 24 893 | 4208 | true | true |
| r2 | 358 235 | 2000 | 1996 | 4 / 3 | 14 300 | 24 607 | 4195 | true | true |
| r3 | 811 530 | 2000 | 1991 | 9 / 8 | 14 720 | 24 482 | 4076 | true | true |

`min_y=-10`、`max_y=62`、`min_index=5`、源索引与断段保留；`ok=true`。

### 2.4 bench-layout（6249 节点 / 5000 叶子）

| 轮 | changes | avg_local | max_local | change_ratio | full_recomputed | coordinates_equal | ok |
| --- | --- | --- | --- | --- | --- | --- | --- |
| r1 | 47 585 | 93 | 1874 | 0.0149 | 6249 | true | true |
| r2 | 70 040 | 99 | 1874 | 0.0158 | 6249 | true | true |
| r3 | 43 299 | 96 | 1874 | 0.0154 | 6249 | true | true |

### 2.5 bench-mixed（硬件 Intel Arc B390，warp=false）

| 轮 | frames | cpu P50/P95/P99 µs | work P50/P95/P99 µs | wall P50/P95/P99 µs | wall max µs | wall_over_budget |
| --- | --- | --- | --- | --- | --- | --- |
| r1 | 3600 | 2743 / 3569 / 3934 | 15380 / 15828 / 16033 | 16577 / **16880** / 17131 | 18015 | 1032 |
| r2 | 3600 | 2727 / 3609 / 4031 | 15382 / 15827 / 16027 | 16578 / **16883** / 17129 | 35452 | 1084 |
| r3 | 2838 | 2714 / 3606 / 3964 | 15408 / 15851 / 16035 | 16589 / **16894** / 17092 | 17828 | 880 |

- `trace_valid=true`、`gate_frame_ok=true`、`cpu_over_budget=0`（3 轮）、`work_over_budget`
  0/1/0 帧、`gpu_ready_frames` 3597/3597/2835、`content_changed=true`、`presented_ok=true`。
- **`wall_gate_ok=false`**：wall P95 16 880 / 16 883 / 16 894 µs > 16 667 µs（超 213–227 µs）；
  `self_check_ok=false`、`ok=false`，进程退出码 1，`summarize-r4.ps1` 状态 `FAIL`。
- **显示证据缺失**：`display_evidence_available=false`、`display_events=0`、
  `display_missing=3600/3600/2838`、`display_interval_p95_us=0`、`display_candidate_ok=false`、
  `input_to_display_available=false`；仅 `refresh_clock_samples` 与 `refresh_interval_p95_us≈16670`
  可用，未用于冒充显示帧。
- `input_source_injected` 3600/3600/2838，`input_to_state_p95_us` 4–5 µs，
  `input_to_snapshot_p95_us` 2220/2239/2223，`input_to_present_p95_us` 16890/16895/16907。
- 归属：既有 R4 性能缺口（wall P95 与显示证据/GPU 可见合成）继续跟踪；本轮未改动
  `runtime/viewport.mbt` 坐标与渲染性能路径参数以掩盖差异。

### 2.6 bench-mixed WARP（`-Warp`，1 轮）

- adapter `Microsoft Basic Render Driver`，`warp=true`，frames 3597，screen 1560×1040 dpi 96。
- cpu_work P50/P95/P99 = 3311 / 4744 / 5407 µs（4 帧超预算）；work P50/P95/P99 =
  3405 / 4842 / 5543 µs（5 帧超预算）；wall P50/P95/P99 = 16618 / **18080** / 18912 µs，
  wall_over_budget 1664；`wall_gate_ok=false`、`display_evidence_available=false`、
  `trace_valid=true`、`gate_frame_ok=true`，状态 `FAIL`（退出码 1）。
- 原始日志：`_build/r4/results-r5-warp/`。

## 3. 新应用真实负载（`scripts/r5-bench-app.ps1`，Release）

方法：隔离隐藏窗口自动模式（`--hidden --isolated`，默认同步内核；`--async-compute` 单列），
每场景 5 次；墙钟从进程启动到自动转储文件落盘（可见结果就绪，包含 MathJax 4 worker 启动
与自动模式 450 ms 静默下限）；`--quit-ms 1600`；峰值工作集来自 OS 进程高水位；
frames/compute_serial 来自转储 JSON。原始逐次运行记录：
[`docs/R5/evidence/app-bench-runs-r5.csv`](evidence/app-bench-runs-r5.csv) 与
[`app-bench-summary-r5.json`](evidence/app-bench-summary-r5.json)。

| 场景 | 负载 | launch→result P50 / P95 / P99 (ms) | 峰值工作集 P50 / Max (MB) | frames P50 |
| --- | --- | --- | --- | --- |
| open-edit-pendulum | 单摆 45 块 + 编辑 `c_t1a` + 内核重算 + 转储 | 1095 / 1159 / 1159 | 106.01 / 107.91 | 1 |
| long-doc-webtour | `web-tour.cmeasure` 193 块打开/计算 | 1269 / 1338 / 1338 | 125.72 / 125.98 | 1 |
| scroll-webtour | 长文档 14 次定时滚轮翻页（100–1400 ms） | 2212 / 2288 / 2288 | 130.01 / 131.20 | 14 |
| chart-r31-data | `r31-data.cmeasure` 真实数据表/图表 | 1159 / 1375 / 1375 | 111.66 / 112.82 | 1 |
| formula-batch-24 | 24 个互异公式块（MathJax 4 常驻 worker） | 1078 / 1196 / 1196 | 111.28 / 112.32 | 25 |
| fit-nist-misra1a | `nist-misra1a.cmeasure` fitnl 拟合 | 1129 / 1192 / 1192 | 112.35 / 112.75 | 1 |
| fit-spectrum-r33 | `r33-spectra.cmeasure` 双峰 + 叠加曲线 | 1097 / 1143 / 1143 | 112.92 / 113.62 | 1 |
| open-pendulum-async | 单摆 45 块 + 后台内核 worker 子进程 | 1140 / 1170 / 1170 | 108.68 / 109.93 | 2 |

说明：

- 自动模式下自动转储最早在运行循环 450 ms 且计算/MathJax 空闲时发生，因此“极快”场景的
  launch→result 包含该下限；内核计算本身在状态栏记录为毫秒级（如单摆 43 项成功 2–3 ms）。
- `scroll-webtour` 的 14 次翻滚各触发一次重绘（`frames=14`）；`formula-batch-24` 触发
  24 个公式块初始 + 请求返回重绘（`frames=25`）；`open-pendulum-async` 含后台计算完成
  重绘（`frames=2`），`compute_serial=1`、`compute_active=false`。
- 每次运行均正常退出（退出码 0），后台 worker 在关闭时终止并删除临时请求/响应文件；
  运行结束后无残留 app/worker 子进程（仅用户自己启动的 app 进程除外）。

## 4. 烟测与降级验证（本轮实际执行）

- `scripts/r5-automation-smoke.ps1 -AppExe <r5-verify Release>`：
  `R5_AUTOMATION_SMOKE_OK`（6 组：打开/编辑/计算/保存、公式/主题/缓存/降级、导入映射与
  持久化、SVG/TikZ/report 导出、异步内核、小窗 460×360 布局）。
- `scripts/r5-replay-compare.ps1 -AppExe <r5-verify Release>`：
  `R5_REPLAY_COMPARE_OK docs=15`（15 份文档逐字段一致，含 pendulum/demo 编辑轨迹）。
- 可见窗口 Release 烟测（默认 Release exe，19:05 构建）：`engine=MathJax4
  font=NewComputerModern worker=ready fallback=false`、`计算完成：43 项成功 · 2 ms`、
  `dirty=false`、`frames=1`，正常退出。
- 打包布局验证（`scripts/r5-package.ps1`，默认输出
  `apps/cairn-measure/_build/r5-package/CairnMeasureR5/`）：
  - 从无关 cwd 启动打包 exe：`math_engine_ok=True fallback=False catalog_ok=True
    catalog_items=120 results_ok=43`。
  - 仅复制 exe 到 `%TEMP%` 无 catalog/worker：`catalog_ok=False`（诊断
    `catalog degraded: language catalog not found or malformed; tried ...`）、
    `math_engine_ok=False fallback=True`（`MathJax unavailable: MathJax worker script
    tools/mathjax/worker.mjs not found ...`），内核仍计算 43 项成功。
  - 放入损坏 JSON 目录 `cairn-measure/src/web/config/language-catalog.json`：同样降级为
    空目录 + 诊断，不崩溃，内核仍成功 43 项。
- 应用 `moon check/test --target native` 与 `--release`：0 error；`moon test` 12/12
  （Debug 与 Release 各 12/12）。主仓 `moon test --target native` 515/515（Debug 与
  Release）。

## 5. 未复跑 / 阻塞项

- 主仓 `scripts/smoke.ps1`（`desktop.exe --smoke` 3 轮）、`scripts/perf.ps1`
  （`desktop.exe --perf` 3 轮）、硬件/WARP 展示页 `--showcase-smoke`、`--worksheet-smoke`：
  **环境阻塞未复跑**——`examples/desktop/desktop.exe` 被用户从资源管理器启动的
  `desktop.exe --math-test`（PID 29852）占用，Release 重链接失败（LNK1104），且该 exe 为
  17:42 构建产物，不足以作为本轮复跑证据。未强杀用户进程、未以旧 exe 结果代替结论。
- 应用默认 Release 输出路径的 exe 同样被用户从终端启动的 `cairn-measure-app.exe`
  （PID 32024，19:15:55 启动）占用；本轮最新源码 Release 通过
  `moon build --target native --release --target-dir _build\r5-verify .` 构建并完成上述
  全部验证。用户关闭窗口后执行 `scripts/r5-build-release.ps1` 即可刷新默认路径，再运行
  `scripts/r5-automation-smoke.ps1` / `scripts/r5-replay-compare.ps1` 复验。
- 性能判定：**未达标**（见 §2.5/§2.6）。功能可试用：自动化证据齐全，待用户按
  `docs/R5/MANUAL-CHECKLIST.md` 签字。可替换旧前端：否，留待 R6 决策。
