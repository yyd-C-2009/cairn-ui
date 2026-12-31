// bench-chart: 1,000,000 raw points with spikes and missing gaps, pan and
// zoom through the production R4ChartModel (downsample -> DrawOps -> canvas).

///|
extern "C" fn exit(code : Int32) = "exit"

///|
fn bc_arg(args : Array[String], name : String, fallback : String) -> String {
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
fn bc_int(text : String, fallback : Int32) -> Int32 {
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
fn main {
  let args = @env.args()
  let seed = bc_int(bc_arg(args, "--seed", "1"), 1)
  let warmup_s = bc_int(bc_arg(args, "--warmup", "1"), 1).max(0)
  let sample_s = bc_int(bc_arg(args, "--sample", "2"), 2).max(1)
  let tag = bc_arg(args, "--tag", "r1")
  let n = 1000000
  let pts : Array[@downsampling.Sample] = []
  let nan = 0.0 / 0.0
  let mut i = 0
  while i < n {
    let x = i.to_double()
    let mut y = (((i * 37 + seed) % 1000).to_double() - 500.0) / 50.0
    if i % 50000 == 0 {
      y = 62.0
    }
    if i % 100000 < 5 {
      y = nan
    }
    pts.push({ x, y })
    i = i + 1
  }
  let engine = match @directwrite.TextEngine::new() {
    Err(e) => {
      println("BENCH_FAIL bench-chart engine: " + e)
      exit(1)
      abort("unreachable")
    }
    Ok(e) => e
  }
  let measure : &@c.Measure = engine
  let domain : @charts.ChartDomain = {
    xmin: 0.0,
    xmax: (n - 1).to_double(),
    ymin: -16.0,
    ymax: 70.0,
  }
  let vp : @charts.ChartViewport = { x: 40.0, y: 20.0, w: 1200.0, h: 500.0 }
  let chart = match
    @runtime.R4ChartModel::new(pts, domain, vp, 2000, @downsampling.DownsampleStrategy::MinMax) {
    Err(e) => {
      println("BENCH_FAIL bench-chart model: " + e)
      exit(1)
      abort("unreachable")
    }
    Ok(c) => c
  }
  let mut ok = true
  let mut frames = 0
  let mut latency_sum = 0L
  let mut latency_max = 0L
  let mut last_raw = 0
  let mut last_visible = 0
  let mut last_sampled = 0
  let mut last_drawn = 0
  let mut last_segments = 0
  let mut last_breaks = 0
  let mut last_min_y = 0.0
  let mut last_max_y = 0.0
  let mut last_min_idx = 0
  let mut last_max_idx = 0
  let mut last_batches = 0
  let mut last_lines = 0
  let mut cached_hits_end = 0
  let t_start = @task_queue.monotonic_time_us()
  let warm_end = t_start + warmup_s.to_int64() * 1_000_000L
  let sample_end = warm_end + sample_s.to_int64() * 1_000_000L
  let mut now = t_start
  let mut frame_no = 0
  while now < sample_end {
    let t0 = @task_queue.monotonic_time_us()
    let pan = if frame_no % 240 < 120 { 8.0 } else { -8.0 }
    ignore(chart.pan_pixels(pan, 0.0))
    if frame_no % 300 == 299 {
      if (frame_no / 300) % 2 == 0 {
        ignore(chart.zoom_at(640.0, 280.0, 1.05))
      } else {
        ignore(chart.zoom_at(640.0, 280.0, 0.95))
      }
    }
    frame_no = frame_no + 1
    let ops = match chart.build(measure, 11.0) {
      Err(e) => {
        println("BENCH_FAIL bench-chart build: " + e)
        ok = false
        break
      }
      Ok(o) => o
    }
    let t1 = @task_queue.monotonic_time_us()
    let lat = (t1 - t0).max(0L)
    let st = chart.last_stats()
    if now >= warm_end {
      frames = frames + 1
      latency_sum = latency_sum + lat
      if lat > latency_max {
        latency_max = lat
      }
      last_raw = st.raw_points
      last_visible = st.visible_points
      last_sampled = st.sampled_points
      last_drawn = st.drawn_points
      last_segments = st.drawn_segments
      last_breaks = st.segment_breaks
      last_min_y = st.min_y
      last_max_y = st.max_y
      last_min_idx = st.min_index
      last_max_idx = st.max_index
      last_batches = st.canvas_batches
      last_lines = st.canvas_lines
      if st.raw_points != n || st.sampled_points <= 0 || st.sampled_points > 2100 ||
        st.drawn_points != st.sampled_points - st.drawn_segments ||
        st.segment_breaks < 1 || st.max_y < 60.0 || st.min_index < 0 ||
        st.min_index > st.max_index || st.canvas_batches <= 0 ||
        st.canvas_lines != st.drawn_points || ops.length() == 0 {
        ok = false
      }
    }
    now = @task_queue.monotonic_time_us()
  }
  let avg_lat = if frames > 0 { latency_sum / frames.to_int64() } else { 0L }
  // Cache hit check: repeating build with unchanged input must hit cache.
  let hits_before = chart.last_stats().cache_hits
  ignore(chart.build(measure, 11.0))
  cached_hits_end = chart.last_stats().cache_hits
  if cached_hits_end <= hits_before {
    ok = false
  }
  let elapsed_ms = (now - t_start) / 1000L
  println(
    "BENCH_RESULT {\"bench\":\"bench-chart\",\"tag\":\"\{tag}\",\"seed\":\{seed},\"warmup_s\":\{warmup_s},\"sample_s\":\{sample_s},\"raw_points\":\{last_raw},\"visible_points\":\{last_visible},\"sampled_points\":\{last_sampled},\"drawn_points\":\{last_drawn},\"drawn_segments\":\{last_segments},\"segment_breaks\":\{last_breaks},\"min_y\":\{last_min_y},\"max_y\":\{last_max_y},\"min_index\":\{last_min_idx},\"max_index\":\{last_max_idx},\"canvas_batches\":\{last_batches},\"canvas_lines\":\{last_lines},\"frames\":\{frames},\"elapsed_ms\":\{elapsed_ms},\"avg_build_us\":\{avg_lat},\"max_build_us\":\{latency_max},\"cache_hit_check\":\{cached_hits_end > hits_before},\"ok\":\{ok}}",
  )
  if !ok {
    exit(1)
  }
}
