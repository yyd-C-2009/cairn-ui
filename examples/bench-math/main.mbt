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
  engine.close()
}
