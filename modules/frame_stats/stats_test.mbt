///|
fn sample_stats(
  seq : Int64,
  layout_us : Int64,
  paint_us : Int64,
  present_us : Int64,
) -> @c.RenderStats {
  { seq, layout_us, paint_us, present_us, }
}

///|
fn require_phase(stats : @frame_stats.PhaseStats?) -> @frame_stats.PhaseStats raise {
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
        over_budget_count: 0,
        over_budget_ratio: 0.0,
        over_budget_percent: 0.0,
      }
    }
  }
}

///|
test "@frame_stats.nearest_rank_index exact formula and invalid inputs" {
  assert_eq(@frame_stats.nearest_rank_index(0, 50), None)
  assert_eq(@frame_stats.nearest_rank_index(-3, 50), None)
  assert_eq(@frame_stats.nearest_rank_index(10, 0), None)
  assert_eq(@frame_stats.nearest_rank_index(10, 101), None)
  assert_eq(@frame_stats.nearest_rank_index(1, 50), Some(0))
  assert_eq(@frame_stats.nearest_rank_index(1, 95), Some(0))
  assert_eq(@frame_stats.nearest_rank_index(1, 99), Some(0))
  assert_eq(@frame_stats.nearest_rank_index(2, 50), Some(0))
  assert_eq(@frame_stats.nearest_rank_index(2, 95), Some(1))
  assert_eq(@frame_stats.nearest_rank_index(2, 99), Some(1))
  assert_eq(@frame_stats.nearest_rank_index(3, 50), Some(1))
  assert_eq(@frame_stats.nearest_rank_index(3, 95), Some(2))
  assert_eq(@frame_stats.nearest_rank_index(4, 50), Some(1))
  assert_eq(@frame_stats.nearest_rank_index(4, 95), Some(3))
  assert_eq(@frame_stats.nearest_rank_index(10, 50), Some(4))
  assert_eq(@frame_stats.nearest_rank_index(10, 95), Some(9))
  assert_eq(@frame_stats.nearest_rank_index(10, 99), Some(9))
  assert_eq(@frame_stats.nearest_rank_index(20, 50), Some(9))
  assert_eq(@frame_stats.nearest_rank_index(20, 95), Some(18))
  assert_eq(@frame_stats.nearest_rank_index(20, 99), Some(19))
  assert_eq(@frame_stats.nearest_rank_index(100, 50), Some(49))
  assert_eq(@frame_stats.nearest_rank_index(100, 95), Some(94))
  assert_eq(@frame_stats.nearest_rank_index(100, 99), Some(98))
  assert_eq(@frame_stats.nearest_rank_index(7, 100), Some(6))
}

///|
test "nearest_rank_quantile empty and invalid percentiles return None" {
  let empty : Array[Int64] = []
  assert_eq(@frame_stats.quantile_nearest_rank(empty, 50), None)
  assert_eq(@frame_stats.quantile_nearest_rank(empty, 95), None)
  assert_eq(@frame_stats.quantile_nearest_rank(empty, 99), None)
  assert_eq(@frame_stats.quantile_nearest_rank_sorted(empty, 50), None)
  let values : Array[Int64] = [1L, 2L, 3L]
  assert_eq(@frame_stats.quantile_nearest_rank(values, 0), None)
  assert_eq(@frame_stats.quantile_nearest_rank(values, 101), None)
  assert_eq(@frame_stats.quantile_nearest_rank(values, -5), None)
}

///|
test "nearest_rank_quantile P50/P95/P99 exact on 1..10" {
  let values : Array[Int64] = [1L, 2L, 3L, 4L, 5L, 6L, 7L, 8L, 9L, 10L]
  assert_eq(@frame_stats.quantile_nearest_rank(values, 50), Some(5L))
  assert_eq(@frame_stats.quantile_nearest_rank(values, 95), Some(10L))
  assert_eq(@frame_stats.quantile_nearest_rank(values, 99), Some(10L))
  assert_eq(@frame_stats.quantile_nearest_rank_sorted(values, 50), Some(5L))
  assert_eq(@frame_stats.quantile_nearest_rank_sorted(values, 95), Some(10L))
  assert_eq(@frame_stats.quantile_nearest_rank_sorted(values, 99), Some(10L))
  let single : Array[Int64] = [42L]
  assert_eq(@frame_stats.quantile_nearest_rank(single, 50), Some(42L))
  assert_eq(@frame_stats.quantile_nearest_rank(single, 95), Some(42L))
  assert_eq(@frame_stats.quantile_nearest_rank(single, 99), Some(42L))
}

