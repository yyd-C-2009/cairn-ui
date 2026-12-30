///|
/// One observed frame on the monotonic microsecond timeline.
///
/// `time_us` is a monotonic timestamp supplied by the producer (for example
/// when a presented frame was observed), not the renderer's stage durations.
pub(all) struct FrameTimeSample {
  seq : Int64
  time_us : Int64
}

///|
/// A gap in the frame sequence between two recorded frames.
///
/// `missing_count = next_seq - after_seq - 1`. `span_us` is the raw timestamp
/// difference `time(next_seq) - time(after_seq)` and covers the missing frames
/// as well, so it is reported separately from consecutive-frame intervals.
pub(all) struct FrameGap {
  after_seq : Int64
  next_seq : Int64
  missing_count : Int64
  span_us : Int64
}

///|
/// Nearest-rank summary of consecutive-frame interval samples (microseconds).
pub(all) struct FrameIntervalStats {
  count : Int32
  min_us : Int64
  max_us : Int64
  sum_us : Int64
  p50_us : Int64
  p95_us : Int64
  p99_us : Int64
}

///|
/// Analysis of an independent frame timestamp series.
///
/// `intervals` contains only pairs of recorded frames whose sequence numbers
/// are strictly consecutive (`next_seq == prev_seq + 1`) and whose timestamps
/// are non-decreasing. Intervals spanning a missing frame are excluded and
/// reported through `gaps`/`missing_frame_count` instead, so their deltas are
/// never mistaken for single-frame durations.
///
/// No frame-rate field is produced: frame rate is intentionally left to the
/// caller to derive from validated interval samples.
pub(all) struct FrameSeriesSummary {
  frame_count : Int32
  first_seq : Int64?
  last_seq : Int64?
  out_of_order_arrivals : Int32
  missing_frame_count : Int64
  gaps : Array[FrameGap]
  non_monotonic_count : Int32
  intervals : FrameIntervalStats?
}

///|
fn nearest_rank_value_or_zero(
  sorted : Array[Int64],
  percentile : Int32,
) -> Int64 {
  match quantile_nearest_rank_sorted(sorted, percentile) {
    Some(value) => value
    None => 0L
  }
}

///|
fn summarize_intervals(values : Array[Int64]) -> FrameIntervalStats? {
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
  for value in sorted {
    sum_us = sum_us + value
  }
  Some({
    count: n,
    min_us: sorted[0],
    max_us: sorted[n - 1],
    sum_us,
    p50_us: nearest_rank_value_or_zero(sorted, 50),
    p95_us: nearest_rank_value_or_zero(sorted, 95),
    p99_us: nearest_rank_value_or_zero(sorted, 99),
  })
}

///|
/// Independent frame timestamp series keyed by frame sequence number.
///
/// Stores monotonic microsecond timestamps only. Duplicate sequence numbers
/// are rejected by `push`; out-of-order arrivals are tracked and sorted during
/// analysis.
struct FrameTimeSeries {
  frames : Map[Int64, Int64]
  mut max_seq_seen : Int64?
  mut out_of_order_arrivals : Int32
}

///|
pub fn FrameTimeSeries::new() -> FrameTimeSeries {
  { frames: Map([]), max_seq_seen: None, out_of_order_arrivals: 0, }
}

///|
/// Clears all recorded frames and arrival-order counters.
pub fn FrameTimeSeries::reset(self : FrameTimeSeries) -> Unit {
  self.frames.clear()
  self.max_seq_seen = None
  self.out_of_order_arrivals = 0
}

///|
/// Records a frame timestamp keyed by frame sequence number.
///
/// Arrival order does not need to match sequence order; out-of-order arrivals
/// are counted and analysis sorts by `seq`. Returns `Err` for a negative
/// sequence number or a duplicate `seq` (the existing entry is preserved).
pub fn FrameTimeSeries::push(
  self : FrameTimeSeries,
  seq : Int64,
  time_us : Int64,
) -> Result[Unit, String] {
  if seq < 0L {
    return Err("frame seq must be non-negative: " + seq.to_string())
  }
  if self.frames.contains(seq) {
    return Err("duplicate frame seq: " + seq.to_string())
  }
  match self.max_seq_seen {
    None => self.max_seq_seen = Some(seq)
    Some(max) => {
      if seq < max {
        self.out_of_order_arrivals = self.out_of_order_arrivals + 1
      }
      if seq > max {
        self.max_seq_seen = Some(seq)
      }
    }
  }
  self.frames.set(seq, time_us)
  Ok(())
}

///|
pub fn FrameTimeSeries::push_sample(
  self : FrameTimeSeries,
  sample : FrameTimeSample,
) -> Result[Unit, String] {
  self.push(sample.seq, sample.time_us)
}

///|
pub fn FrameTimeSeries::frame_count(self : FrameTimeSeries) -> Int32 {
  self.frames.length()
}

