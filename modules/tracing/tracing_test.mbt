// Independent tests for D06 tracing clock domains, queries and ETW encoding.

///|
test "frame correlation, out-of-order/missing GPU queries and anomalies" {
  let tracer = Tracer::new()
  ignore(tracer.begin_frame(1L))
  ignore(tracer.record_cpu_phase(1L, "layout", 100L, 130L))
  ignore(tracer.record_cpu_phase(1L, "present", 200L, 190L))
  let q1 = match tracer.begin_gpu_query(1L, "draw", 1_000L) {
    Ok(id) => id
    Err(_) => fail("begin gpu query failed")
  }
  let q2 = match tracer.begin_gpu_query(1L, "copy", 2_000L) {
    Ok(id) => id
    Err(_) => fail("second gpu query failed")
  }
  // Resolve out of order: q2 before q1.
  ignore(tracer.resolve_gpu_query(q2, 2_500L))
  ignore(tracer.resolve_gpu_query(q1, 1_800L))
  let timing = tracer.frame_timing(1L)
  if timing.pending_queries != 0 {
    fail("pending query count wrong")
  }
  let mut layout_ok = false
  let mut draw_ok = false
  let mut present_invalid = false
  for p in timing.phases {
    if p.name == "layout" && p.clock == Cpu && p.duration == 30L && p.valid {
      layout_ok = true
    }
    if p.name == "draw" && p.clock == Gpu && p.duration == 800L && p.valid {
      draw_ok = true
    }
    if p.name == "present" && !p.valid && p.duration == 0L {
      present_invalid = true
    }
  }
  if !layout_ok || !draw_ok || !present_invalid {
    fail("phase correlation/duration/anomaly wrong")
  }
  // Duplicate resolve and unknown query rejected.
  match tracer.resolve_gpu_query(q1, 2_000L) {
    Err(_) => ()
    Ok(_) => fail("duplicate gpu result accepted")
  }
  match tracer.resolve_gpu_query(999, 2_000L) {
    Err(_) => ()
    Ok(_) => fail("unknown query accepted")
  }
  // Device lost drops pending queries instead of blocking.
  let q3 = match tracer.begin_gpu_query(2L, "draw", 3_000L) {
    Ok(id) => id
    Err(_) => fail("third query failed")
  }
  let dropped = tracer.device_lost()
  if dropped != 1 || tracer.dropped_queries() != 1 {
    fail("device loss did not drop pending query")
  }
  let t2 = tracer.frame_timing(2L)
  if t2.pending_queries != 0 {
    fail("dropped query counted as pending")
  }
  match tracer.resolve_gpu_query(q3, 3_100L) {
    Err(_) => ()
    Ok(_) => fail("dropped query resolved")
  }
  if tracer.anomalies().length() < 3 {
    fail("anomalies not collected")
  }
}

///|
test "ETW encoding deterministic, closed tracer late calls rejected" {
  let tracer = Tracer::new()
  let ev1 = encode_trace_event(7L, "draw", Gpu, 1_000L, 1_800L)
  let ev2 = encode_trace_event(7L, "draw", Gpu, 1_000L, 1_800L)
  if !Bytes::equal(ev1, ev2) {
    fail("trace event encoding not deterministic")
  }
  if ev1.length() < 20 || ev1[0].to_int() != 84 || ev1[4].to_int() != 7 ||
    ev1[12].to_int() != 71 {
    fail("trace event header/domain wrong")
  }
  // Backward timestamps encode zero duration, never negative.
  let back = encode_trace_event(1L, "x", Cpu, 500L, 400L)
  if !Bytes::equal(back, encode_trace_event(1L, "x", Cpu, 500L, 500L)) {
    fail("backward timestamp encoded negative duration")
  }
  // Closed tracer rejects late events and clears storage.
  tracer.close()
  if !tracer.is_closed() || tracer.begin_frame(9L) is Ok(_) ||
    tracer.record_cpu_phase(9L, "x", 0L, 1L) is Ok(_) ||
    tracer.begin_gpu_query(9L, "x", 0L) is Ok(_) {
    fail("late event accepted after close")
  }
}

///|
fn d06_percentile(values : Array[Int64], p : Int32) -> Int64 {
  let sorted = values.copy()
  let n = sorted.length()
  if n == 0 {
    return 0L
  }
  let mut i = 1
  while i < n {
    let v = sorted[i]
    let mut j = i - 1
    while j >= 0 && sorted[j] > v {
      sorted[j + 1] = sorted[j]
      j = j - 1
    }
    sorted[j + 1] = v
    i = i + 1
  }
  let idx = ((n * p + 99) / 100) - 1
  sorted[idx.max(0).min(n - 1)]
}

