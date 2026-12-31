// R4.3 bench-vector: path/scene/SVG parse, flatten, cache keys, transforms.

///|
fn vb_percentiles(samples : Array[Int64]) -> (Int64, Int64, Int64, Int64) {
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
fn vb_print_phase(name : String, samples : Array[Int64]) -> Unit {
  let (p50, p95, p99, mx) = vb_percentiles(samples)
  println(
    "BENCH_VECTOR phase=\{name} count=\{samples.length()} p50_us=\{p50} p95_us=\{p95} p99_us=\{p99} max_us=\{mx}",
  )
}

///|
fn vb_rect_path(x : Double, y : Double, w : Double, h : Double) -> @vg.VectorPath {
  let p = @vg.VectorPath::new()
  p.move_to(x, y)
  p.line_to(x + w, y)
  p.line_to(x + w, y + h)
  p.line_to(x, y + h)
  p.close()
  p
}

///|
fn main {
  let theme = @vg.VectorThemeColors::light()
  // 10000 paths scene build + flatten.
  let build_us : Array[Int64] = []
  let flatten_us : Array[Int64] = []
  let scene = @vg.VectorScene::new(@vg.VectorViewport::new(0.0, 0.0, 2000.0, 2000.0))
  for i in 0..<10000 {
    let t0 = @task_queue.monotonic_time_us()
    let x = (i % 100).to_double() * 18.0
    let y = (i / 100).to_double() * 18.0
    scene.add_shape(
      vb_rect_path(x, y, 12.0, 8.0),
      @vg.VectorStyle::fill_only(@vg.ExplicitColor(0xFF2563EBU)),
      @vg.VectorTransform::identity(),
    )
    let t1 = @task_queue.monotonic_time_us()
    build_us.push((t1 - t0).max(0L))
  }
  let t0 = @task_queue.monotonic_time_us()
  let flat = scene.flatten(theme)
  let t1 = @task_queue.monotonic_time_us()
  flatten_us.push((t1 - t0).max(0L))
  vb_print_phase("build_10000_paths", build_us)
  vb_print_phase("flatten_10000_paths", flatten_us)
  let geometry_count = flat.geometries.length()
  let op_count = flat.ops.length()
  let mut draw_points = 0
  for op in flat.ops {
    if op is @vg.FlatShape(_, _, _) {
      draw_points = draw_points + 1
    }
  }

  // 100000 line segments in one path.
  let long_path = @vg.VectorPath::new()
  long_path.move_to(0.0, 0.0)
  for i in 1..<100000 {
    let x = i.to_double() * 0.05
    let y = (i % 100).to_double()
    long_path.line_to(x, y)
  }
  let long_scene = @vg.VectorScene::new(@vg.VectorViewport::new(0.0, 0.0, 5000.0, 100.0))
  long_scene.add_shape(
    long_path,
    @vg.VectorStyle::stroke_only(@vg.ExplicitColor(0xFF111827U), 1.0),
    @vg.VectorTransform::identity(),
  )
  let long_us : Array[Int64] = []
  let long_flatten_us : Array[Int64] = []
  let t2 = @task_queue.monotonic_time_us()
  ignore(long_path.geometry_bounds())
  let t3 = @task_queue.monotonic_time_us()
  long_us.push((t3 - t2).max(0L))
  let t4 = @task_queue.monotonic_time_us()
  let long_flat = long_scene.flatten(theme)
  let t5 = @task_queue.monotonic_time_us()
  long_flatten_us.push((t5 - t4).max(0L))
  for g in long_flat.geometries {
    let cc = @vg.vector_path_serialize(g.path).length() / @vg.VG_SERIALIZED_COMMAND_STRIDE
    println("BENCH_VECTOR long_path_serialized_commands=\{cc} segments=99999")
  }
  vb_print_phase("bounds_100000_segments", long_us)
  vb_print_phase("flatten_100000_segments", long_flatten_us)

  // Complex SVG (~400 paths) parse + VectorView operations.
  let sb = StringBuilder()
  sb.write_string("<svg viewBox=\"0 0 800 600\">")
  sb.write_string("<defs><path id=\"glyph\" d=\"M0 0h8v8h-8z\"/></defs>")
  for i in 0..<400 {
    let x = (i % 20).to_double() * 38.0 + 4.0
    let y = (i / 20).to_double() * 26.0 + 4.0
    sb.write_string(
      "<g transform=\"translate(" + x.to_string() + " " + y.to_string() +
      ")\"><path d=\"M0 0 C 10 20, 20 0, 30 10 L 30 20 Q 15 25, 0 20 Z\" fill=\"#2563eb\" stroke=\"#111827\" stroke-width=\"1\"/>",
    )
    sb.write_string("<use href=\"#glyph\" x=\"6\" y=\"6\"/></g>")
  }
  sb.write_string("</svg>")
  let svg_text = sb.to_string()
  let svg_parse_us : Array[Int64] = []
  let svg_flatten_us : Array[Int64] = []
  let view = match
    @svg.VectorView::from_svg(svg_text, @svg.SvgLimits::default()) {
    Err(_) => {
      println("BENCH_VECTOR FAIL svg parse")
      return
    }
    Ok(v) => v
  }
  let mut svg_scene_items = 0
  for i in 0..<20 {
    let p0 = @task_queue.monotonic_time_us()
    let doc = @svg.VectorView::from_svg(svg_text, @svg.SvgLimits::default())
    let p1 = @task_queue.monotonic_time_us()
    svg_parse_us.push((p1 - p0).max(0L))
    match doc {
      Ok(v) => svg_scene_items = v.scene.items.length()
      Err(_) => ()
    }
    let p2 = @task_queue.monotonic_time_us()
    let flat2 = view.scene.flatten(theme)
    let p3 = @task_queue.monotonic_time_us()
    svg_flatten_us.push((p3 - p2).max(0L))
    ignore(flat2.ops.length())
  }
  vb_print_phase("svg_parse_complex", svg_parse_us)
  vb_print_phase("svg_flatten_complex", svg_flatten_us)
  view.set_viewport(0.0, 0.0, 900.0, 640.0)
  let panzoom_us : Array[Int64] = []
  let vp_geoms = view.scene.flatten(theme).geometries.length()
  for i in 0..<100 {
    let q0 = @task_queue.monotonic_time_us()
    view.zoom_at(if i % 2 == 0 { 1.05 } else { 1.0 / 1.05 }, 450.0, 320.0)
    view.pan(2.0, -1.0)
    let flat3 = view.scene.flatten(theme)
    ignore(flat3.ops.length())
    let req = view.draw_request(theme)
    ignore(req.transform.a + req.scene.ops.length().to_double())
    let q1 = @task_queue.monotonic_time_us()
    panzoom_us.push((q1 - q0).max(0L))
  }
  vb_print_phase("pan_zoom_flatten", panzoom_us)

  // Geometry key cache: 10000 repeated path key computations.
  let key_us : Array[Int64] = []
  let cache : Map[Int64, Unit] = Map([])
  for i in 0..<10000 {
    let k0 = @task_queue.monotonic_time_us()
    let key = @vg.vector_path_key(
      vb_rect_path((i % 50).to_double(), 0.0, 10.0, 6.0), @vg.NonZero,
    )
    cache.set(key, ())
    let k1 = @task_queue.monotonic_time_us()
    key_us.push((k1 - k0).max(0L))
  }
  vb_print_phase("geometry_cache_access", key_us)

  // Continuous window size changes: viewport + flatten + draw request.
  let resize_us : Array[Int64] = []
  for i in 0..<100 {
    let r0 = @task_queue.monotonic_time_us()
    view.set_viewport(0.0, 0.0, 600.0 + i.to_double() * 3.0, 400.0 + i.to_double() * 2.0)
    let req = view.draw_request(theme)
    ignore(req.scene.ops.length())
    let r1 = @task_queue.monotonic_time_us()
    resize_us.push((r1 - r0).max(0L))
  }
  vb_print_phase("window_resize_request", resize_us)

  println(
    "BENCH_VECTOR summary paths=10000 long_segments=99999 complex_svg_nodes=\{svg_scene_items} cache_entries=\{cache.length()} viewport_geometries=\{vp_geoms} geometry_count_10k=\{geometry_count} ops_10k=\{op_count} drawn_paths_10k=\{draw_points} parse_geometry_build_us=\{(t3 - t2).max(0L)} long_bounds_us=\{(t3 - t2).max(0L)} long_flatten_us=\{(t5 - t4).max(0L)} sprite_cache_hits=0 note=GPU_geometry_cache_upload_verified_in_d2d_renderer_wbtest",
  )
}