///|
pub fn FrameTimeSeries::contains(self : FrameTimeSeries, seq : Int64) -> Bool {
  self.frames.contains(seq)
}

///|
pub fn FrameTimeSeries::time_of(self : FrameTimeSeries, seq : Int64) -> Int64? {
  self.frames.get(seq)
}

///|
/// Returns recorded frames sorted ascending by `seq`.
pub fn FrameTimeSeries::sorted_samples(
  self : FrameTimeSeries,
) -> Array[FrameTimeSample] {
  let entries = self.frames.to_array()
  entries.sort_by(fn(a : (Int64, Int64), b : (Int64, Int64)) -> Int32 {
    if a.0 < b.0 {
      -1
    } else if a.0 > b.0 {
      1
    } else {
      0
    }
  })
  let samples : Array[FrameTimeSample] = []
  for entry in entries {
    samples.push({ seq: entry.0, time_us: entry.1, })
  }
  samples
}

///|
pub fn FrameTimeSeries::analyze(self : FrameTimeSeries) -> FrameSeriesSummary {
  let sorted = self.sorted_samples()
  let n = sorted.length()
  let gaps : Array[FrameGap] = []
  let interval_values : Array[Int64] = []
  let mut non_monotonic_count = 0
  let mut missing_frame_count = 0L
  if n > 0 {
    for i in 1..<n {
      let prev = sorted[i - 1]
      let cur = sorted[i]
      let seq_delta = cur.seq - prev.seq
      let time_delta = cur.time_us - prev.time_us
      if cur.time_us < prev.time_us {
        non_monotonic_count = non_monotonic_count + 1
      }
      if seq_delta > 1L {
        let missing = seq_delta - 1L
        missing_frame_count = missing_frame_count + missing
        gaps.push({
          after_seq: prev.seq,
          next_seq: cur.seq,
          missing_count: missing,
          span_us: time_delta,
        })
      } else if seq_delta == 1L && cur.time_us >= prev.time_us {
        interval_values.push(time_delta)
      }
    }
  }
  let first_seq : Int64? = if n > 0 { Some(sorted[0].seq) } else { None }
  let last_seq : Int64? = if n > 0 { Some(sorted[n - 1].seq) } else { None }
  {
    frame_count: n,
    first_seq,
    last_seq,
    out_of_order_arrivals: self.out_of_order_arrivals,
    missing_frame_count,
    gaps,
    non_monotonic_count,
    intervals: summarize_intervals(interval_values),
  }
}

///|
fn write_optional_int64_json(sb : StringBuilder, value : Int64?) -> Unit {
  match value {
    None => sb.write_string("null")
    Some(v) => sb.write_string(v.to_string())
  }
}

///|
fn write_intervals_json(
  sb : StringBuilder,
  stats : FrameIntervalStats?,
) -> Unit {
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
      sb.write_string("}")
    }
  }
}

///|
/// Stable JSON encoding of a frame-series analysis.
///
/// Field order is fixed. `intervals_us` is `null` when fewer than two
/// consecutive valid frames were recorded. The JSON contains no frame-rate
/// field; consumers derive frame rate only from timestamp-based intervals.
pub fn FrameSeriesSummary::to_json(self : FrameSeriesSummary) -> String {
  let sb = StringBuilder()
  sb.write_string(
    "{\"schema\":\"cairn-ui.frame_timeseries.v1\",\"frame_count\":",
  )
  sb.write_string(self.frame_count.to_string())
  sb.write_string(",\"first_seq\":")
  write_optional_int64_json(sb, self.first_seq)
  sb.write_string(",\"last_seq\":")
  write_optional_int64_json(sb, self.last_seq)
  sb.write_string(",\"out_of_order_arrivals\":")
  sb.write_string(self.out_of_order_arrivals.to_string())
  sb.write_string(",\"missing_frame_count\":")
  sb.write_string(self.missing_frame_count.to_string())
  sb.write_string(",\"gaps\":[")
  let mut first = true
  for gap in self.gaps {
    if !first {
      sb.write_string(",")
    }
    first = false
    sb.write_string("{\"after_seq\":")
    sb.write_string(gap.after_seq.to_string())
    sb.write_string(",\"next_seq\":")
    sb.write_string(gap.next_seq.to_string())
    sb.write_string(",\"missing_count\":")
    sb.write_string(gap.missing_count.to_string())
    sb.write_string(",\"span_us\":")
    sb.write_string(gap.span_us.to_string())
    sb.write_string("}")
  }
  sb.write_string("],\"non_monotonic_count\":")
  sb.write_string(self.non_monotonic_count.to_string())
  sb.write_string(",\"intervals_us\":")
  write_intervals_json(sb, self.intervals)
  sb.write_string(",\"measurement\":\"frame_timestamp_intervals\"}")
  sb.to_string()
}

///|
pub fn FrameTimeSeries::to_json(self : FrameTimeSeries) -> String {
  self.analyze().to_json()
}
