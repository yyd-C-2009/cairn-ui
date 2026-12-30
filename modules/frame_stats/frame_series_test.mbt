///|
fn push_ok(
  series : @frame_stats.FrameTimeSeries,
  seq : Int64,
  time_us : Int64,
) -> Unit raise {
  match series.push(seq, time_us) {
    Ok(_) => ()
    Err(_) => assert_true(false)
  }
}

///|
fn require_intervals(
  stats : @frame_stats.FrameIntervalStats?,
) -> @frame_stats.FrameIntervalStats raise {
  match stats {
    Some(s) => s
    None => {
      assert_true(false)
      {
        count: 0,
        min_us: 0L,
        max_us: 0L,
        sum_us: 0L,
        p50_us: 0L,
        p95_us: 0L,
        p99_us: 0L,
      }
    }
  }
}

///|
test "empty frame series is explicit and does not crash" {
  let series = @frame_stats.FrameTimeSeries::new()
  assert_eq(series.frame_count(), 0)
  let summary = series.analyze()
  assert_eq(summary.frame_count, 0)
  assert_eq(summary.first_seq, None)
  assert_eq(summary.last_seq, None)
  assert_eq(summary.out_of_order_arrivals, 0)
  assert_eq(summary.missing_frame_count, 0L)
  assert_eq(summary.gaps.length(), 0)
  assert_eq(summary.non_monotonic_count, 0)
  assert_true(summary.intervals is None)
  let expected = "{\"schema\":\"cairn-ui.frame_timeseries.v1\",\"frame_count\":0,\"first_seq\":null,\"last_seq\":null,\"out_of_order_arrivals\":0,\"missing_frame_count\":0,\"gaps\":[],\"non_monotonic_count\":0,\"intervals_us\":null,\"measurement\":\"frame_timestamp_intervals\"}"
  assert_eq(summary.to_json(), expected)
  assert_eq(series.to_json(), expected)
}

///|
test "single frame has no interval sample" {
  let series = @frame_stats.FrameTimeSeries::new()
  push_ok(series, 3L, 1_000_000L)
  assert_eq(series.frame_count(), 1)
  assert_eq(series.contains(3L), true)
  assert_eq(series.time_of(3L), Some(1_000_000L))
  assert_eq(series.time_of(4L), None)
  let summary = series.analyze()
  assert_eq(summary.frame_count, 1)
  assert_eq(summary.first_seq, Some(3L))
  assert_eq(summary.last_seq, Some(3L))
  assert_eq(summary.missing_frame_count, 0L)
  assert_eq(summary.non_monotonic_count, 0)
  assert_true(summary.intervals is None)
  assert_true(summary.to_json().contains("\"intervals_us\":null"))
}

///|
test "frame interval stats and JSON exact values" {
  let series = @frame_stats.FrameTimeSeries::new()
  push_ok(series, 1L, 1000L)
  push_ok(series, 2L, 2000L)
  push_ok(series, 3L, 4000L)
  let summary = series.analyze()
  assert_eq(summary.frame_count, 3)
  assert_eq(summary.first_seq, Some(1L))
  assert_eq(summary.last_seq, Some(3L))
  assert_eq(summary.missing_frame_count, 0L)
  assert_eq(summary.gaps.length(), 0)
  assert_eq(summary.non_monotonic_count, 0)
  let intervals = require_intervals(summary.intervals)
  assert_eq(intervals.count, 2)
  assert_eq(intervals.min_us, 1000L)
  assert_eq(intervals.max_us, 2000L)
  assert_eq(intervals.sum_us, 3000L)
  assert_eq(intervals.p50_us, 1000L)
  assert_eq(intervals.p95_us, 2000L)
  assert_eq(intervals.p99_us, 2000L)
  let expected = "{\"schema\":\"cairn-ui.frame_timeseries.v1\",\"frame_count\":3,\"first_seq\":1,\"last_seq\":3,\"out_of_order_arrivals\":0,\"missing_frame_count\":0,\"gaps\":[],\"non_monotonic_count\":0,\"intervals_us\":{\"count\":2,\"min_us\":1000,\"max_us\":2000,\"sum_us\":3000,\"p50_us\":1000,\"p95_us\":2000,\"p99_us\":2000},\"measurement\":\"frame_timestamp_intervals\"}"
  assert_eq(summary.to_json(), expected)
}

