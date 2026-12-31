// bench-layout: fixed-seed deep/wide mixed tree; repeated local size changes
// through the production incremental LayoutEngine, compared with a full
// relayout for identical coordinates and work volume.

///|
extern "C" fn exit(code : Int32) = "exit"

///|
fn bl_arg(args : Array[String], name : String, fallback : String) -> String {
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
fn bl_int(text : String, fallback : Int32) -> Int32 {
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
fn bl_build(
  layout : @layout.LayoutEngine,
  level : Int32,
  breadth : Int32,
  depth : Int32,
  seed : Int32,
  leaves : Array[@c.NodeId],
) -> @c.NodeId {
  if depth <= 0 {
    let w = 36.0 + ((seed * 7) % 11).to_double() * 5.0
    let h = 16.0 + ((seed * 13) % 7).to_double() * 3.0
    let n = layout.add_leaf(w, h)
    leaves.push(n)
    n
  } else {
    let style = if level % 2 == 0 {
      @layout.NodeStyle::column()
    } else {
      @layout.NodeStyle::row()
    }
    let n = layout.add_node(style.with_gap(4.0).with_padding(3.0, 3.0, 3.0, 3.0))
    let kids : Array[@c.NodeId] = []
    let mut i = 0
    while i < breadth {
      kids.push(bl_build(layout, level + 1, breadth, depth - 1, seed * 31 + i + 1, leaves))
      i = i + 1
    }
    ignore(layout.set_children(n, kids))
    n
  }
}

///|
fn bl_style_for(w : Double, h : Double) -> @layout.NodeStyle {
  @layout.NodeStyle::leaf(w, h)
}

///|
fn main {
  let args = @env.args()
  let seed = bl_int(bl_arg(args, "--seed", "1"), 1).max(1)
  let warmup_s = bl_int(bl_arg(args, "--warmup", "1"), 1).max(0)
  let sample_s = bl_int(bl_arg(args, "--sample", "2"), 2).max(1)
  let tag = bl_arg(args, "--tag", "r1")
  let breadth = 5
  let depth = 4
  let root_breadth = 8
  let layout = @layout.LayoutEngine::new()
  let leaves : Array[@c.NodeId] = []
  let root_style = @layout.NodeStyle::column().with_gap(5.0).with_padding(2.0, 2.0, 2.0, 2.0)
  let root = layout.add_node(root_style)
  let kids : Array[@c.NodeId] = []
  for i in 0..<root_breadth {
    kids.push(bl_build(layout, 1, breadth, depth, seed * 17 + i + 1, leaves))
  }
  ignore(layout.set_children(root, kids))
  let leaf_w : Array[Double] = []
  let leaf_h : Array[Double] = []
  for _ in 0..<leaves.length() {
    leaf_w.push(48.0)
    leaf_h.push(20.0)
  }
  for i in 0..<leaves.length() {
    ignore(layout.set_style(leaves[i], bl_style_for(leaf_w[i], leaf_h[i])))
  }
  let constraints : @c.Constraints = {
    min_w: 1200.0,
    max_w: 1200.0,
    min_h: 900.0,
    max_h: 900.0,
  }
  let mut ok = true
  let full0 = match layout.compute(root, constraints) {
    Err(e) => {
      println("BENCH_FAIL bench-layout initial: " + e)
      exit(1)
      abort("unreachable")
    }
    Ok(o) => o
  }
  let total_nodes = full0.stats.total_nodes
  let mut last_output = full0
  let mut state : Int64 = seed.to_int64() * 2654435761L + 1L
  let mut local_sum = 0L
  let mut local_max = 0
  let mut changes = 0
  let mut equal_checks = 0
  let mut all_equal = true
  let mut full_recomputed = 0
  let t_start = @task_queue.monotonic_time_us()
  let warm_end = t_start + warmup_s.to_int64() * 1_000_000L
  let sample_end = warm_end + sample_s.to_int64() * 1_000_000L
  let mut now = t_start
  while now < sample_end {
    state = (state * 1103515245L + 12345L) & 0x3FFFFFFFL
    let li = (state % leaves.length().to_int64()).to_int()
    let w = 36.0 + ((changes * 7) % 11).to_double() * 5.0
    let h = 16.0 + ((changes * 13) % 7).to_double() * 3.0
    leaf_w[li] = w
    leaf_h[li] = h
    ignore(layout.set_style(leaves[li], bl_style_for(w, h)))
    let out = match layout.compute(root, constraints) {
      Err(e) => {
        println("BENCH_FAIL bench-layout compute: " + e)
        ok = false
        break
      }
      Ok(o) => o
    }
    last_output = out
    changes = changes + 1
    if now >= warm_end {
      local_sum = local_sum + out.stats.recomputed_nodes.to_int64()
      if out.stats.recomputed_nodes > local_max {
        local_max = out.stats.recomputed_nodes
      }
    }
    if changes % 40 == 0 {
      // Full relayout comparison: collect incremental coordinates, invalidate
      // everything, recompute, and compare every node position/size.
      let inc = last_output
      let inc_map : Map[Int32, @c.Rect] = Map([])
      for b in inc.bounds {
        inc_map.set(b.node.value, b.bounds)
      }
      layout.invalidate_all()
      let full = match layout.compute(root, constraints) {
        Err(e) => {
          println("BENCH_FAIL bench-layout full: " + e)
          ok = false
          break
        }
        Ok(o) => o
      }
      last_output = full
      full_recomputed = full.stats.recomputed_nodes
      equal_checks = equal_checks + 1
      for b in full.bounds {
        match inc_map.get(b.node.value) {
          Some(r) =>
            if (r.x - b.bounds.x).abs() > 0.0001 || (r.y - b.bounds.y).abs() > 0.0001 ||
              (r.w - b.bounds.w).abs() > 0.0001 || (r.h - b.bounds.h).abs() > 0.0001 {
              all_equal = false
            }
          None => all_equal = false
        }
      }
    }
    now = @task_queue.monotonic_time_us()
  }
  let avg_local = if changes > 0 { local_sum / changes.to_int64() } else { 0L }
  let ratio = if total_nodes > 0 {
    avg_local.to_double() / total_nodes.to_double()
  } else {
    0.0
  }
  let elapsed_ms = (now - t_start) / 1000L
  println(
    "BENCH_RESULT {\"bench\":\"bench-layout\",\"tag\":\"\{tag}\",\"seed\":\{seed},\"warmup_s\":\{warmup_s},\"sample_s\":\{sample_s},\"nodes\":\{total_nodes},\"leaves\":\{leaves.length()},\"breadth\":\{breadth},\"depth\":\{depth},\"root_breadth\":\{root_breadth},\"changes\":\{changes},\"avg_local_recomputed\":\{avg_local},\"max_local_recomputed\":\{local_max},\"change_ratio\":\{ratio},\"full_recomputed\":\{full_recomputed},\"equal_checks\":\{equal_checks},\"coordinates_equal\":\{all_equal},\"elapsed_ms\":\{elapsed_ms},\"ok\":\{ok && all_equal}}",
  )
  if !ok || !all_equal || changes == 0 || equal_checks == 0 {
    exit(1)
  }
}