///|
test "counters: out-of-order, invalid frequency, lost and close rejected" {
  let tracer = Tracer::new()
  ignore(tracer.begin_frame(1L))
  ignore(tracer.begin_frame(2L))
  let q1 = match tracer.begin_gpu_query(1L, "draw1", 1_000L) {
    Ok(v) => v
    Err(_) => fail("q1 begin failed")
  }
  let q2 = match tracer.begin_gpu_query(2L, "draw2", 2_000L) {
    Ok(v) => v
    Err(_) => fail("q2 begin failed")
  }
  // Resolve a newer frame first, then an older frame: valid correlation but
  // counted separately as out-of-order completion.
  ignore(tracer.resolve_gpu_query(q2, 2_500L))
  ignore(tracer.resolve_gpu_query(q1, 1_400L))
  let t1 = tracer.frame_timing(1L)
  let t2 = tracer.frame_timing(2L)
  if t1.pending_queries != 0 || t2.pending_queries != 0 {
    fail("out-of-order results not correlated")
  }
  ignore(tracer.begin_frame(3L))
  let q3 = match tracer.begin_gpu_query(3L, "draw3", 3_000L) {
    Ok(v) => v
    Err(_) => fail("q3 begin failed")
  }
  match tracer.resolve_gpu_query_with_frequency(q3, 3_500L, false) {
    Ok(_) => ()
    Err(_) => fail("invalid-frequency resolve failed")
  }
  let t3 = tracer.frame_timing(3L)
  if t3.phases.length() != 1 || t3.phases[0].valid {
    fail("invalid frequency phase should be invalid")
  }
  // Pending query lost on device loss.
  ignore(tracer.begin_gpu_query(4L, "lost", 4_000L))
  let dropped = tracer.device_lost()
  if dropped != 1 || tracer.device_generation() != 2 {
    fail("device loss accounting wrong")
  }
  let before_close = tracer.counters()
  if before_close.out_of_order != 1 || before_close.invalid_frequency != 1 ||
    before_close.dropped_samples != 1 {
    fail(
      "counters wrong: ooo=\{before_close.out_of_order} freq=\{before_close.invalid_frequency} lost=\{before_close.dropped_samples}",
    )
  }
  tracer.close()
  ignore(tracer.begin_frame(5L))
  ignore(tracer.record_cpu_phase(5L, "x", 0L, 1L))
  ignore(tracer.begin_gpu_query(5L, "x", 0L))
  if tracer.counters().close_rejected != 3 {
    fail("close_rejected counter wrong: \{tracer.counters().close_rejected}")
  }
}

///|
test "real ETW provider writes frame/phase/generation events and QPC" {
  if qpc_frequency() <= 0L {
    fail("QPC frequency invalid")
  }
  let t0 = qpc_now_us()
  let mut spin = 0
  while spin < 10_000 {
    spin = spin + 1
  }
  let t1 = qpc_now_us()
  if t1 < t0 {
    fail("QPC moved backwards")
  }
  let tracer = Tracer::new()
  match tracer.etw_enable() {
    Ok(_) => ()
    Err(e) => fail("ETW EventRegister failed: " + e)
  }
  if !tracer.etw_enabled() {
    fail("tracer ETW not enabled")
  }
  // Advance device generation so ETW events carry generation 2.
  ignore(tracer.device_lost())
  let f1 = match tracer.begin_frame(10L) {
    Ok(_) => true
    Err(_) => false
  }
  if !f1 {
    fail("begin frame failed")
  }
  let cpu_start = qpc_now_us()
  let cpu_end = cpu_start + 30L
  ignore(tracer.record_cpu_phase(10L, "layout", cpu_start, cpu_end))
  ignore(tracer.record_cpu_phase(10L, "present", cpu_start + 40L, cpu_start + 90L))
  let q = match tracer.begin_gpu_query(10L, "draw", 1_000_000L) {
    Ok(v) => v
    Err(_) => fail("gpu query begin failed")
  }
  ignore(tracer.resolve_gpu_query(q, 1_800_000L))
  let events = etw_take_captured()
  if events.length() != 3 {
    fail("expected 3 ETW events, got \{events.length()}")
  }
  let mut cpu_count = 0
  let mut gpu_count = 0
  let mut layout_ok = false
  let mut present_ok = false
  let mut draw_ok = false
  for ev in events {
    if ev.write_hresult != 0 {
      fail("EventWrite failed: \{ev.write_hresult}")
    }
    if ev.frame_seq != 10L || ev.device_generation != 2 || !ev.valid {
      fail("ETW event frame/generation/valid mismatch")
    }
    match ev.clock {
      Cpu => {
        cpu_count = cpu_count + 1
        if ev.name == "layout" && ev.duration == 30L && ev.start == cpu_start &&
          ev.end == cpu_end {
          layout_ok = true
        }
        if ev.name == "present" && ev.duration == 50L {
          present_ok = true
        }
      }
      Gpu => {
        gpu_count = gpu_count + 1
        if ev.name == "draw" && ev.duration == 800_000L && ev.start == 1_000_000L &&
          ev.end == 1_800_000L {
          draw_ok = true
        }
      }
    }
  }
  if cpu_count != 2 || gpu_count != 1 || !layout_ok || !present_ok || !draw_ok {
    fail("ETW per-frame CPU/Present/GPU fields wrong")
  }
  let c = tracer.counters()
  if c.etw_events != 3 || c.etw_write_errors != 0 {
    fail("ETW counters wrong: events=\{c.etw_events} errors=\{c.etw_write_errors}")
  }
  let probe = etw_session_probe()
  println(
    "D06_ETW_SESSION started=\{probe.started} error=\{probe.error_code} blocked=\{probe.blocked}",
  )
  if probe.blocked && probe.error_code == 0 {
    fail("blocked ETW session probe must record an error code")
  }
  tracer.close()
  if tracer.etw_enabled() {
    fail("close did not unregister ETW provider")
  }
}

