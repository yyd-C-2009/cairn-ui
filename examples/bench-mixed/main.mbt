// bench-mixed: text/formula/chart/editor mixed document in a real native
// resolution window; continuous fixed-speed scroll trajectory; per-frame JSONL
// with input/state/layout/draw/gpu/present phases and display feedback.

///|
extern "C" fn exit(code : Int32) = "exit"

///|
fn bm_arg(args : Array[String], name : String, fallback : String) -> String {
  let mut i = 1
  while i + 1 < args.length() {
    if args[i] == name {
      return args[i + 1]
    }
    i = i + 1
  }
  fallback
}

///|
fn bm_has(args : Array[String], name : String) -> Bool {
  let mut i = 1
  while i < args.length() {
    if args[i] == name {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn bm_int(text : String, fallback : Int32) -> Int32 {
  if text.length() == 0 {
    return fallback
  }
  let mut v = 0
  for b in text.to_bytes() {
    if b >= b'0' && b <= b'9' {
      v = v * 10 + (b - b'0').to_int()
    }
  }
  v
}

///|
fn bm_percentile(values : Array[Int64], p : Double) -> Int64 {
  if values.length() == 0 {
    return 0L
  }
  let sorted = values.copy()
  sorted.sort_by(fn(a : Int64, b : Int64) -> Int32 {
    if a < b {
      -1
    } else if a > b {
      1
    } else {
      0
    }
  })
  let rank = ((p / 100.0) * sorted.length().to_double()).ceil().to_int()
  let idx = (rank - 1).max(0).min(sorted.length() - 1)
  sorted[idx]
}

///|
fn bm_sum(values : Array[Int64]) -> Int64 {
  let mut s = 0L
  for v in values {
    s = s + v
  }
  s
}

///|
fn main {
  let args = @env.args()
  let seed = bm_int(bm_arg(args, "--seed", "1"), 1)
  let warmup_s = bm_int(bm_arg(args, "--warmup", "1"), 1).max(0)
  let sample_s = bm_int(bm_arg(args, "--sample", "5"), 5).max(1)
  let tag = bm_arg(args, "--tag", "r1")
  let warp = bm_has(args, "--warp")
  let (sw, sh, sdpi) = @runtime.r4_screen_metrics()
  let screen_w = if sw > 0 {
    sw
  } else {
    1280
  }
  let screen_h = if sh > 0 {
    sh
  } else {
    800
  }
  let screen_dpi = if sdpi > 0 {
    sdpi
  } else {
    96
  }
  let width_dip = screen_w.to_double() * 96.0 / screen_dpi.to_double()
  let height_dip = screen_h.to_double() * 96.0 / screen_dpi.to_double()
  let block_count = 800
  let chart_points = 60000
  let rt = match
    @runtime.R4WorksheetRuntime::create(
      true,
      "Cairn R4 bench-mixed",
      width_dip,
      height_dip,
      warp,
      block_count,
      chart_points,
    ) {
    Err(e) => {
      println("BENCH_FAIL bench-mixed create: " + e)
      exit(1)
      abort("unreachable")
    }
    Ok(r) => r
  }
  let info = rt.device_info()
  ignore(rt.resize_client_px(screen_w, screen_h))
  let refresh_us = @runtime.r4_display_refresh_period_us()
  let t_start = @task_queue.monotonic_time_us()
  let warm_end = t_start + warmup_s.to_int64() * 1_000_000L
  let sample_end = warm_end + sample_s.to_int64() * 1_000_000L
  let mut now = t_start
  let mut direction = -1.0
  let mut frames = 0
  while now < sample_end {
    let offset = rt.scroll_offset()
    let max_off = rt.max_scroll_offset()
    if offset >= max_off - 26.0 {
      direction = 1.0
    } else if offset <= 26.0 {
      direction = -1.0
    }
    if now >= warm_end && frames == 0 {
      rt.reset_trace_records()
    }
    match rt.inject_wheel(direction * 0.5, now) {
      Err(e) => {
        println("BENCH_FAIL bench-mixed wheel: " + e)
        rt.close()
        exit(1)
      }
      Ok(_) => ()
    }
    match rt.render_frame(now, 1) {
      Err(e) => {
        println("BENCH_FAIL bench-mixed render: " + e)
        rt.close()
        exit(1)
      }
      Ok(true) => if now >= warm_end {
        frames = frames + 1
      }
      Ok(false) => ()
    }
    now = @task_queue.monotonic_time_us()
  }
  let elapsed_ms = (now - t_start) / 1000L
  let records = rt.trace_records()
  let sigs = rt.last_signature()
  let info_line = rt.worksheet_info_line()
  let jsonl = rt.trace_jsonl()
  // Summary recomputed from the exported per-frame records.
  let cpu_work : Array[Int64] = []
  let work : Array[Int64] = []
  let wall : Array[Int64] = []
  let present : Array[Int64] = []
  let gpu : Array[Int64] = []
  let display_times : Array[Int64] = []
  let input_latency : Array[Int64] = []
  let display_intervals : Array[Int64] = []
  let mut prev_display = 0L
  let mut missed = 0L
  let mut presented_ok = true
  let mut gpu_ready = 0
  let mut display_known = 0
  let mut display_missing = 0
  for r in records {
    let cpu = r.phase_input_us + r.phase_state_us + r.phase_layout_us + r.phase_draw_us
    cpu_work.push(cpu)
    work.push(cpu + r.phase_present_us)
    wall.push(r.frame_total_us)
    present.push(r.phase_present_us)
    gpu.push(r.phase_gpu_us)
    if r.gpu_status == "ready" {
      gpu_ready = gpu_ready + 1
    }
    if !r.present_returned || r.presented_seq != r.frame_seq {
      presented_ok = false
    }
    if r.display_qpc_us > 0L {
      display_known = display_known + 1
      display_times.push(r.display_qpc_us)
      let lat = r.display_qpc_us - r.clock_us
      input_latency.push(lat.max(0L))
      if prev_display > 0L && r.display_qpc_us > prev_display {
        let interval = r.display_qpc_us - prev_display
        display_intervals.push(interval)
        if refresh_us > 0L {
          let refreshes = ((interval.to_double() / refresh_us.to_double()) + 0.5).floor().to_int64()
          if refreshes > 1L {
            missed = missed + refreshes - 1L
          }
        }
      }
      prev_display = r.display_qpc_us
    } else {
      display_missing = display_missing + 1
    }
  }
  let mut over_budget = 0
  let mut wall_over_budget = 0
  for v in cpu_work {
    if v > 16667L {
      over_budget = over_budget + 1
    }
  }
  for v in wall {
    if v > 16667L {
      wall_over_budget = wall_over_budget + 1
    }
  }
  let cpu_p50 = bm_percentile(cpu_work, 50.0)
  let cpu_p95 = bm_percentile(cpu_work, 95.0)
  let cpu_p99 = bm_percentile(cpu_work, 99.0)
  let cpu_max = bm_percentile(cpu_work, 100.0)
  let work_p95 = bm_percentile(work, 95.0)
  let work_p50 = bm_percentile(work, 50.0)
  let wall_p95 = bm_percentile(wall, 95.0)
  let present_p95 = bm_percentile(present, 95.0)
  let display_p95 = bm_percentile(display_intervals, 95.0)
  let display_p50 = bm_percentile(display_intervals, 50.0)
  let input_p95 = bm_percentile(input_latency, 95.0)
  let input_p50 = bm_percentile(input_latency, 50.0)
  let frames_ok = frames > 0 && records.length() == frames
  let gate_frame_ok = cpu_p95 <= 16667L && work_p95 <= 16667L
  let display_candidate_ok = refresh_us > 0L && display_p95 <= refresh_us * 2L + 2000L
  let input_candidate_ok = input_p95 <= 33400L
  let ok = frames_ok && presented_ok && display_known > 0 && sigs != 0L
  // Emit raw per-frame JSONL between markers (script extracts it verbatim).
  println("BENCH_TRACE_JSONL_BEGIN")
  println(jsonl)
  println("BENCH_TRACE_JSONL_END")
  println(info_line)
  println(
    "BENCH_RESULT {\"bench\":\"bench-mixed\",\"tag\":\"\{tag}\",\"seed\":\{seed},\"warmup_s\":\{warmup_s},\"sample_s\":\{sample_s},\"rows\":\{block_count},\"chart_points\":\{chart_points},\"adapter\":\"\{info.adapter.description}\",\"warp\":\{info.is_warp},\"screen_px\":[\{screen_w},\{screen_h}],\"window_px\":[\{rt.window_width_px()},\{rt.window_height_px()}],\"dpi\":\{screen_dpi},\"frames\":\{records.length()},\"elapsed_ms\":\{elapsed_ms},\"refresh_period_us\":\{refresh_us},\"cpu_p50_us\":\{cpu_p50},\"cpu_p95_us\":\{cpu_p95},\"cpu_p99_us\":\{cpu_p99},\"cpu_max_us\":\{cpu_max},\"work_p50_us\":\{work_p50},\"work_p95_us\":\{work_p95},\"wall_p95_us\":\{wall_p95},\"present_p95_us\":\{present_p95},\"gpu_ready_frames\":\{gpu_ready},\"over_budget_frames\":\{over_budget},\"wall_over_budget_frames\":\{wall_over_budget},\"display_samples\":\{display_known},\"display_missing\":\{display_missing},\"display_interval_p50_us\":\{display_p50},\"display_interval_p95_us\":\{display_p95},\"missed_refresh\":\{missed},\"input_to_display_p50_us\":\{input_p50},\"input_to_display_p95_us\":\{input_p95},\"content_changed\":\{sigs != 0L},\"presented_ok\":\{presented_ok},\"gate_frame_work_p95_le_16667\":\{gate_frame_ok},\"candidate_display_p95_le_2_refresh\":\{display_candidate_ok},\"candidate_input_p95_le_33ms\":\{input_candidate_ok},\"ok\":\{ok}}",
  )
  rt.close()
  if !ok || !gate_frame_ok {
    exit(1)
  }
}