///|
test "frame interval nearest-rank P50/P95/P99 exact on 19 intervals" {
  let series = @frame_stats.FrameTimeSeries::new()
  let mut time = 1000L
  push_ok(series, 1L, time)
  let mut seq = 2L
  while seq <= 20L {
    time = time + (seq - 1L) * 1000L
    push_ok(series, seq, time)
    seq = seq + 1L
  }
  let summary = series.analyze()
  assert_eq(summary.frame_count, 20)
  let intervals = require_intervals(summary.intervals)
  assert_eq(intervals.count, 19)
  assert_eq(intervals.min_us, 1000L)
  assert_eq(intervals.max_us, 19000L)
  assert_eq(intervals.sum_us, 190000L)
  assert_eq(intervals.p50_us, 10000L)
  assert_eq(intervals.p95_us, 19000L)
  assert_eq(intervals.p99_us, 19000L)
}

///|
test "out-of-order arrivals are counted and sorted by frame seq" {
  let series = @frame_stats.FrameTimeSeries::new()
  push_ok(series, 4L, 1_048_000L)
  push_ok(series, 2L, 1_016_000L)
  push_ok(series, 1L, 1_000_000L)
  push_ok(series, 3L, 1_032_000L)
  let samples = series.sorted_samples()
  assert_eq(samples.length(), 4)
  assert_eq(samples[0].seq, 1L)
  assert_eq(samples[1].seq, 2L)
  assert_eq(samples[2].seq, 3L)
  assert_eq(samples[3].seq, 4L)
  let summary = series.analyze()
  assert_eq(summary.frame_count, 4)
  assert_eq(summary.first_seq, Some(1L))
  assert_eq(summary.last_seq, Some(4L))
  assert_eq(summary.out_of_order_arrivals, 3)
  assert_eq(summary.missing_frame_count, 0L)
  assert_eq(summary.gaps.length(), 0)
  let intervals = require_intervals(summary.intervals)
  assert_eq(intervals.count, 3)
  assert_eq(intervals.min_us, 16000L)
  assert_eq(intervals.max_us, 16000L)
  assert_eq(intervals.sum_us, 48000L)
  assert_eq(intervals.p50_us, 16000L)
  assert_eq(intervals.p95_us, 16000L)
  assert_eq(intervals.p99_us, 16000L)
}

///|
test "missing frames are reported as gaps and excluded from intervals" {
  let series = @frame_stats.FrameTimeSeries::new()
  push_ok(series, 1L, 1000L)
  push_ok(series, 2L, 16000L)
  push_ok(series, 4L, 48000L)
  push_ok(series, 5L, 64000L)
  let summary = series.analyze()
  assert_eq(summary.frame_count, 4)
  assert_eq(summary.first_seq, Some(1L))
  assert_eq(summary.last_seq, Some(5L))
  assert_eq(summary.missing_frame_count, 1L)
  assert_eq(summary.gaps.length(), 1)
  let gap = summary.gaps[0]
  assert_eq(gap.after_seq, 2L)
  assert_eq(gap.next_seq, 4L)
  assert_eq(gap.missing_count, 1L)
  assert_eq(gap.span_us, 32000L)
  assert_eq(summary.non_monotonic_count, 0)
  let intervals = require_intervals(summary.intervals)
  // Only 1->2 and 4->5 are consecutive; the 2->4 span is not an interval sample.
  assert_eq(intervals.count, 2)
  assert_eq(intervals.min_us, 15000L)
  assert_eq(intervals.max_us, 16000L)
  assert_eq(intervals.sum_us, 31000L)
  assert_eq(intervals.p50_us, 15000L)
  assert_eq(intervals.p95_us, 16000L)
  assert_eq(intervals.p99_us, 16000L)
  let json = summary.to_json()
  assert_true(
    json.contains(
      "\"gaps\":[{\"after_seq\":2,\"next_seq\":4,\"missing_count\":1,\"span_us\":32000}]",
    ),
  )
  assert_true(json.contains("\"missing_frame_count\":1"))
  assert_true(json.contains("\"intervals_us\":{\"count\":2"))
}

