// R4.3 bench-math: parse/layout/scene/cache/theme/DPI/editing costs.

///|
fn bench_percentiles(samples : Array[Int64]) -> (Int64, Int64, Int64, Int64) {
  if samples.length() == 0 {
    return (0L, 0L, 0L, 0L)
  }
  let sorted = samples.copy()
  sorted.sort_by((a, b) => a.compare(b))
  let n = sorted.length()
  let pick = fn(p : Double) -> Int64 {
    let idx = ((p / 100.0) * n.to_double()).ceil().to_int() - 1
    sorted[idx.max(0).min(n - 1)]
  }
  (pick(50.0), pick(95.0), pick(99.0), sorted[n - 1])
}

///|
fn bench_print_phase(name : String, samples : Array[Int64]) -> Unit {
  let (p50, p95, p99, mx) = bench_percentiles(samples)
  println(
    "BENCH_MATH phase=\{name} count=\{samples.length()} p50_us=\{p50} p95_us=\{p95} p99_us=\{p99} max_us=\{mx}",
  )
}

///|
fn bench_simple_formula(i : Int32) -> String {
  match i % 5 {
    0 => "x_" + i.to_string() + "+y_" + i.to_string() + "=z_" + i.to_string()
    1 => "\\frac{a_" + i.to_string() + "}{b_" + i.to_string() + "}+c"
    2 => "\\sqrt{x^2+y_" + i.to_string() + "^2}"
    3 => "\\alpha_" + i.to_string() + "+\\beta=\\gamma"
    _ => "\\left(\\frac{x+" + i.to_string() + "}{x-1}\\right)^2"
  }
}

///|
fn bench_complex_formula(i : Int32) -> String {
  let k = i.to_string()
  match i % 4 {
    0 =>
      "u_c^2=\\sum_{i,j=1}^{" + k +
      "}\\frac{\\partial f}{\\partial x_i}\\frac{\\partial f}{\\partial x_j}\\operatorname{cov}(x_i,x_j)"
    1 =>
      "\\begin{aligned}a&=b+" + k +
      "\\\\d&=e+f\\\\g&=\\frac{\\sum_{i=1}^{n}i^2}{n(n-1)}\\end{aligned}"
    2 =>
      "\\begin{pmatrix}a&b&" + k +
      "\\\\c&d&e\\\\f&g&h\\end{pmatrix}\\quad\\sqrt[n]{\\frac{x^2}{a_n}}"
    _ =>
      "\\int_0^\\infty e^{-x^2}\\,dx+\\prod_{k=1}^{" + k +
      "}k+\\lim_{x\\to0}\\frac{\\sin x}{x}"
  }
}

