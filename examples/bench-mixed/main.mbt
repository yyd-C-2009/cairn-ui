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
fn bm_find_key(text : String, key : String) -> Int32? {
  let tb = text.to_bytes()
  let kb = key.to_bytes()
  let mut i = 0
  while i + kb.length() <= tb.length() {
    let mut ok = true
    let mut j = 0
    while j < kb.length() {
      if tb[i + j] != kb[j] {
        ok = false
        break
      }
      j = j + 1
    }
    if ok {
      return Some(i)
    }
    i = i + 1
  }
  None
}

///|
fn bm_json_number(text : String, key : String, fallback : Double) -> Double {
  match bm_find_key(text, key) {
    None => fallback
    Some(pos) => {
      let tb = text.to_bytes()
      let mut i = pos + key.length() + 1
      while i < tb.length() && tb[i] != b':' {
        i = i + 1
      }
      i = i + 1
      while i < tb.length() && (tb[i] == b' ' || tb[i] == b'\t' || tb[i] == b'\n' || tb[i] == b'\r') {
        i = i + 1
      }
      let mut neg = false
      if i < tb.length() && tb[i] == b'-' {
        neg = true
        i = i + 1
      }
      let mut val = 0.0
      let mut frac = 0.1
      let mut in_frac = false
      let mut digits = 0
      while i < tb.length() {
        let c = tb[i]
        if c >= b'0' && c <= b'9' {
          let d = (c - b'0').to_double()
          if in_frac {
            val = val + d * frac
            frac = frac * 0.1
          } else {
            val = val * 10.0 + d
          }
          digits = digits + 1
          i = i + 1
        } else if c == b'.' && !in_frac {
          in_frac = true
          i = i + 1
        } else {
          break
        }
      }
      if digits == 0 {
        fallback
      } else if neg {
        -val
      } else {
        val
      }
    }
  }
}

///|
fn bm_json_bool(text : String, key : String, fallback : Bool) -> Bool {
  match bm_find_key(text, key) {
    None => fallback
    Some(pos) => {
      let tb = text.to_bytes()
      let mut i = pos + key.length() + 1
      while i < tb.length() && tb[i] != b':' {
        i = i + 1
      }
      i = i + 1
      while i < tb.length() && (tb[i] == b' ' || tb[i] == b'\t' || tb[i] == b'\n' || tb[i] == b'\r') {
        i = i + 1
      }
      if i + 4 <= tb.length() && tb[i] == b't' && tb[i + 1] == b'r' &&
        tb[i + 2] == b'u' && tb[i + 3] == b'e' {
        true
      } else if i + 5 <= tb.length() && tb[i] == b'f' && tb[i + 1] == b'a' &&
        tb[i + 2] == b'l' && tb[i + 3] == b's' && tb[i + 4] == b'e' {
        false
      } else {
        fallback
      }
    }
  }
}