///|
test "multiple gaps and recorded range starting after seq 1" {
  let series = @frame_stats.FrameTimeSeries::new()
  push_ok(series, 2L, 1000L)
  push_ok(series, 5L, 4000L)
  push_ok(series, 6L, 5000L)
  push_ok(series, 9L, 9000L)
  let summary = series.analyze()
  assert_eq(summary.frame_count, 4)
  assert_eq(summary.first_seq, Some(2L))
  assert_eq(summary.last_seq, Some(9L))
  assert_eq(summary.missing_frame_count, 4L)
  assert_eq(summary.gaps.length(), 2)
  assert_eq(summary.gaps[0].after_seq, 2L)
  assert_eq(summary.gaps[0].next_seq, 5L)
  assert_eq(summary.gaps[0].missing_count, 2L)
  assert_eq(summary.gaps[0].span_us, 3000L)
  assert_eq(summary.gaps[1].after_seq, 6L)
  assert_eq(summary.gaps[1].next_seq, 9L)
  assert_eq(summary.gaps[1].missing_count, 2L)
  assert_eq(summary.gaps[1].span_us, 4000L)
  let intervals = require_intervals(summary.intervals)
  assert_eq(intervals.count, 1)
  assert_eq(intervals.p50_us, 1000L)
  assert_eq(intervals.p95_us, 1000L)
  assert_eq(intervals.p99_us, 1000L)
}

///|
test "duplicate and negative frame seq are rejected" {
  let series = @frame_stats.FrameTimeSeries::new()
  push_ok(series, 1L, 100L)
  assert_eq(series.frame_count(), 1)
  assert_true(series.push(1L, 200L) is Err(_))
  // Existing entry is preserved on duplicate rejection.
  assert_eq(series.time_of(1L), Some(100L))
  assert_eq(series.frame_count(), 1)
  assert_true(series.push(-5L, 300L) is Err(_))
  assert_eq(series.frame_count(), 1)
  assert_eq(series.analyze().out_of_order_arrivals, 0)
  // Sequence 0 is accepted as a valid starting frame number.
  assert_true(series.push(0L, 0L) is Ok(_))
  assert_eq(series.frame_count(), 2)
  assert_eq(series.analyze().first_seq, Some(0L))
}

///|
test "non-monotonic timestamps are counted and skipped" {
  let series = @frame_stats.FrameTimeSeries::new()
  push_ok(series, 1L, 5000L)
  push_ok(series, 2L, 4000L)
  push_ok(series, 3L, 4500L)
  let summary = series.analyze()
  assert_eq(summary.frame_count, 3)
  assert_eq(summary.non_monotonic_count, 1)
  let intervals = require_intervals(summary.intervals)
  assert_eq(intervals.count, 1)
  assert_eq(intervals.p50_us, 500L)
  assert_eq(intervals.p95_us, 500L)
  assert_eq(intervals.p99_us, 500L)
}

///|
test "frame series reset clears frames and counters" {
  let series = @frame_stats.FrameTimeSeries::new()
  push_ok(series, 2L, 2000L)
  push_ok(series, 1L, 1000L)
  assert_eq(series.analyze().out_of_order_arrivals, 1)
  series.reset()
  assert_eq(series.frame_count(), 0)
  assert_eq(series.contains(1L), false)
  let summary = series.analyze()
  assert_eq(summary.frame_count, 0)
  assert_eq(summary.first_seq, None)
  assert_eq(summary.out_of_order_arrivals, 0)
  assert_true(summary.intervals is None)
  push_ok(series, 1L, 500L)
  assert_eq(series.frame_count(), 1)
}

///|
test "frame series JSON has no FPS fields and intervals use timestamps" {
  let stats_agg = @frame_stats.RenderStatsAggregator::with_uniform_budget(100000L)
  // Submit/stage work is 9000us...
  stats_agg.push(sample_stats(1L, 1000L, 2000L, 6000L))
  stats_agg.push(sample_stats(2L, 1000L, 2000L, 6000L))
  let stats_summary = stats_agg.summarize()
  let stats_json = stats_summary.to_json()
  assert_false(stats_json.contains("fps"))
  assert_false(stats_json.contains("frame_rate"))
  assert_eq(require_phase(stats_summary.work).p50_us, 9000L)
  // ...while the independent timestamp series says 16000us between frames.
  let series = @frame_stats.FrameTimeSeries::new()
  push_ok(series, 1L, 1_000_000L)
  push_ok(series, 2L, 1_016_000L)
  let frame_summary = series.analyze()
  let intervals = require_intervals(frame_summary.intervals)
  assert_eq(intervals.p50_us, 16000L)
  assert_eq(intervals.p95_us, 16000L)
  assert_eq(intervals.p99_us, 16000L)
  let frame_json = frame_summary.to_json()
  assert_false(frame_json.contains("fps"))
  assert_false(frame_json.contains("frame_rate"))
  assert_true(
    frame_json.contains("\"measurement\":\"frame_timestamp_intervals\""),
  )
}
