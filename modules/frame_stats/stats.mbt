///|
/// Nearest-rank (0-based) array index for `n` sorted samples and an integer
/// percentile in `[1, 100]`.
///
/// Formula: `rank = ceil(percentile * n / 100)` (1-based),
/// `index = rank - 1` (0-based). Integer arithmetic
/// `(percentile * n + 99) / 100` computes the ceiling exactly without floating
/// point rounding.
///
/// Returns `None` for an empty sample set (`n <= 0`) or an out-of-range
/// percentile instead of crashing.
pub fn nearest_rank_index(n : Int32, percentile : Int32) -> Int32? {
  if n <= 0 || percentile < 1 || percentile > 100 {
    return None
  }
  let n64 = n.to_int64()
  let p64 = percentile.to_int64()
  let rank = (p64 * n64 + 99L) / 100L
  Some((rank - 1L).to_int())
}

///|
/// Nearest-rank quantile over an ascending-sorted array. Returns `None` when
/// the array is empty or the percentile is outside `[1, 100]`.
pub fn quantile_nearest_rank_sorted(
  sorted : Array[Int64],
  percentile : Int32,
) -> Int64? {
  match nearest_rank_index(sorted.length(), percentile) {
    None => None
    Some(index) => Some(sorted[index])
  }
}

///|
/// Nearest-rank quantile over unsorted samples (the input is not modified).
/// Returns `None` when the array is empty or the percentile is outside
/// `[1, 100]`.
pub fn quantile_nearest_rank(
  values : Array[Int64],
  percentile : Int32,
) -> Int64? {
  let sorted : Array[Int64] = []
  for value in values {
    sorted.push(value)
  }
  sorted.sort()
  quantile_nearest_rank_sorted(sorted, percentile)
}

///|
fn nearest_rank_or_zero(sorted : Array[Int64], percentile : Int32) -> Int64 {
  match quantile_nearest_rank_sorted(sorted, percentile) {
    Some(value) => value
    None => 0L
  }
}

///|
/// Configurable per-metric budget thresholds in microseconds.
///
/// A sample is over budget for a metric when `value_us > budget_us` (strictly
/// greater). `work_us` is the per-sample sum `layout_us + paint_us +
/// present_us`, i.e. renderer-reported stage work, not a frame interval.
pub(all) struct PerfBudget {
  layout_us : Int64
  paint_us : Int64
  present_us : Int64
  work_us : Int64
}

///|
pub fn PerfBudget::new(
  layout_us : Int64,
  paint_us : Int64,
  present_us : Int64,
  work_us : Int64,
) -> PerfBudget {
  { layout_us, paint_us, present_us, work_us, }
}

///|
/// Applies the same microsecond threshold to each phase and to total work.
pub fn PerfBudget::uniform(budget_us : Int64) -> PerfBudget {
  {
    layout_us: budget_us,
    paint_us: budget_us,
    present_us: budget_us,
    work_us: budget_us,
  }
}

///|
/// Summary of one microsecond-valued series: sample count, min/max/sum,
/// nearest-rank P50/P95/P99, and over-budget count/ratio/percent.
pub(all) struct PhaseStats {
  count : Int32
  min_us : Int64
  max_us : Int64
  sum_us : Int64
  p50_us : Int64
  p95_us : Int64
  p99_us : Int64
  over_budget_count : Int32
  over_budget_ratio : Double
  over_budget_percent : Double
}

///|
fn summarize_phase(values : Array[Int64], budget_us : Int64) -> PhaseStats? {
  let n = values.length()
  if n == 0 {
    return None
  }
  let sorted : Array[Int64] = []
  for value in values {
    sorted.push(value)
  }
  sorted.sort()
  let mut sum_us = 0L
  let mut over_budget_count = 0
  for value in sorted {
    sum_us = sum_us + value
    if value > budget_us {
      over_budget_count = over_budget_count + 1
    }
  }
  let n_double = n.to_double()
  let over_budget_double = over_budget_count.to_double()
  Some({
    count: n,
    min_us: sorted[0],
    max_us: sorted[n - 1],
    sum_us,
    p50_us: nearest_rank_or_zero(sorted, 50),
    p95_us: nearest_rank_or_zero(sorted, 95),
    p99_us: nearest_rank_or_zero(sorted, 99),
    over_budget_count,
    over_budget_ratio: over_budget_double / n_double,
    over_budget_percent: over_budget_double / n_double * 100.0,
  })
}

///|
/// Aggregated statistics over a batch of renderer samples.
///
/// `layout`, `paint`, `present` summarize the matching fields of
/// `@c.RenderStats`. `work` summarizes `layout_us + paint_us + present_us` per
/// sample. These are renderer-reported stage durations; they are explicitly
/// not frame intervals and no FPS value is derived from them.
///
/// When `sample_count == 0`, all four phase summaries are `None`.
pub(all) struct RenderStatsSummary {
  label : String
  sample_count : Int32
  budget : PerfBudget
  layout : PhaseStats?
  paint : PhaseStats?
  present : PhaseStats?
  work : PhaseStats?
}

///|
pub fn RenderStatsSummary::is_empty(self : RenderStatsSummary) -> Bool {
  self.sample_count == 0
}

