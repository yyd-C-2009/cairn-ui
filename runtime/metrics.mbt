// Frame timing metrics: wraps frame_stats aggregator and frame time series,
// plus runtime-observable input/submit phase timings and queue counters.

///|
fn phase_json(values : Array[Int64]) -> String {
  let n = values.length()
  if n == 0 {
    return "{\"count\":0,\"min_us\":null,\"max_us\":null,\"p50_us\":null,\"p95_us\":null,\"p99_us\":null}"
  }
  let mut min_v = values[0]
  let mut max_v = values[0]
  let mut sum_v = 0L
  for v in values {
    if v < min_v {
      min_v = v
    }
    if v > max_v {
      max_v = v
    }
    sum_v = sum_v + v
  }
  let p50 = match @frame_stats.quantile_nearest_rank(values, 50) {
    Some(v) => v
    None => 0L
  }
  let p95 = match @frame_stats.quantile_nearest_rank(values, 95) {
    Some(v) => v
    None => 0L
  }
  let p99 = match @frame_stats.quantile_nearest_rank(values, 99) {
    Some(v) => v
    None => 0L
  }
  "{\"count\":" + n.to_string() + ",\"min_us\":" + min_v.to_string() +
  ",\"max_us\":" + max_v.to_string() + ",\"sum_us\":" + sum_v.to_string() +
  ",\"p50_us\":" + p50.to_string() + ",\"p95_us\":" + p95.to_string() +
  ",\"p99_us\":" + p99.to_string() + "}"
}

///|
/// Runtime metrics collector. `render_stats` aggregates layout/paint/present
/// timings from RenderStats; `frame_series` records producer frame timestamps
/// independently. Input and serialized-frame submission timings are stored as
/// separate observable phases. No FPS is derived from submit/present timing.
#warnings("-pub_struct_all_private")
pub struct RuntimeMetrics {
  priv agg : @frame_stats.RenderStatsAggregator
  priv frames : @frame_stats.FrameTimeSeries
  priv input_us : Array[Int64]
  priv build_us : Array[Int64]
  priv submit_us : Array[Int64]
  priv mut queue_submitted : Int64
  priv mut queue_completed : Int64
  priv mut queue_replaced : Int64
  priv mut checksum_mismatches : Int64
  priv mut last_payload_bytes : Int32
}

///|
pub fn RuntimeMetrics::new(budget_us : Int64) -> RuntimeMetrics {
  let budget = @frame_stats.PerfBudget::uniform(budget_us)
  let agg = @frame_stats.RenderStatsAggregator::new(budget)
  agg.set_label("cairn-ui desktop runtime")
  {
    agg,
    frames: @frame_stats.FrameTimeSeries::new(),
    input_us: [],
    build_us: [],
    submit_us: [],
    queue_submitted: 0L,
    queue_completed: 0L,
    queue_replaced: 0L,
    checksum_mismatches: 0L,
    last_payload_bytes: 0,
  }
}

///|
pub fn RuntimeMetrics::record_frame(
  self : RuntimeMetrics,
  stats : @c.RenderStats,
  timestamp_us : Int64,
) -> Unit {
  self.agg.push(stats)
  ignore(self.frames.push(stats.seq, timestamp_us))
}

///|
pub fn RuntimeMetrics::record_input_us(self : RuntimeMetrics, us : Int64) -> Unit {
  self.input_us.push(if us >= 0L { us } else { 0L })
}

///|
pub fn RuntimeMetrics::record_scene_build_us(self : RuntimeMetrics, us : Int64) -> Unit {
  self.build_us.push(if us >= 0L { us } else { 0L })
}

///|
pub fn RuntimeMetrics::record_submit_us(self : RuntimeMetrics, us : Int64) -> Unit {
  self.submit_us.push(if us >= 0L { us } else { 0L })
}

///|
pub fn RuntimeMetrics::record_queue(
  self : RuntimeMetrics,
  submitted : Int64,
  completed : Int64,
  replaced : Int64,
  checksum_mismatches : Int64,
  last_payload_bytes : Int32,
) -> Unit {
  self.queue_submitted = submitted
  self.queue_completed = completed
  self.queue_replaced = replaced
  self.checksum_mismatches = checksum_mismatches
  self.last_payload_bytes = last_payload_bytes
}

///|
pub fn RuntimeMetrics::sample_count(self : RuntimeMetrics) -> Int32 {
  self.agg.sample_count()
}

///|
pub fn RuntimeMetrics::frame_count(self : RuntimeMetrics) -> Int32 {
  self.frames.frame_count()
}

///|
pub fn RuntimeMetrics::input_sample_count(self : RuntimeMetrics) -> Int32 {
  self.input_us.length()
}

///|
pub fn RuntimeMetrics::build_sample_count(self : RuntimeMetrics) -> Int32 {
  self.build_us.length()
}

///|
pub fn RuntimeMetrics::submit_sample_count(self : RuntimeMetrics) -> Int32 {
  self.submit_us.length()
}

///|
pub fn RuntimeMetrics::checksum_mismatches(self : RuntimeMetrics) -> Int64 {
  self.checksum_mismatches
}

///|
pub fn RuntimeMetrics::summary(self : RuntimeMetrics) -> @frame_stats.RenderStatsSummary {
  self.agg.summarize()
}

///|
pub fn RuntimeMetrics::frame_series_summary(self : RuntimeMetrics) -> @frame_stats.FrameSeriesSummary {
  self.frames.analyze()
}

///|
pub fn RuntimeMetrics::render_summary_json(self : RuntimeMetrics) -> String {
  self.agg.summarize().to_json()
}

///|
pub fn RuntimeMetrics::frame_series_json(self : RuntimeMetrics) -> String {
  self.frames.to_json()
}

///|
pub fn RuntimeMetrics::input_phase_json(self : RuntimeMetrics) -> String {
  phase_json(self.input_us)
}

///|
pub fn RuntimeMetrics::build_phase_json(self : RuntimeMetrics) -> String {
  phase_json(self.build_us)
}

///|
pub fn RuntimeMetrics::submit_phase_json(self : RuntimeMetrics) -> String {
  phase_json(self.submit_us)
}

///|
pub fn RuntimeMetrics::to_json(self : RuntimeMetrics) -> String {
  let render_json = self.agg.summarize().to_json()
  let series_json = self.frames.to_json()
  let queue_json = "{\"submitted\":" + self.queue_submitted.to_string() +
    ",\"completed\":" + self.queue_completed.to_string() +
    ",\"replaced\":" + self.queue_replaced.to_string() +
    ",\"checksum_mismatches\":" + self.checksum_mismatches.to_string() +
    ",\"last_payload_bytes\":" + self.last_payload_bytes.to_string() + "}"
  "{\"schema\":\"cairn-ui.runtime_metrics.v1\",\"render_stats\":" +
  render_json + ",\"frame_series\":" + series_json +
  ",\"input_phase\":" + self.input_phase_json() +
  ",\"scene_build_phase\":" + self.build_phase_json() +
  ",\"submit_phase\":" + self.submit_phase_json() +
  ",\"queue\":" + queue_json +
  ",\"notes\":\"render_stats records renderer-reported stage timings; frame_series records producer frame timestamps; display frame rate is not derived from present or submit intervals\"}"
}

///|
pub fn RuntimeMetrics::reset(self : RuntimeMetrics) -> Unit {
  self.agg.reset()
  self.frames.reset()
  self.input_us.clear()
  self.build_us.clear()
  self.submit_us.clear()
}