///|
fn main {
  let engine = match @directwrite.TextEngine::new() {
    Err(e) => {
      println("BENCH_MATH FAIL engine: " + e)
      abort("engine")
    }
    Ok(t) => t
  }
  let measure : &@c.Measure = engine
  let base_opts = @math_typeset.MathRenderOptions::default(true)
  let theme_light = @vg.VectorThemeColors::light()
  let theme_dark = @vg.VectorThemeColors::dark()
  let cold_start = @task_queue.monotonic_time_us()
  let first = @math_typeset.math_engine_layout(
    @math_typeset.Latex("y=\\frac{x^2}{a_n}"), base_opts, measure,
  )
  let cold_ready = @task_queue.monotonic_time_us()

  let parse_us : Array[Int64] = []
  let layout_us : Array[Int64] = []
  let scene_us : Array[Int64] = []
  let layouts : Array[@math_typeset.MathLayout] = []
  for i in 0..<1000 {
    let src = bench_simple_formula(i)
    let t0 = @task_queue.monotonic_time_us()
    let parsed = @math_typeset.math_engine_parse(@math_typeset.Latex(src))
    let t1 = @task_queue.monotonic_time_us()
    parse_us.push((t1 - t0).max(0L))
    let layout = match parsed {
      Err(_) => first
      Ok(expr) =>
        @math_typeset.MathEngine::new().layout_expression(expr, base_opts, measure)
    }
    let t2 = @task_queue.monotonic_time_us()
    layout_us.push((t2 - t1).max(0L))
    let flat = layout.vector_scene.flatten(theme_light)
    let t3 = @task_queue.monotonic_time_us()
    scene_us.push((t3 - t2).max(0L))
    ignore(flat.geometries.length())
    layouts.push(layout)
  }
  bench_print_phase("parse_simple", parse_us)
  bench_print_phase("layout_simple", layout_us)
  bench_print_phase("scene_flatten_simple", scene_us)

  let complex_layout_us : Array[Int64] = []
  for i in 0..<100 {
    let src = bench_complex_formula(i)
    let t0 = @task_queue.monotonic_time_us()
    let layout = @math_typeset.math_engine_layout(
      @math_typeset.Latex(src), base_opts, measure,
    )
    let t1 = @task_queue.monotonic_time_us()
    complex_layout_us.push((t1 - t0).max(0L))
    ignore(layout.width + layout.height)
  }
  bench_print_phase("layout_complex", complex_layout_us)

  // 10000 repeated cache accesses keyed by source+font size.
  let cache : Map[String, @math_typeset.MathLayout] = Map([])
  for i in 0..<1000 {
    cache.set(bench_simple_formula(i), layouts[i])
  }
  let cache_us : Array[Int64] = []
  let mut hits = 0
  for i in 0..<10000 {
    let key = bench_simple_formula(i % 1000)
    let t0 = @task_queue.monotonic_time_us()
    match cache.get(key) {
      Some(l) => {
        hits = hits + 1
        ignore(l.width)
      }
      None => ()
    }
    let t1 = @task_queue.monotonic_time_us()
    cache_us.push((t1 - t0).max(0L))
  }
  bench_print_phase("cache_access", cache_us)

  let theme_us : Array[Int64] = []
  for layout in layouts[:200] {
    let t0 = @task_queue.monotonic_time_us()
    let flat_dark = layout.vector_scene.flatten(theme_dark)
    ignore(flat_dark.ops.length())
    let t1 = @task_queue.monotonic_time_us()
    theme_us.push((t1 - t0).max(0L))
  }
  bench_print_phase("theme_flatten", theme_us)

  let dpi_us : Array[Int64] = []
  for i in 0..<100 {
    let opts = { ..base_opts, device_dpi: 192.0, device_scale: 2.0 }
    let t0 = @task_queue.monotonic_time_us()
    let layout = @math_typeset.math_engine_layout(
      @math_typeset.Latex(bench_simple_formula(i)), opts, measure,
    )
    let t1 = @task_queue.monotonic_time_us()
    dpi_us.push((t1 - t0).max(0L))
    ignore(layout.width)
  }
  bench_print_phase("dpi_relayout", dpi_us)

  let edit_us : Array[Int64] = []
  for i in 0..<200 {
    let src = "\\frac{x^2}{a_n}+" + i.to_string()
    let t0 = @task_queue.monotonic_time_us()
    let layout = @math_typeset.math_engine_layout(
      @math_typeset.Latex(src), base_opts, measure,
    )
    let t1 = @task_queue.monotonic_time_us()
    edit_us.push((t1 - t0).max(0L))
    ignore(layout.width)
  }
  bench_print_phase("edit_relayout", edit_us)

  let geometry_keys : Map[Int64, Unit] = Map([])
  for layout in layouts {
    for g in layout.vector_scene.flatten(theme_light).geometries {
      geometry_keys.set(g.key, ())
    }
  }
  let total_points = 1000 + 100 + 10000 + 200 + 100 + 200
  println(
    "BENCH_MATH summary cold_start_us=\{(cold_ready - cold_start).max(0L)} simple_formulas=1000 complex_formulas=100 cache_accesses=10000 cache_hits=\{hits} cache_hit_rate=\{hits.to_double() / 10000.0} distinct_geometry_keys=\{geometry_keys.length()} samples=\{total_points}",
  )
  bench_mathjax(measure)
  engine.close()
}

///|
fn bench_avg_us(samples : Array[Int64]) -> Int64 {
  if samples.length() == 0 {
    return 0L
  }
  let mut sum = 0L
  for v in samples {
    sum = sum + v
  }
  sum / samples.length().to_int64()
}