///|
test "native GPU timestamp/disjoint ring async recycle and ETW ingest" {
  for force_warp in [false, true] {
    let ring = match GpuTimestampRing::create(force_warp) {
      Ok(r) => r
      Err(e) => fail("gpu ring create (warp=\{force_warp}) failed: \{e}")
    }
    let adapter = ring.adapter_name()
    if adapter.length() == 0 || ring.is_warp() != force_warp || ring.capacity() <= 0 {
      fail("gpu ring metadata wrong: adapter=\{adapter} warp=\{ring.is_warp()}")
    }
    println(
      "D06_GPU adapter=\{adapter} warp=\{ring.is_warp()} capacity=\{ring.capacity()}",
    )
    let capacity = ring.capacity()
    // Fill every slot without polling: an extra query must be rejected and
    // counted instead of overwriting an in-flight slot.
    let begun : Array[Int64] = []
    let mut f = 0
    while f < capacity {
      match ring.begin(1L + f.to_int64(), "draw", 1) {
        Ok(_) => begun.push(1L + f.to_int64())
        Err(e) => fail("ring begin failed before capacity: " + e)
      }
      f = f + 1
    }
    match ring.begin(99L, "overflow", 1) {
      Err(_) => ()
      Ok(_) => fail("ring overflow query accepted")
    }
    let c_full = ring.counters()
    if c_full.dropped_no_slot != 1 || c_full.in_flight != capacity {
      fail(
        "ring overflow accounting wrong: dropped=\{c_full.dropped_no_slot} in_flight=\{c_full.in_flight}",
      )
    }
    let completed : Array[GpuQueryCompletion] = []
    let mut spins = 0
    while completed.length() < capacity && spins < 750 {
      ignore(ring.poll())
      for c in ring.take_ready() {
        completed.push(c)
      }
      spins = spins + 1
      if spins % 4 == 0 {
        sleep_ms(2)
      }
    }
    if completed.length() != capacity {
      let cc = ring.counters()
      fail(
        "gpu ring queries not completed: got=\{completed.length()} want=\{capacity} spins=\{spins} poll_err=\{cc.poll_errors} disjoint_inv=\{cc.disjoint_invalid} back=\{cc.backward_timestamp} in_flight=\{cc.in_flight} ready=\{cc.ready}",
      )
    }
    let seen : Array[Int64] = []
    for comp in completed {
      if comp.status != 0 || !comp.valid || comp.duration_ns < 0L ||
        comp.end_ns < comp.begin_ns || comp.name != "draw" ||
        comp.device_generation != 1 {
        fail(
          "gpu completion field wrong: status=\{comp.status} valid=\{comp.valid} dur=\{comp.duration_ns}",
        )
      }
      seen.push(comp.frame_seq)
    }
    if seen.length() != begun.length() {
      fail("completion frame count mismatch")
    }
    for seq in begun {
      let mut found = false
      for s in seen {
        if s == seq {
          found = true
        }
      }
      if !found {
        fail("missing completion for frame \{seq}")
      }
    }
    let c_after = ring.counters()
    if c_after.in_flight != 0 || c_after.ready != 0 || c_after.begin_errors != 0 ||
      c_after.poll_errors != 0 || c_after.backward_timestamp != 0 {
      fail(
        "ring counters after drain wrong: in_flight=\{c_after.in_flight} ready=\{c_after.ready} begin_err=\{c_after.begin_errors} poll_err=\{c_after.poll_errors} back=\{c_after.backward_timestamp}",
      )
    }
    // Ingest one real completion into Tracer + ETW and verify GPU event.
    let tracer = Tracer::new()
    match tracer.etw_enable() {
      Ok(_) => ()
      Err(e) => fail("etw enable: " + e)
    }
    match ring.begin(7L, "gpu_draw", 2) {
      Ok(_) => ()
      Err(e) => fail("ring begin after drain failed: " + e)
    }
    let drained : Array[GpuQueryCompletion] = []
    let mut wait = 0
    while drained.length() == 0 && wait < 2000 {
      ignore(ring.poll())
      for c in ring.take_ready() {
        drained.push(c)
      }
      wait = wait + 1
      if wait % 16 == 0 {
        sleep_ms(1)
      }
    }
    if drained.length() != 1 {
      fail("single gpu query not drained")
    }
    match tracer.record_gpu_completion(drained[0]) {
      Ok(_) => ()
      Err(e) => fail("ingest gpu completion: " + e)
    }
    let timing = tracer.frame_timing(7L)
    let mut gpu_phase_ok = false
    for p in timing.phases {
      if p.name == "gpu_draw" && p.clock == Gpu && p.device_generation == 2 &&
        p.duration == drained[0].duration_ns && p.valid {
        gpu_phase_ok = true
      }
    }
    if !gpu_phase_ok {
      fail("ingested GPU completion not correlated by frame")
    }
    let evs = etw_take_captured()
    if evs.length() != 1 || evs[0].frame_seq != 7L || evs[0].device_generation != 2 ||
      evs[0].clock != Gpu || evs[0].name != "gpu_draw" ||
      evs[0].duration != drained[0].duration_ns || evs[0].write_hresult != 0 {
      fail("GPU ETW event mismatch")
    }
    tracer.close()
    ring.release()
    match ring.begin(8L, "after_release", 2) {
      Err(_) => ()
      Ok(_) => fail("released ring accepted begin")
    }
    ring.release()
  }
}