///|
test "nearest_rank_quantile exact on 1..100 and 20 samples" {
  let values : Array[Int64] = []
  let mut i = 1
  while i <= 100 {
    values.push(i.to_int64())
    i = i + 1
  }
  assert_eq(@frame_stats.quantile_nearest_rank(values, 50), Some(50L))
  assert_eq(@frame_stats.quantile_nearest_rank(values, 95), Some(95L))
  assert_eq(@frame_stats.quantile_nearest_rank(values, 99), Some(99L))
  let first20 : Array[Int64] = []
  let mut j = 1
  while j <= 20 {
    first20.push(j.to_int64())
    j = j + 1
  }
  assert_eq(@frame_stats.quantile_nearest_rank(first20, 50), Some(10L))
  assert_eq(@frame_stats.quantile_nearest_rank(first20, 95), Some(19L))
  assert_eq(@frame_stats.quantile_nearest_rank(first20, 99), Some(20L))
}

///|
test "nearest_rank_quantile duplicates and unsorted input" {
  let duplicates : Array[Int64] = [5L, 100L, 5L, 5L, 5L]
  assert_eq(@frame_stats.quantile_nearest_rank(duplicates, 50), Some(5L))
  assert_eq(@frame_stats.quantile_nearest_rank(duplicates, 95), Some(100L))
  assert_eq(@frame_stats.quantile_nearest_rank(duplicates, 99), Some(100L))
  let unsorted : Array[Int64] = [40L, 10L, 30L, 20L]
  assert_eq(@frame_stats.quantile_nearest_rank(unsorted, 50), Some(20L))
  assert_eq(@frame_stats.quantile_nearest_rank(unsorted, 95), Some(40L))
  assert_eq(@frame_stats.quantile_nearest_rank(unsorted, 99), Some(40L))
  assert_eq(unsorted, [40L, 10L, 30L, 20L])
}

///|
test "empty render stats aggregation is explicit and does not crash" {
  let aggregator = @frame_stats.RenderStatsAggregator::with_uniform_budget(1000L)
  assert_eq(aggregator.sample_count(), 0)
  let summary = aggregator.summarize()
  assert_eq(summary.is_empty(), true)
  assert_eq(summary.sample_count, 0)
  assert_true(summary.layout is None)
  assert_true(summary.paint is None)
  assert_true(summary.present is None)
  assert_true(summary.work is None)
  let expected = "{\"schema\":\"cairn-ui.render_stats.v1\",\"label\":\"render\",\"sample_count\":0,\"budget_us\":{\"layout_us\":1000,\"paint_us\":1000,\"present_us\":1000,\"work_us\":1000},\"layout\":null,\"paint\":null,\"present\":null,\"work\":null,\"note\":\"durations are renderer-reported stage timings; frame rate is not derived from submit time\"}"
  assert_eq(summary.to_json(), expected)
  assert_eq(@frame_stats.render_stats_summary_json(summary), expected)
}

///|
test "single sample exact values and strict budget boundary" {
  let aggregator = @frame_stats.RenderStatsAggregator::new(
    @frame_stats.PerfBudget::new(100L, 250L, 300L, 600L),
  )
  aggregator.push(sample_stats(7L, 100L, 200L, 300L))
  assert_eq(aggregator.sample_count(), 1)
  let summary = aggregator.summarize()
  assert_eq(summary.sample_count, 1)
  let layout = require_phase(summary.layout)
  assert_eq(layout.count, 1)
  assert_eq(layout.min_us, 100L)
  assert_eq(layout.max_us, 100L)
  assert_eq(layout.sum_us, 100L)
  assert_eq(layout.p50_us, 100L)
  assert_eq(layout.p95_us, 100L)
  assert_eq(layout.p99_us, 100L)
  assert_eq(layout.over_budget_count, 0)
  assert_eq(layout.over_budget_ratio, 0.0)
  assert_eq(layout.over_budget_percent, 0.0)
  let paint = require_phase(summary.paint)
  assert_eq(paint.p50_us, 200L)
  assert_eq(paint.over_budget_count, 0)
  let present = require_phase(summary.present)
  assert_eq(present.p50_us, 300L)
  assert_eq(present.over_budget_count, 0)
  let work = require_phase(summary.work)
  assert_eq(work.p50_us, 600L)
  assert_eq(work.over_budget_count, 0)
  assert_true(summary.to_json().contains("\"p50_us\":600"))
}

