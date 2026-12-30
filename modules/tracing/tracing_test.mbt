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