///|
/// Writes one phase summary as a JSON object, or `null` for an empty phase.
fn write_phase_json(sb : StringBuilder, stats : PhaseStats?) -> Unit {
  match stats {
    None => sb.write_string("null")
    Some(s) => {
      sb.write_string("{\"count\":")
      sb.write_string(s.count.to_string())
      sb.write_string(",\"min_us\":")
      sb.write_string(s.min_us.to_string())
      sb.write_string(",\"max_us\":")
      sb.write_string(s.max_us.to_string())
      sb.write_string(",\"sum_us\":")
      sb.write_string(s.sum_us.to_string())
      sb.write_string(",\"p50_us\":")
      sb.write_string(s.p50_us.to_string())
      sb.write_string(",\"p95_us\":")
      sb.write_string(s.p95_us.to_string())
      sb.write_string(",\"p99_us\":")
      sb.write_string(s.p99_us.to_string())
      sb.write_string(",\"over_budget_count\":")
      sb.write_string(s.over_budget_count.to_string())
      sb.write_string(",\"over_budget_ratio\":")
      sb.write_string(format_ratio_fixed6(s.over_budget_count, s.count))
      sb.write_string(",\"over_budget_percent\":")
      sb.write_string(format_percent_fixed2(s.over_budget_count, s.count))
      sb.write_string("}")
    }
  }
}

///|
/// Stable JSON encoding of a summary.
///
/// Field order is fixed, integers are plain decimal, ratios use six fixed
/// decimals, and percentages use two fixed decimals. Empty phases encode as
/// `null`. No `fps` or frame-rate field exists by design: stage durations are
/// renderer work measurements, not frame intervals.
pub fn RenderStatsSummary::to_json(self : RenderStatsSummary) -> String {
  let sb = StringBuilder()
  sb.write_string("{\"schema\":\"cairn-ui.render_stats.v1\",\"label\":\"")
  sb.write_string(json_escape(self.label))
  sb.write_string("\",\"sample_count\":")
  sb.write_string(self.sample_count.to_string())
  sb.write_string(",\"budget_us\":{\"layout_us\":")
  sb.write_string(self.budget.layout_us.to_string())
  sb.write_string(",\"paint_us\":")
  sb.write_string(self.budget.paint_us.to_string())
  sb.write_string(",\"present_us\":")
  sb.write_string(self.budget.present_us.to_string())
  sb.write_string(",\"work_us\":")
  sb.write_string(self.budget.work_us.to_string())
  sb.write_string("},\"layout\":")
  write_phase_json(sb, self.layout)
  sb.write_string(",\"paint\":")
  write_phase_json(sb, self.paint)
  sb.write_string(",\"present\":")
  write_phase_json(sb, self.present)
  sb.write_string(",\"work\":")
  write_phase_json(sb, self.work)
  sb.write_string(
    ",\"note\":\"durations are renderer-reported stage timings; frame rate is not derived from submit time\"}",
  )
  sb.to_string()
}

///|
pub fn render_stats_summary_json(summary : RenderStatsSummary) -> String {
  summary.to_json()
}

///|
/// Incremental aggregator for `@c.RenderStats` samples.
///
/// Input order does not matter: quantiles sort a copy of the samples during
/// `summarize`. Sequence numbers are accepted as-is; frame ordering and gap
/// detection belong to `FrameTimeSeries` in `frame_series.mbt`.
struct RenderStatsAggregator {
  layout_values : Array[Int64]
  paint_values : Array[Int64]
  present_values : Array[Int64]
  work_values : Array[Int64]
  mut budget : PerfBudget
  mut label : String
}

///|
pub fn RenderStatsAggregator::new(budget : PerfBudget) -> RenderStatsAggregator {
  {
    layout_values: [],
    paint_values: [],
    present_values: [],
    work_values: [],
    budget,
    label: "render",
  }
}

///|
pub fn RenderStatsAggregator::with_uniform_budget(
  budget_us : Int64,
) -> RenderStatsAggregator {
  RenderStatsAggregator::new(PerfBudget::uniform(budget_us))
}

///|
pub fn RenderStatsAggregator::set_label(
  self : RenderStatsAggregator,
  label : String,
) -> Unit {
  self.label = label
}

///|
pub fn RenderStatsAggregator::set_budget(
  self : RenderStatsAggregator,
  budget : PerfBudget,
) -> Unit {
  self.budget = budget
}

///|
/// Records one sample. Stage durations are kept as reported; the derived work
/// total is `layout_us + paint_us + present_us`.
pub fn RenderStatsAggregator::push(
  self : RenderStatsAggregator,
  stats : @c.RenderStats,
) -> Unit {
  self.layout_values.push(stats.layout_us)
  self.paint_values.push(stats.paint_us)
  self.present_values.push(stats.present_us)
  self.work_values.push(stats.layout_us + stats.paint_us + stats.present_us)
}

///|
pub fn RenderStatsAggregator::push_many(
  self : RenderStatsAggregator,
  samples : Array[@c.RenderStats],
) -> Unit {
  for sample in samples {
    self.push(sample)
  }
}

///|
pub fn RenderStatsAggregator::reset(self : RenderStatsAggregator) -> Unit {
  self.layout_values.clear()
  self.paint_values.clear()
  self.present_values.clear()
  self.work_values.clear()
}

///|
pub fn RenderStatsAggregator::sample_count(
  self : RenderStatsAggregator,
) -> Int32 {
  self.layout_values.length()
}

///|
pub fn RenderStatsAggregator::summarize(
  self : RenderStatsAggregator,
) -> RenderStatsSummary {
  let count = self.layout_values.length()
  {
    label: self.label,
    sample_count: count,
    budget: self.budget,
    layout: summarize_phase(self.layout_values, self.budget.layout_us),
    paint: summarize_phase(self.paint_values, self.budget.paint_us),
    present: summarize_phase(self.present_values, self.budget.present_us),
    work: summarize_phase(self.work_values, self.budget.work_us),
  }
}

///|
/// One-shot aggregation of an array of samples.
pub fn summarize_render_stats(
  samples : Array[@c.RenderStats],
  budget : PerfBudget,
) -> RenderStatsSummary {
  let aggregator = RenderStatsAggregator::new(budget)
  aggregator.push_many(samples)
  aggregator.summarize()
}