///|
test "duplicate and unsorted samples aggregate identically" {
  let s1 = sample_stats(1L, 100L, 200L, 300L)
  let s2 = sample_stats(2L, 200L, 400L, 500L)
  let s3 = sample_stats(3L, 300L, 600L, 700L)
  let s4 = sample_stats(4L, 400L, 800L, 900L)
  let budget = @frame_stats.PerfBudget::new(250L, 500L, 650L, 1200L)
  let sorted = @frame_stats.RenderStatsAggregator::new(budget)
  sorted.push_many([s1, s2, s3, s4])
  let shuffled = @frame_stats.RenderStatsAggregator::new(budget)
  shuffled.push_many([s3, s1, s4, s2])
  assert_eq(sorted.summarize().to_json(), shuffled.summarize().to_json())
}

///|
test "duplicate values, unsorted order and over-budget ratio" {
  let aggregator = @frame_stats.RenderStatsAggregator::with_uniform_budget(40L)
  // layout values are [50, 10, 50, 30, 50] in arrival order.
  aggregator.push(sample_stats(5L, 50L, 0L, 0L))
  aggregator.push(sample_stats(2L, 10L, 0L, 0L))
  aggregator.push(sample_stats(4L, 50L, 0L, 0L))
  aggregator.push(sample_stats(1L, 30L, 0L, 0L))
  aggregator.push(sample_stats(3L, 50L, 0L, 0L))
  let summary = aggregator.summarize()
  assert_eq(summary.sample_count, 5)
  let layout = require_phase(summary.layout)
  assert_eq(layout.count, 5)
  assert_eq(layout.min_us, 10L)
  assert_eq(layout.max_us, 50L)
  assert_eq(layout.sum_us, 190L)
  assert_eq(layout.p50_us, 50L)
  assert_eq(layout.p95_us, 50L)
  assert_eq(layout.p99_us, 50L)
  assert_eq(layout.over_budget_count, 3)
  assert_eq(layout.over_budget_ratio, 0.6)
  assert_eq(layout.over_budget_percent, 60.0)
  let work = require_phase(summary.work)
  assert_eq(work.p50_us, 50L)
  assert_eq(work.over_budget_count, 3)
  let json = summary.to_json()
  assert_true(
    json.contains(
      "\"over_budget_count\":3,\"over_budget_ratio\":0.600000,\"over_budget_percent\":60.00",
    ),
  )
}

///|
test "over-budget threshold is strict and ratio formatting is stable" {
  assert_eq(@frame_stats.format_ratio_fixed6(0, 5), "0.000000")
  assert_eq(@frame_stats.format_ratio_fixed6(1, 2), "0.500000")
  assert_eq(@frame_stats.format_ratio_fixed6(1, 3), "0.333333")
  assert_eq(@frame_stats.format_ratio_fixed6(2, 3), "0.666667")
  assert_eq(@frame_stats.format_ratio_fixed6(5, 5), "1.000000")
  assert_eq(@frame_stats.format_ratio_fixed6(1, 0), "0.000000")
  assert_eq(@frame_stats.format_percent_fixed2(0, 5), "0.00")
  assert_eq(@frame_stats.format_percent_fixed2(1, 2), "50.00")
  assert_eq(@frame_stats.format_percent_fixed2(2, 3), "66.67")
  assert_eq(@frame_stats.format_percent_fixed2(3, 3), "100.00")
  assert_eq(@frame_stats.format_percent_fixed2(1, 0), "0.00")
  let aggregator = @frame_stats.RenderStatsAggregator::new(
    @frame_stats.PerfBudget::new(300L, 0L, 0L, 1000L),
  )
  aggregator.push(sample_stats(1L, 100L, 0L, 0L))
  aggregator.push(sample_stats(2L, 200L, 0L, 0L))
  aggregator.push(sample_stats(3L, 300L, 0L, 0L))
  aggregator.push(sample_stats(4L, 400L, 0L, 0L))
  let summary = aggregator.summarize()
  let layout = require_phase(summary.layout)
  // 300 equals the budget and is not over budget; only 400 is over.
  assert_eq(layout.over_budget_count, 1)
  assert_eq(layout.over_budget_ratio, 0.25)
  assert_eq(layout.over_budget_percent, 25.0)
  assert_true(
    summary
    .to_json()
    .contains(
      "\"over_budget_count\":1,\"over_budget_ratio\":0.250000,\"over_budget_percent\":25.00",
    ),
  )
  let work = require_phase(summary.work)
  assert_eq(work.over_budget_count, 0)
}

