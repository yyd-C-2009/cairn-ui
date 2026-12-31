// bench-editor: 100,000-line buffer; locate first/middle/last, type, range
// replace, undo/redo through the production R4EditorSession (TextBuffer +
// Editor + DirectWrite hit tester), counting full-text exports and line
// re-measure calls.

///|
extern "C" fn exit(code : Int32) = "exit"

///|
fn be_arg(args : Array[String], name : String, fallback : String) -> String {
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
fn be_int(text : String, fallback : Int32) -> Int32 {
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
fn be_build_text(lines : Int32) -> String {
  let sb = StringBuilder::new()
  let mut i = 0
  while i < lines {
    sb.write_string("line \{i} code: fn item_\{(i % 997)}() -> Int value = \{i * 3}\n")
    i = i + 1
  }
  sb.to_string()
}

///|
fn be_percentile(values : Array[Int64], p : Double) -> Int64 {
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
fn main {
  let args = @env.args()
  let seed = be_int(be_arg(args, "--seed", "1"), 1)
  let warmup_s = be_int(be_arg(args, "--warmup", "1"), 1).max(0)
  let sample_s = be_int(be_arg(args, "--sample", "2"), 2).max(1)
  let tag = be_arg(args, "--tag", "r1")
  let lines = 100000
  let text = be_build_text(lines)
  let engine = match @directwrite.TextEngine::new() {
    Err(e) => {
      println("BENCH_FAIL bench-editor engine: " + e)
      exit(1)
      abort("unreachable")
    }
    Ok(e) => e
  }
  let mock = @system_services.MockSystemProvider::new()
  let clip = @runtime.R4ClipboardAdapter::new(mock)
  let clip_iface : &@c.Clipboard = clip
  let session = match
    @runtime.R4EditorSession::new(text, engine, clip_iface, 15.0, 600.0, 1000.0, 96) {
    Err(e) => {
      println("BENCH_FAIL bench-editor session: " + e)
      exit(1)
      abort("unreachable")
    }
    Ok(s) => s
  }
  defer session.dispose()
  let line_h = session.cursor_rect().h.max(8.0)
  let mut ok = true
  let mut ops = 0
  let mut checks_ok = 0
  let mut exports_during = 0
  let mut max_measure_calls = 0
  let mut measure_sum = 0L
  let latencies : Array[Int64] = []
  let mut replaced = 0
  let mut total_chars = session.utf16_len()
  let targets = [0, lines / 2, lines - 1]
  let t_start = @task_queue.monotonic_time_us()
  let warm_end = t_start + warmup_s.to_int64() * 1_000_000L
  let sample_end = warm_end + sample_s.to_int64() * 1_000_000L
  let mut now = t_start
  let mut iteration = 0
  while now < sample_end {
    let target = targets[(iteration + seed) % 3]
    let scroll = session.scroll_offset()
    let y = target.to_double() * line_h - scroll + line_h * 0.5
    let t0 = @task_queue.monotonic_time_us()
    session.pointer_down(0.0, y)
    session.reset_measure_calls()
    ignore(session.text_input("x", now))
    let caret_rect = session.cursor_rect()
    let t1 = @task_queue.monotonic_time_us()
    let lat = (t1 - t0).max(0L)
    let mcount = session.measure_calls()
    let _ = caret_rect
    if now >= warm_end {
      ops = ops + 1
      latencies.push(lat)
      measure_sum = measure_sum + mcount.to_int64()
      if mcount > max_measure_calls {
        max_measure_calls = mcount
      }
      if session.full_export_count() != 0 {
        exports_during = exports_during + 1
      }
      if mcount > 4096 {
        ok = false
      }
    }
    if iteration % 7 == 0 {
      let line_no = ((iteration * 13 + seed) % (session.line_count() - 2)).max(0)
      let ls = session.line_start(line_no)
      let le = session.line_end(line_no)
      if ls >= 0 && le - ls > 8 {
        let mid = ls + 1 + ((iteration * 3 + seed) % (le - ls - 4))
        let line_before = match session.read_line(line_no) {
          Ok(s) => s
          Err(_) => ""
        }
        match session.replace_range(mid, mid + 3, "abc") {
          Ok(_) => {
            replaced = replaced + 1
            total_chars = session.utf16_len()
            if line_before.length() > 0 {
              checks_ok = checks_ok + 1
            }
          }
          Err(_) => ok = false
        }
      }
    }
    if iteration % 11 == 0 {
      ignore(session.key(90, true, false, now))
      ignore(session.key(89, true, false, now))
    }
    if iteration % 13 == 0 {
      let scroll2 = session.scroll_offset()
      let y2 = target.to_double() * line_h - scroll2 + line_h * 0.5
      session.pointer_down(0.0, y2)
      match session.read_line(target) {
        Ok(s) => if s.length() > 0 {
          checks_ok = checks_ok + 1
        }
        Err(_) => ok = false
      }
    }
    iteration = iteration + 1
    now = @task_queue.monotonic_time_us()
  }
  let final_exports_before = session.full_export_count()
  let final_text = session.text()
  let final_exports = session.full_export_count()
  if final_exports != final_exports_before + 1 {
    ok = false
  }
  if session.line_count() < lines - 100 {
    ok = false
  }
  let elapsed_ms = (now - t_start) / 1000L
  let avg_measure = if ops > 0 { measure_sum / ops.to_int64() } else { 0L }
  let prefix = match @c.r3_slice_utf16(final_text, 0, 16) {
    Some(s) => s
    None => ""
  }
  println(
    "BENCH_RESULT {\"bench\":\"bench-editor\",\"tag\":\"\{tag}\",\"seed\":\{seed},\"warmup_s\":\{warmup_s},\"sample_s\":\{sample_s},\"lines\":\{lines},\"ops\":\{ops},\"elapsed_ms\":\{elapsed_ms},\"exports_during\":\{exports_during},\"exports_final\":\{final_exports},\"avg_measure_calls\":\{avg_measure},\"max_measure_calls\":\{max_measure_calls},\"latency_p50_us\":\{be_percentile(latencies, 50.0)},\"latency_p95_us\":\{be_percentile(latencies, 95.0)},\"latency_p99_us\":\{be_percentile(latencies, 99.0)},\"latency_max_us\":\{be_percentile(latencies, 100.0)},\"range_replaces\":\{replaced},\"checks_ok\":\{checks_ok},\"final_line_count\":\{session.line_count()},\"text_prefix\":\"\{prefix}\",\"ok\":\{ok}}",
  )
  if !ok || ops == 0 {
    exit(1)
  }
}
