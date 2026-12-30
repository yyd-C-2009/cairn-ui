# B08 性能统计报告

## 范围与依赖

- 仅修改 `modules/b08/`，未修改 `contracts/`、`mocks/`、其他 `modules/`、根目录文件或 `AGENTS.md`。
- `modules/b08/moon.pkg` 只新增共享契约导入：`import { "yyd-C-2009/cairn-ui/contracts" @c, }`。未依赖其他未完成模块。
- 单线程实现：使用 MoonBit 原生 GC 内存，不跨线程传递任何 MoonBit GC 指针。输入 `@c.RenderStats` 仅包含 `Int64` 字段。
- `modules/b08/pkg.generated.mbti` 由 `moon check` 自动生成/更新（未手工编辑）。

## 公开接口

### `stats.mbt`（RenderStats 聚合）

- `nearest_rank_index(n : Int, percentile : Int) -> Int?`
  - 最近秩法公式：`rank = ceil(percentile * n / 100)`（1 基），`index = rank - 1`。整数实现为 `(percentile * n + 99) / 100`，无浮点舍入。
  - `n <= 0` 或 `percentile` 不在 `[1, 100]` 返回 `None`。
- `quantile_nearest_rank_sorted(sorted : Array[Int64], percentile : Int) -> Int64?`
- `quantile_nearest_rank(values : Array[Int64], percentile : Int) -> Int64?`（复制后排序，不修改输入；空集/非法百分位返回 `None`）
- `PerfBudget { layout_us, paint_us, present_us, work_us }`，`PerfBudget::new(...)`，`PerfBudget::uniform(budget_us)`（四项使用同一阈值）
  - 超预算判定为严格大于：`value_us > budget_us`。`work_us` 是每样本 `layout_us + paint_us + present_us`，即渲染器上报阶段耗时之和，不是帧间隔。
- `PhaseStats { count, min_us, max_us, sum_us, p50_us, p95_us, p99_us, over_budget_count, over_budget_ratio, over_budget_percent }`
- `RenderStatsSummary { label, sample_count, budget, layout : PhaseStats?, paint : PhaseStats?, present : PhaseStats?, work : PhaseStats? }`
  - `RenderStatsSummary::is_empty()`、`RenderStatsSummary::to_json()`、`render_stats_summary_json(summary)`
  - 空集：`sample_count == 0`，四个阶段均为 `None`（JSON 中为 `null`）。
  - JSON schema：`cairn-ui.render_stats.v1`；整数为十进制，`over_budget_ratio` 固定 6 位小数，`over_budget_percent` 固定 2 位小数；`label` 经 `json_escape` 转义；明确不含 `fps`/`frame_rate` 字段，并带语义说明 `durations are renderer-reported stage timings; frame rate is not derived from submit time`。
- `RenderStatsAggregator`（不透明句柄类型）
  - `new(budget)`、`with_uniform_budget(budget_us)`、`set_label(label)`、`set_budget(budget)`、`push(@c.RenderStats)`、`push_many(Array[@c.RenderStats])`、`reset()`、`sample_count()`、`summarize()`
  - 样本到达顺序无关；`summarize` 时对副本排序。`reset()` 清空内部数组。
- `summarize_render_stats(samples, budget) -> RenderStatsSummary`

### `frame_series.mbt`（独立帧时间序列）

- `FrameTimeSample { seq, time_us }`：仅保存帧序号与生产者提供的单调微秒时间戳。
- `FrameGap { after_seq, next_seq, missing_count, span_us }`：缺帧区间；`missing_count = next_seq - after_seq - 1`，`span_us` 为跨缺帧的原始时间差，单独报告，不混入单帧间隔统计。
- `FrameIntervalStats { count, min_us, max_us, sum_us, p50_us, p95_us, p99_us }`
- `FrameSeriesSummary { frame_count, first_seq : Int64?, last_seq : Int64?, out_of_order_arrivals, missing_frame_count, gaps, non_monotonic_count, intervals : FrameIntervalStats? }`
  - `FrameSeriesSummary::to_json()`，schema 为 `cairn-ui.frame_timeseries.v1`；`intervals_us` 少于两个有效连续帧时为 `null`。不包含 `fps` 或帧率字段。
  - `intervals` 只统计序号严格连续（`next_seq == prev_seq + 1`）且时间戳非递减的相邻帧；跨缺帧差值放入 `gaps[].span_us`。
- `FrameTimeSeries`（不透明句柄类型）
  - `new()`、`reset()`、`push(seq, time_us) -> Result[Unit, String]`、`push_sample(FrameTimeSample)`、`frame_count()`、`contains(seq)`、`time_of(seq) -> Int64?`、`sorted_samples()`、`analyze()`、`to_json()`
  - `seq >= 0` 合法，负数或重复序号返回 `Err`（不覆盖已有记录）。乱序到达按 `seq` 排序并累计 `out_of_order_arrivals`；时间戳倒退计入 `non_monotonic_count` 且该对不产生间隔样本。

### `json.mbt`

- `json_escape(String) -> String`：转义 `"`、`\` 及 U+0020 以下控制字符（`\b \f \n \r \t` 与 `\u00XX`），非 ASCII 原样输出。
- `format_ratio_fixed6(Int, Int) -> String`、`format_percent_fixed2(Int, Int) -> String`：整数半入固定小数格式，跨平台稳定。

## 命令与真实结果

在 `C:/workspace/Projects/cairnui/cairn-ui-tasks/B08` 执行（干净重建后复测）：

```
$ moon fmt modules/b08
exit=0