///|
test "summary JSON exact structure and field values" {
  let aggregator = @frame_stats.RenderStatsAggregator::new(
    @frame_stats.PerfBudget::new(250L, 500L, 650L, 1200L),
  )
  aggregator.push(sample_stats(1L, 100L, 200L, 300L))
  aggregator.push(sample_stats(2L, 200L, 400L, 500L))
  aggregator.push(sample_stats(3L, 300L, 600L, 700L))
  aggregator.push(sample_stats(4L, 400L, 800L, 900L))
  let expected = "{\"schema\":\"cairn-ui.render_stats.v1\",\"label\":\"render\",\"sample_count\":4,\"budget_us\":{\"layout_us\":250,\"paint_us\":500,\"present_us\":650,\"work_us\":1200},\"layout\":{\"count\":4,\"min_us\":100,\"max_us\":400,\"sum_us\":1000,\"p50_us\":200,\"p95_us\":400,\"p99_us\":400,\"over_budget_count\":2,\"over_budget_ratio\":0.500000,\"over_budget_percent\":50.00},\"paint\":{\"count\":4,\"min_us\":200,\"max_us\":800,\"sum_us\":2000,\"p50_us\":400,\"p95_us\":800,\"p99_us\":800,\"over_budget_count\":2,\"over_budget_ratio\":0.500000,\"over_budget_percent\":50.00},\"present\":{\"count\":4,\"min_us\":300,\"max_us\":900,\"sum_us\":2400,\"p50_us\":500,\"p95_us\":900,\"p99_us\":900,\"over_budget_count\":2,\"over_budget_ratio\":0.500000,\"over_budget_percent\":50.00},\"work\":{\"count\":4,\"min_us\":600,\"max_us\":2100,\"sum_us\":5400,\"p50_us\":1100,\"p95_us\":2100,\"p99_us\":2100,\"over_budget_count\":2,\"over_budget_ratio\":0.500000,\"over_budget_percent\":50.00},\"note\":\"durations are renderer-reported stage timings; frame rate is not derived from submit time\"}"
  assert_eq(aggregator.summarize().to_json(), expected)
}

///|
test "@frame_stats.json_escape escapes quotes, slashes, controls and keeps unicode" {
  assert_eq(@frame_stats.json_escape("plain"), "plain")
  assert_eq(@frame_stats.json_escape("a\"b\\c"), "a\\\"b\\\\c")
  assert_eq(@frame_stats.json_escape("line1\nline2\r\tend"), "line1\\nline2\\r\\tend")
  assert_eq(@frame_stats.json_escape("\u{0008}\u{000c}"), "\\b\\f")
  assert_eq(@frame_stats.json_escape("\u{0001}"), "\\u0001")
  assert_eq(@frame_stats.json_escape("\u{001f}"), "\\u001f")
  assert_eq(@frame_stats.json_escape("中文"), "中文")
}

///|
test "summary JSON escapes label and contains no misleading FPS fields" {
  let aggregator = @frame_stats.RenderStatsAggregator::with_uniform_budget(100L)
  aggregator.set_label("帧\"a\\b\n\t\u{0001}")
  aggregator.push(sample_stats(1L, 1000L, 2000L, 6000L))
  let json = aggregator.summarize().to_json()
  assert_true(json.contains("\"label\":\"帧\\\"a\\\\b\\n\\t\\u0001\""))
  assert_false(json.contains("fps"))
  assert_false(json.contains("frame_rate"))
  assert_false(json.contains("\"fps\""))
  // work is the sum of reported stage durations, clearly labelled as such.
  assert_true(json.contains("\"p50_us\":9000"))
  assert_true(json.contains("not derived from submit time"))
}

///|
test "aggregator reset and set_budget" {
  let aggregator = @frame_stats.RenderStatsAggregator::with_uniform_budget(100L)
  aggregator.push(sample_stats(1L, 10L, 20L, 30L))
  assert_eq(aggregator.sample_count(), 1)
  aggregator.reset()
  assert_eq(aggregator.sample_count(), 0)
  assert_eq(aggregator.summarize().is_empty(), true)
  aggregator.set_budget(@frame_stats.PerfBudget::new(5L, 5L, 5L, 5L))
  aggregator.push(sample_stats(2L, 10L, 20L, 30L))
  let summary = aggregator.summarize()
  let layout = require_phase(summary.layout)
  assert_eq(layout.over_budget_count, 1)
  let work = require_phase(summary.work)
  assert_eq(work.over_budget_count, 1)
  assert_eq(summary.budget.layout_us, 5L)
}