///|
fn main {
  let args = @env.args()
  let seed = bm_int(bm_arg(args, "--seed", "1"), 1)
  let config_path = bm_arg(args, "--config", "scripts/r4-config.json")
  let config_text = match @runtime.r4_read_text_file_public(config_path) {
    Ok(t) => t
    Err(_) => ""
  }
  let budget_us = bm_json_number(config_text, "frame_budget_us", 16667.0).to_int64()
  let display_mult = bm_json_number(config_text, "display_interval_p95_refresh_multiple", 1.5)
  let input_mult = bm_json_number(config_text, "input_to_display_p95_refresh_multiple", 2.0)
  let candidate_approved = bm_json_bool(config_text, "candidate_standards_approved", false)
  let refresh_fallback = bm_json_number(config_text, "refresh_period_fallback_us", 16667.0).to_int64()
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
  // Unified metrics (same definitions as scripts/summarize-r4.ps1):
  //   cpu_work = input + state + layout + draw
  //   work     = cpu_work + present
  //   wall     = frame_total
  let cpu_work : Array[Int64] = []
  let work : Array[Int64] = []
  let wall : Array[Int64] = []
  let present : Array[Int64] = []
  let gpu : Array[Int64] = []
  let display_times : Array[Int64] = []
  let refresh_times : Array[Int64] = []
  let input_state : Array[Int64] = []
  let input_snapshot : Array[Int64] = []
  let input_present : Array[Int64] = []
  let input_display : Array[Int64] = []
  let display_intervals : Array[Int64] = []
  let refresh_intervals : Array[Int64] = []
  let mut prev_display = 0L
  let mut prev_refresh = 0L
  let mut missed = 0L
  let mut presented_ok = true
  let mut trace_valid = true
  let mut gpu_ready = 0
  let mut display_missing = 0
  let mut input_os = 0
  let mut input_injected = 0
  let mut present_id_missing = 0
  let mut last_clock = 0L
  for r in records {
    let cpu = r.phase_input_us + r.phase_state_us + r.phase_layout_us + r.phase_draw_us
    cpu_work.push(cpu)
    work.push(cpu + r.phase_present_us)
    wall.push(r.frame_total_us)
    present.push(r.phase_present_us)
    gpu.push(r.phase_gpu_us)
    if r.phase_input_us < 0L || r.phase_state_us < 0L || r.phase_layout_us < 0L ||
      r.phase_draw_us < 0L || r.phase_present_us < 0L || r.frame_total_us < 0L {
      trace_valid = false
    }
    if r.clock_us <= last_clock || r.frame_total_us < 0L {
      trace_valid = false
    }
    last_clock = r.clock_us
    if r.queue_mode != "synchronous_not_applicable" {
      trace_valid = false
    }
    if r.input_source == "os" {
      input_os = input_os + 1
    } else if r.input_source == "injected" {
      input_injected = input_injected + 1
    }
    if r.gpu_status == "ready" {
      gpu_ready = gpu_ready + 1
    }
    if !r.present_returned || r.submission_seq != r.frame_seq {
      presented_ok = false
    }
    if r.present_id < 0L {
      present_id_missing = present_id_missing + 1
      trace_valid = false
    }
    if r.input_received_us > 0L {
      if r.input_applied_us >= r.input_received_us {
        input_state.push(r.input_applied_us - r.input_received_us)
      } else {
        trace_valid = false
      }
      if r.snapshot_created_us >= r.input_received_us {
        input_snapshot.push(r.snapshot_created_us - r.input_received_us)
      } else {
        trace_valid = false
      }
      if r.present_return_us >= r.input_received_us {
        input_present.push(r.present_return_us - r.input_received_us)
      } else {
        trace_valid = false
      }
    }
    if r.display_event_valid && r.display_observed_us > 0L {
      display_times.push(r.display_observed_us)
      if r.displayed_present_id < 0L {
        trace_valid = false
      }
      if r.input_received_us > 0L && r.display_observed_us >= r.input_received_us {
        input_display.push(r.display_observed_us - r.input_received_us)
      }
      if prev_display > 0L {
        if r.display_observed_us > prev_display {
          let interval = r.display_observed_us - prev_display
          display_intervals.push(interval)
          if refresh_us > 0L {
            let refreshes = ((interval.to_double() / refresh_us.to_double()) + 0.5).floor().to_int64()
            if refreshes > 1L {
              missed = missed + refreshes - 1L
            }
          }
        } else if r.display_observed_us == prev_display {
          trace_valid = false
        } else {
          trace_valid = false
        }
      }
      prev_display = r.display_observed_us
    } else {
      display_missing = display_missing + 1
      if r.displayed_present_id >= 0L || r.display_qpc_us > 0L ||
        r.display_state == "display_observed" {
        trace_valid = false
      }
    }
    if r.refresh_clock_qpc_us > 0L {
      refresh_times.push(r.refresh_clock_qpc_us)
      if prev_refresh > 0L && r.refresh_clock_qpc_us > prev_refresh {
        refresh_intervals.push(r.refresh_clock_qpc_us - prev_refresh)
      }
      prev_refresh = r.refresh_clock_qpc_us
    }
  }
  let mut over_cpu = 0
  let mut over_work = 0
  let mut wall_over_budget = 0
  for v in cpu_work {
    if v > budget_us {
      over_cpu = over_cpu + 1
    }
  }
  for v in work {
    if v > budget_us {
      over_work = over_work + 1
    }
  }
  for v in wall {
    if v > budget_us {
      wall_over_budget = wall_over_budget + 1
    }
  }
  let cpu_p50 = bm_percentile(cpu_work, 50.0)
  let cpu_p95 = bm_percentile(cpu_work, 95.0)
  let cpu_p99 = bm_percentile(cpu_work, 99.0)
  let cpu_max = bm_percentile(cpu_work, 100.0)
  let work_p50 = bm_percentile(work, 50.0)
  let work_p95 = bm_percentile(work, 95.0)
  let work_p99 = bm_percentile(work, 99.0)
  let work_max = bm_percentile(work, 100.0)
  let wall_p50 = bm_percentile(wall, 50.0)
  let wall_p95 = bm_percentile(wall, 95.0)
  let wall_p99 = bm_percentile(wall, 99.0)
  let wall_max = bm_percentile(wall, 100.0)
  let present_p95 = bm_percentile(present, 95.0)
  let display_p95 = bm_percentile(display_intervals, 95.0)
  let display_p50 = bm_percentile(display_intervals, 50.0)
  let refresh_p95 = bm_percentile(refresh_intervals, 95.0)
  let input_state_p95 = bm_percentile(input_state, 95.0)
  let input_snapshot_p95 = bm_percentile(input_snapshot, 95.0)
  let input_present_p95 = bm_percentile(input_present, 95.0)
  let input_p95 = bm_percentile(input_display, 95.0)
  let input_p50 = bm_percentile(input_display, 50.0)
  let refresh_period_us = if refresh_us > 0L {
    refresh_us
  } else {
    refresh_fallback
  }
  let frames_ok = frames > 0 && records.length() == frames
  let gate_frame_ok = cpu_p95 <= budget_us && work_p95 <= budget_us
  let wall_gate_ok = wall_p95 <= budget_us
  let display_evidence = display_times.length() > 0 && display_intervals.length() > 0
  let display_candidate_ok = display_evidence &&
    display_p95.to_double() <= display_mult * refresh_period_us.to_double()
  let input_evidence = input_display.length() > 0
  let input_candidate_ok = input_evidence &&
    input_p95.to_double() <= input_mult * refresh_period_us.to_double()
  let content_changed = sigs != 0L
  let ok = frames_ok && presented_ok && content_changed && trace_valid &&
    gate_frame_ok && wall_gate_ok
  let n = records.length().to_double().max(1.0)
  // Emit raw per-frame JSONL between markers (script extracts it verbatim).
  println("BENCH_TRACE_JSONL_BEGIN")
  println(jsonl)
  println("BENCH_TRACE_JSONL_END")
  println(info_line)
  println(
    "BENCH_RESULT {\"bench\":\"bench-mixed\",\"tag\":\"\{tag}\",\"seed\":\{seed},\"warmup_s\":\{warmup_s},\"sample_s\":\{sample_s},\"rows\":\{block_count},\"chart_points\":\{chart_points},\"adapter\":\"\{info.adapter.description}\",\"warp\":\{info.is_warp},\"screen_px\":[\{screen_w},\{screen_h}],\"window_px\":[\{rt.window_width_px()},\{rt.window_height_px()}],\"dpi\":\{screen_dpi},\"frames\":\{records.length()},\"elapsed_ms\":\{elapsed_ms},\"frame_budget_us\":\{budget_us},\"refresh_period_us\":\{refresh_period_us},\"cpu_work_p50_us\":\{cpu_p50},\"cpu_work_p95_us\":\{cpu_p95},\"cpu_work_p99_us\":\{cpu_p99},\"cpu_work_max_us\":\{cpu_max},\"cpu_over_budget\":\{over_cpu},\"cpu_over_budget_ratio\":\{(over_cpu.to_double() / n)},\"work_p50_us\":\{work_p50},\"work_p95_us\":\{work_p95},\"work_p99_us\":\{work_p99},\"work_max_us\":\{work_max},\"work_over_budget\":\{over_work},\"work_over_budget_ratio\":\{(over_work.to_double() / n)},\"wall_p50_us\":\{wall_p50},\"wall_p95_us\":\{wall_p95},\"wall_p99_us\":\{wall_p99},\"wall_max_us\":\{wall_max},\"wall_over_budget\":\{wall_over_budget},\"present_p95_us\":\{present_p95},\"gpu_ready_frames\":\{gpu_ready},\"display_evidence_available\":\{display_evidence},\"display_events\":\{display_times.length()},\"display_missing\":\{display_missing},\"refresh_clock_samples\":\{refresh_times.length()},\"refresh_interval_p95_us\":\{refresh_p95},\"display_interval_p50_us\":\{display_p50},\"display_interval_p95_us\":\{display_p95},\"missed_refresh\":\{missed},\"input_source_os\":\{input_os},\"input_source_injected\":\{input_injected},\"input_to_state_p95_us\":\{input_state_p95},\"input_to_snapshot_p95_us\":\{input_snapshot_p95},\"input_to_present_p95_us\":\{input_present_p95},\"input_to_display_available\":\{input_evidence},\"input_to_display_p50_us\":\{input_p50},\"input_to_display_p95_us\":\{input_p95},\"content_changed\":\{content_changed},\"presented_ok\":\{presented_ok},\"present_id_missing\":\{present_id_missing},\"trace_valid\":\{trace_valid},\"gate_frame_ok\":\{gate_frame_ok},\"wall_gate_ok\":\{wall_gate_ok},\"display_candidate_ok\":\{display_candidate_ok},\"input_candidate_ok\":\{input_candidate_ok},\"candidate_standards_approved\":\{candidate_approved},\"display_candidate_threshold_us\":\{(display_mult * refresh_period_us.to_double())},\"input_candidate_threshold_us\":\{(input_mult * refresh_period_us.to_double())},\"self_check_ok\":\{ok},\"ok\":\{ok}}",
  )
  rt.close()
  if !ok {
    exit(1)
  }
}
