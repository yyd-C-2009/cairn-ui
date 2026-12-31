// bench-scroll: 100,000 variable-height rows; continuous scroll, reverse,
// jumps and row-height corrections through the production R4VirtualView.

///|
extern "C" fn exit(code : Int32) = "exit"

///|
fn bs_arg(args : Array[String], name : String, fallback : String) -> String {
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
fn bs_int(text : String, fallback : Int32) -> Int32 {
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
fn bs_seed_int(text : String) -> Int32 {
  bs_int(text, 1)
}

///|
fn main {
  let args = @env.args()
  let seed = bs_seed_int(bs_arg(args, "--seed", "1"))
  let warmup_s = bs_int(bs_arg(args, "--warmup", "1"), 1).max(0)
  let sample_s = bs_int(bs_arg(args, "--sample", "2"), 2).max(1)
  let tag = bs_arg(args, "--tag", "r1")
  let count = 100000
  let view = match @runtime.R4VirtualView::new(28.0, 8, 1200.0, 800.0, 48.0) {
    Err(e) => {
      println("BENCH_FAIL bench-scroll: create: " + e)
      exit(1)
      abort("unreachable")
    }
    Ok(v) => v
  }
  view.set_count(count)
  let mut i = 0
  while i < count {
    ignore(view.set_row_height_raw(i, 22.0 + (i % 7).to_double() * 4.0))
    i = i + 1
  }
  let mut ok = true
  let mut min_active = 999999
  let mut max_active = 0
  let created0 = view.created_total()
  let released0 = view.released_total()
  let reused0 = view.reused_total()
  let inc0 = view.incremental_redraws()
  let full0 = view.full_redraws()
  let mut repaint_sum = 0.0
  let mut sampled_frames = 0
  let mut first_seen = 0
  let mut last_seen = 0
  let mut anchor_seen = 0L
  let t_start = @task_queue.monotonic_time_us()
  let warm_end = t_start + warmup_s.to_int64() * 1_000_000L
  let sample_end = warm_end + sample_s.to_int64() * 1_000_000L
  let mut frames = 0
  let mut direction = -1.0
  let mut now = t_start
  while now < sample_end {
    let offset = view.scroll_offset()
    let max_off = view.max_scroll_offset()
    if offset >= max_off - 30.0 {
      direction = 1.0
    } else if offset <= 30.0 {
      direction = -1.0
    }
    ignore(view.wheel(direction * 0.5, now))
    if frames % 257 == 0 {
      let idx = (seed * 131 + frames * 17) % count
      let h = 20.0 + ((seed + frames) % 5).to_double() * 6.0
      ignore(view.correct_row_height(idx, h))
    }
    if frames % 1009 == 0 {
      let key = ((seed * 31 + frames * 7) % count + 1).to_int64()
      ignore(view.jump_to_key(key, false))
    }
    let rep = match view.sync() {
      Err(e) => {
        println("BENCH_FAIL bench-scroll sync: " + e)
        ok = false
        break
      }
      Ok(r) => r
    }
    if now >= warm_end {
      sampled_frames = sampled_frames + 1
      if rep.active_nodes < min_active {
        min_active = rep.active_nodes
      }
      if rep.active_nodes > max_active {
        max_active = rep.active_nodes
      }
      repaint_sum = repaint_sum + rep.repaint_area
      first_seen = rep.first
      last_seen = rep.last_exclusive
      anchor_seen = rep.anchor_key
      if rep.active_nodes > 64 || view.tree_live_nodes() != rep.active_nodes + 1 ||
        view.spatial_len() != rep.active_nodes || view.texture_live() > rep.active_nodes + 1 {
        ok = false
      }
      if view.created_total() - view.released_total() != rep.active_nodes {
        ok = false
      }
    }
    frames = frames + 1
    now = @task_queue.monotonic_time_us()
  }
  let elapsed_ms = (now - t_start) / 1000L
  let avg_area = if sampled_frames > 0 {
    repaint_sum / sampled_frames.to_double()
  } else {
    0.0
  }
  println(
    "BENCH_RESULT {\"bench\":\"bench-scroll\",\"tag\":\"\{tag}\",\"seed\":\{seed},\"warmup_s\":\{warmup_s},\"sample_s\":\{sample_s},\"rows\":\{count},\"frames\":\{sampled_frames},\"elapsed_ms\":\{elapsed_ms},\"active_min\":\{min_active},\"active_max\":\{max_active},\"created\":\{view.created_total() - created0},\"released\":\{view.released_total() - released0},\"reused\":\{view.reused_total() - reused0},\"incremental\":\{view.incremental_redraws() - inc0},\"full\":\{view.full_redraws() - full0},\"avg_repaint_area\":\{avg_area},\"visible_first\":\{first_seen},\"visible_last\":\{last_seen},\"anchor_key\":\{anchor_seen},\"ok\":\{ok}}",
  )
  if !ok {
    exit(1)
  }
}