$ moon check --target native
exit=0
Finished. moon: ran 48 tasks, now up to date

$ moon check --target native modules/b08
exit=0
Finished. moon: no work to do

$ moon test --target native modules/b08
exit=0
Total tests: 25, passed: 25, failed: 0.
```

- `moon check --target native` 与 `moon check --target native modules/b08` 均为 0 错误、0 警告（`--deny-warn` 未启用，但输出无 warning）。
- 测试数量：25（`stats_test.mbt` 14 个 + `frame_series_test.mbt` 11 个），全部通过。均为包内独立测试，不依赖未完成模块或模拟硬件。

## 已验证行为与测试覆盖

- 空集：`nearest_rank_index(0, ...)`、分位数空数组、空聚合器、空帧序列均返回明确 `None`/0 样本且不崩溃；空集 JSON 精确断言（`null` 字段）。
- 单个样本：单样本聚合 min/max/sum/P50/P95/P99 及 `work` 精确值；单帧序列无间隔样本。
- 重复值：重复样本值 [5,5,5,5,100] 与重复相位值排序后分位数断言；重复帧序号被拒绝且保留原记录。
- 乱序：未排序数组分位数排序正确且不修改输入；乱序聚合与排序聚合 JSON 完全一致；帧序号乱序到达按 `seq` 排序、`out_of_order_arrivals` 计数正确。
- 缺帧：单个/多个缺帧区间、`missing_frame_count`、`gaps` 精确字段值；跨缺帧时间差不进入连续帧间隔统计；记录范围从 seq>0 开始时只报告已记录范围之间的缺口。
- 最近秩 P50/P95/P99 精确值：n=1、2、3、4、7、10、20、100 的索引边界；值 1..10、1..20、1..100 与 19 个帧间隔的 P50/P95/P99 断言；公式 `ceil(percentile*n/100)` 显式覆盖。
- 超预算比例：严格 `>` 边界（等于预算不算超）；0/0.25/0.5/0.6/1 比例；1/3、2/3 的固定六位比例与两位百分比格式；JSON 中 `over_budget_count/ratio/percent` 精确断言。
- JSON：非空完整 JSON 精确字符串断言；空集 JSON 精确断言；`label` 转义（引号、反斜杠、换行、制表、控制字符、中文）与 `json_escape` 直接测试；字段顺序稳定。
- 禁止提交耗时冒充 FPS：RenderStats JSON 与帧序列 JSON 均不含 `fps`/`frame_rate`；同样 9000us 的阶段提交耗时与 16000us 的真实时间戳间隔分别独立统计，帧间隔只用时间戳计算；语义说明字段明确阶段耗时不是帧率。
- 非单调时间戳：计数并跳过异常间隔；`reset()` 清空帧与计数；聚合器 `set_budget()` 生效。

## 未测项

- 未与真实渲染器/D3D11/Direct2D/硬件 Present 接线，未验证真实 GPU 帧时间、实际 FPS 或硬件验收（R1 仅统计组件，符合 CONTRACTS 不把模拟结果当硬件验收）。
- 未做多线程并发测试；模块按契约要求单线程设计，跨线程禁止传 MoonBit GC 指针。
- 未做超大批量性能/内存压力测试、Int64 累加溢出边界测试。
- 未使用外部 JSON 解析器做往返解析验证，只做精确字符串与结构片段断言。
- 未在 native 以外的 target 验证（任务要求 MoonBit native）。

## 资源释放说明

- 本模块不持有系统句柄、线程、GPU 资源或非托管内存，全部状态为 MoonBit GC 管理的对象/数组/Map。
- `RenderStatsAggregator::reset()` 清空四个样本数组；`FrameTimeSeries::reset()` 清空 Map、序号最大值与计数。释放实例后由 GC 回收。
- 输入 `@c.RenderStats` 仅按值读取字段，不保留引用；`summarize`/`analyze` 返回独立数据副本，不与内部数组共享可写引用。

## 接线要求 / 待接线接口

- 尚未接线（不修改其他模块）。集成时应由渲染路径在每帧渲染返回 `@c.RenderStats` 后调用 `RenderStatsAggregator::push(stats)`；预算由集成方配置 `PerfBudget::new(...)` 或 `PerfBudget::uniform(...)`。
- 帧时间序列独立接线：由帧呈现/观测时间源提供单调微秒时间戳，调用 `FrameTimeSeries::push(seq, time_us)`；不得把 `layout_us + paint_us + present_us` 或任何提交/CPU 耗时填入 `time_us`。
- 如需帧率展示，调用方只能基于 `FrameSeriesSummary.intervals` 中验证过的时间戳间隔自行推导；本模块不输出 FPS 字段，避免把提交耗时误当实际 FPS。
- JSON 可直接用于诊断日志或性能面板；schema 版本分别为 `cairn-ui.render_stats.v1` 与 `cairn-ui.frame_timeseries.v1`。

## 契约阻塞

无。`contracts/types.mbt` 的 `RenderStats { seq, layout_us, paint_us, present_us }` 已满足需求，未修改公共契约。