///|
test "same scene tracing on/off three rounds P50/P95 and dropped samples" {
  let frames = 150
  let freq = qpc_frequency()
  if freq <= 0L {
    fail("QPC frequency invalid")
  }
  let on_all : Array[Array[Int64]] = []
  let off_all : Array[Array[Int64]] = []
  let mut round = 0
  while round < 3 {
    // Off round: identical synthetic scene without tracer/ETW writes.
    let off_durations : Array[Int64] = []
    let mut i = 0
    while i < frames {
      let s = qpc_now_ticks()
      let mut acc = 0
      let mut k = 0
      while k < 400 {
        acc = acc + k
        k = k + 1
      }
      let e = qpc_now_ticks()
      let ns = if e > s {
        (e - s) * 1_000_000_000L / freq
      } else {
        0L
      }
      off_durations.push(ns)
      i = i + 1
    }
    let off_p50 = d06_percentile(off_durations, 50)
    let off_p95 = d06_percentile(off_durations, 95)
    off_all.push(off_durations)
    println(
      "D06_PERF round=\{round + 1} tracing=off p50_ns=\{off_p50} p95_ns=\{off_p95} dropped=0",
    )
    // On round: same scene plus Tracer CPU phases and real ETW EventWrite.
    let tracer = Tracer::new()
    match tracer.etw_enable() {
      Ok(_) => ()
      Err(_) => fail("etw enable in perf round failed")
    }
    let on_durations : Array[Int64] = []
    i = 0
    while i < frames {
      let s = qpc_now_ticks()
      ignore(tracer.begin_frame(1L + i.to_int64()))
      let ps = qpc_now_us()
      let mut acc = 0
      let mut k = 0
      while k < 400 {
        acc = acc + k
        k = k + 1
      }
      let pe = qpc_now_us()
      ignore(tracer.record_cpu_phase(1L + i.to_int64(), "scene", ps, pe))
      ignore(tracer.record_cpu_phase(1L + i.to_int64(), "present", pe, pe + 1L))
      let e = qpc_now_ticks()
      let ns = if e > s {
        (e - s) * 1_000_000_000L / freq
      } else {
        0L
      }
      on_durations.push(ns)
      i = i + 1
    }
    let on_p50 = d06_percentile(on_durations, 50)
    let on_p95 = d06_percentile(on_durations, 95)
    let counters = tracer.counters()
    on_all.push(on_durations)
    println(
      "D06_PERF round=\{round + 1} tracing=on p50_ns=\{on_p50} p95_ns=\{on_p95} events=\{counters.etw_events} write_errors=\{counters.etw_write_errors} dropped=\{counters.dropped_samples}",
    )
    if counters.etw_write_errors != 0 || counters.etw_events < frames * 2 {
      fail("perf ETW accounting wrong")
    }
    // Drain captured ETW events so the capture buffer stays bounded.
    let captured = etw_take_captured()
    if captured.length() != frames * 2 {
      fail("perf captured event count wrong: \{captured.length()}")
    }
    tracer.close()
    round = round + 1
  }
  if on_all.length() != 3 || off_all.length() != 3 {
    fail("perf rounds missing")
  }
}