///|
fn bench_mathjax(measure : &@c.Measure) -> Unit {
  let t_start = @mathjax.mathjax_now_us()
  let svc = @mathjax.MathTypesetService::create(true)
  let worker_startup_us = (@mathjax.mathjax_now_us() - t_start).max(0L)
  println("BENCH_MATHJAX_STATUS " + svc.engine_status_line())
  if !svc.is_mathjax_ready() {
    println("BENCH_MATHJAX_FAIL worker not ready: " + svc.engine_status_line())
    svc.close()
    return
  }
  let opts = {
    ..@math_typeset.MathRenderOptions::default(true),
    font_size_dip: 20.0,
  }
  bench_print_phase("mj_worker_startup", [worker_startup_us])
  let t0 = @mathjax.mathjax_now_us()
  let first_simple_res = svc.layout_latex(
    "y=\\frac{x^2}{a_n}", opts, measure, 1L,
  )
  let first_simple_us = (@mathjax.mathjax_now_us() - t0).max(0L)
  ignore(first_simple_res.layout.width)
  bench_print_phase("mj_first_simple", [first_simple_us])
  let t0 = @mathjax.mathjax_now_us()
  let first_complex_res = svc.layout_latex(
    bench_complex_formula(0), opts, measure, 2L,
  )
  let first_complex_us = (@mathjax.mathjax_now_us() - t0).max(0L)
  ignore(first_complex_res.layout.width)
  bench_print_phase("mj_first_complex", [first_complex_us])

  // 1000 distinct simple formulas through the persistent worker.
  let simple_e2e : Array[Int64] = []
  let ipc_us_arr : Array[Int64] = []
  let parse_us_arr : Array[Int64] = []
  let build_us_arr : Array[Int64] = []
  for i in 0..<1000 {
    let src = bench_simple_formula(i)
    let t0 = @mathjax.mathjax_now_us()
    let res = svc.layout_latex(src, opts, measure, i.to_int64())
    let dt = (@mathjax.mathjax_now_us() - t0).max(0L)
    simple_e2e.push(dt)
    ignore(res.layout.width)
    let tm = svc.last_timings()
    ipc_us_arr.push(tm.ipc_us)
    parse_us_arr.push(tm.svg_parse_us)
    build_us_arr.push(tm.vector_build_us)
  }
  bench_print_phase("mj_typeset_simple_1000", simple_e2e)
  bench_print_phase("mj_ipc", ipc_us_arr)
  bench_print_phase("mj_svg_parse", parse_us_arr)
  bench_print_phase("mj_vector_build", build_us_arr)

  // 100 distinct complex formulas.
  let complex_e2e : Array[Int64] = []
  for i in 0..<100 {
    let src = bench_complex_formula(i)
    let t0 = @mathjax.mathjax_now_us()
    let res = svc.layout_latex(src, opts, measure, 2000L + i.to_int64())
    let dt = (@mathjax.mathjax_now_us() - t0).max(0L)
    complex_e2e.push(dt)
    ignore(res.layout.width)
  }
  bench_print_phase("mj_typeset_complex_100", complex_e2e)

  // Warm a 100-formula working set (fits the bounded 256-entry cache) and
  // measure 10000 repeated cache hits without worker requests.
  for i in 0..<100 {
    ignore(svc.layout_latex(bench_simple_formula(i), opts, measure, 4999L))
  }
  let req_before_cache = svc.cache_stats().worker_requests
  let cache_us : Array[Int64] = []
  for i in 0..<10000 {
    let src = bench_simple_formula(i % 100)
    let t0 = @mathjax.mathjax_now_us()
    let res = svc.layout_latex(src, opts, measure, 5000L)
    let dt = (@mathjax.mathjax_now_us() - t0).max(0L)
    cache_us.push(dt)
    ignore(res.layout.width)
  }
  let req_after_cache = svc.cache_stats().worker_requests
  bench_print_phase("mj_cache_hits_10000", cache_us)

  // 100 formula batch request.
  let batch_sources : Array[String] = []
  for i in 0..<100 {
    batch_sources.push(bench_simple_formula(i + 2000))
  }
  let t_batch0 = @mathjax.mathjax_now_us()
  let batch_ok = svc.typeset_batch(batch_sources, true, 6000L, 15000)
  let batch_us = (@mathjax.mathjax_now_us() - t_batch0).max(0L)
  bench_print_phase("mj_batch_100", [batch_us])
  println("BENCH_MATHJAX batch_ok=\{batch_ok}/100")

  // High-frequency editing with stale result eviction.
  let req_before_edit = svc.cache_stats().worker_requests
  let t_edit0 = @mathjax.mathjax_now_us()
  for i in 0..<200 {
    let src = "\\frac{x^{" + i.to_string() + "}+1}{y_{" + i.to_string() + "}}"
    ignore(svc.prefetch_async(src, true, 7000L + i.to_int64()))
  }
  let mut pump_iters = 0
  while svc.has_pending_async() && pump_iters < 20000 {
    ignore(svc.pump_async())
    @task_queue.sleep_us(500L)
    pump_iters = pump_iters + 1
  }
  let edit_total_us = (@mathjax.mathjax_now_us() - t_edit0).max(0L)
  let edit_worker_reqs = svc.cache_stats().worker_requests - req_before_edit
  bench_print_phase("mj_fast_edit_200", [edit_total_us])
  println(
    "BENCH_MATHJAX fast_edit worker_requests=\{edit_worker_reqs} pump_iters=\{pump_iters} queue_pending=\{svc.has_pending_async()}",
  )

  // Theme switching must not call the worker.
  let req_before_theme = svc.cache_stats().worker_requests
  let theme_us : Array[Int64] = []
  let theme_light = @vg.VectorThemeColors::light()
  let theme_dark = @vg.VectorThemeColors::dark()
  let base_scene = first_simple_res.layout.vector_scene
  for i in 0..<500 {
    let t0 = @mathjax.mathjax_now_us()
    let flat = base_scene.flatten(if i % 2 == 0 {
      theme_dark
    } else {
      theme_light
    })
    let dt = (@mathjax.mathjax_now_us() - t0).max(0L)
    theme_us.push(dt)
    ignore(flat.ops.length())
  }
  let req_after_theme = svc.cache_stats().worker_requests
  bench_print_phase("mj_theme_switch_500", theme_us)

  // Repeated scroll lookup over cached formulas (re-warm 100 working set).
  for i in 0..<100 {
    ignore(svc.layout_latex(bench_simple_formula(i), opts, measure, 7999L))
  }
  let req_before_scroll = svc.cache_stats().worker_requests
  let scroll_us : Array[Int64] = []
  for i in 0..<5000 {
    let src = bench_simple_formula(i % 100)
    let t0 = @mathjax.mathjax_now_us()
    let res = svc.layout_latex(src, opts, measure, 8000L)
    let dt = (@mathjax.mathjax_now_us() - t0).max(0L)
    scroll_us.push(dt)
    ignore(res.layout.width)
  }
  let req_after_scroll = svc.cache_stats().worker_requests
  bench_print_phase("mj_scroll_cached_5000", scroll_us)

  // Uniform font-size zoom reuses typeset result + parsed scene.
  ignore(svc.layout_latex("y=\\frac{x^2}{a_n}", opts, measure, 8999L))
  let req_before_zoom = svc.cache_stats().worker_requests
  let zoom_us : Array[Int64] = []
  for i in 0..<500 {
    let fs = 10.0 + (i % 40).to_double()
    let opts_i = { ..opts, font_size_dip: fs }
    let t0 = @mathjax.mathjax_now_us()
    let res = svc.layout_latex("y=\\frac{x^2}{a_n}", opts_i, measure, 9000L)
    let dt = (@mathjax.mathjax_now_us() - t0).max(0L)
    zoom_us.push(dt)
    ignore(res.layout.width)
  }
  let req_after_zoom = svc.cache_stats().worker_requests
  bench_print_phase("mj_zoom_500", zoom_us)

  // Worker crash and bounded recovery.
  let t_crash0 = @mathjax.mathjax_now_us()
  svc.simulate_worker_crash_for_test()
  @task_queue.sleep_us(20_000L)
  let mut recovered = false
  let mut crash_tries = 0
  while crash_tries < 500 && !recovered {
    ignore(svc.pump_async())
    if svc.worker_restart_count() >= 1 && svc.is_mathjax_ready() {
      recovered = true
    } else {
      @task_queue.sleep_us(1_000L)
      crash_tries = crash_tries + 1
    }
  }
  let recovery_us = (@mathjax.mathjax_now_us() - t_crash0).max(0L)
  bench_print_phase("mj_worker_recovery", [recovery_us])
  println(
    "BENCH_MATHJAX recovery restarts=\{svc.worker_restart_count()} recovered=\{recovered}",
  )

  // Resource / cache stats before shutdown.
  let stats = svc.cache_stats()
  let worker_ws = svc.worker_working_set_bytes()
  let main_ws = @mathjax.mathjax_current_working_set()
  let dropped_count = svc.async_dropped_count()
  let timeout_count = svc.async_timeout_count()
  let restart_count = svc.worker_restart_count()
  let active_before_close = @mathjax.mathjax_active_worker_processes()
  svc.close()
  @task_queue.sleep_us(20_000L)
  let active_after_close = @mathjax.mathjax_active_worker_processes()

  // Multiple start/close cycles.
  let cycle_us : Array[Int64] = []
  for i in 0..<3 {
    let t0 = @mathjax.mathjax_now_us()
    let s = @mathjax.MathTypesetService::create(true)
    let ready = s.is_mathjax_ready()
    let r = s.layout_latex("x_i^2+y_i^2=z^2", opts, measure, i.to_int64())
    ignore(r.layout.width)
    s.close()
    let dt = (@mathjax.mathjax_now_us() - t0).max(0L)
    cycle_us.push(dt)
    if !ready {
      println("BENCH_MATHJAX cycle \{i} worker not ready")
    }
  }
  bench_print_phase("mj_start_close_cycles", cycle_us)
  @task_queue.sleep_us(20_000L)
  let active_after_cycles = @mathjax.mathjax_active_worker_processes()

  let total_l1 = stats.l1_hits + stats.l1_misses
  let l1_rate = if total_l1 > 0L {
    stats.l1_hits.to_double() / total_l1.to_double()
  } else {
    0.0
  }
  let total_l2 = stats.l2_hits + stats.l2_misses
  let l2_rate = if total_l2 > 0L {
    stats.l2_hits.to_double() / total_l2.to_double()
  } else {
    0.0
  }
  let (simple_p50, simple_p95, simple_p99, _) = bench_percentiles(simple_e2e)
  let (cache_p50, cache_p95, cache_p99, _) = bench_percentiles(cache_us)
  let (ipc_p50, _, _, _) = bench_percentiles(ipc_us_arr)
  let (svg_p50, _, _, _) = bench_percentiles(parse_us_arr)
  let (build_p50, _, _, _) = bench_percentiles(build_us_arr)
  println(
    "BENCH_MATHJAX metrics worker_startup_us=\{worker_startup_us} first_simple_us=\{first_simple_us} first_complex_us=\{first_complex_us} queue_wait_us=\{bench_avg_us(theme_us)} typeset_p50_us=\{simple_p50} typeset_p95_us=\{simple_p95} typeset_p99_us=\{simple_p99} ipc_p50_us=\{ipc_p50} svg_parse_p50_us=\{svg_p50} vector_build_p50_us=\{build_p50} cache_hit_p50_us=\{cache_p50} cache_hit_p95_us=\{cache_p95} cache_hit_p99_us=\{cache_p99} gpu_geometry_us=unmeasured render_us=unmeasured end_to_end_p50_us=\{simple_p50} batch_100_us=\{batch_us} fast_edit_total_us=\{edit_total_us} theme_worker_requests=\{req_after_theme - req_before_theme} scroll_worker_requests=\{req_after_scroll - req_before_scroll} zoom_worker_requests=\{req_after_zoom - req_before_zoom} cache_lookup_worker_requests=\{req_after_cache - req_before_cache}",
  )
  println(
    "BENCH_MATHJAX resources node_working_set_bytes=\{worker_ws} main_working_set_bytes=\{main_ws} l1_hit_rate=\{l1_rate} l2_hit_rate=\{l2_rate} l1_entries=\{stats.l1_entries} l2_entries=\{stats.l2_entries} worker_requests=\{stats.worker_requests} dropped=\{dropped_count} async_timeouts=\{timeout_count} restarts=\{restart_count} active_before_close=\{active_before_close} active_after_close=\{active_after_close} active_after_cycles=\{active_after_cycles}",
  )
  println("BENCH_MATHJAX NOTE gpu_geometry_us and render_us are not measured by headless bench-math; GPU geometry/render are covered by desktop showcase smoke and Direct2D pixel tests.")
}

