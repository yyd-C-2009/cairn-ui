// D06 performance tracing: frame-sequence correlation, CPU phase events and
// asynchronous GPU timestamp queries with separate clock domains, anomaly
// reporting, ETW-style binary event encoding and lifetime handling.

///|
#derive(Eq, Debug)
pub(all) enum TraceClock {
  Cpu
  Gpu
}

///|
pub(all) struct PhaseTiming {
  frame_seq : Int64
  name : String
  clock : TraceClock
  start : Int64
  end : Int64
  duration : Int64
  valid : Bool
  device_generation : Int32
}

///|
pub(all) struct FrameTiming {
  frame_seq : Int64
  phases : Array[PhaseTiming]
  pending_queries : Int32
  anomalies : Array[String]
}

///|
pub(all) struct TraceCounters {
  dropped_samples : Int32
  out_of_order : Int32
  invalid_frequency : Int32
  close_rejected : Int32
  etw_events : Int32
  etw_write_errors : Int32
}

///|
pub struct TraceQuery {
  id : Int32
  frame_seq : Int64
  name : String
  begin_ns : Int64
  mut end_ns : Int64?
  mut state : Int32
  device_generation : Int32
}

///|
pub struct Tracer {
  priv mut next_query : Int32
  priv mut queries : Array[TraceQuery]
  priv mut phases : Array[PhaseTiming]
  priv anomalies : Array[String]
  priv mut closed : Bool
  priv mut current_frame : Int64
  priv mut device_generation : Int32
  priv mut dropped_samples : Int32
  priv mut out_of_order : Int32
  priv mut invalid_frequency : Int32
  priv mut close_rejected : Int32
  priv mut etw_events : Int32
  priv mut etw_write_errors : Int32
  priv mut last_resolved_frame : Int64
  priv mut has_resolved_frame : Bool
  priv mut etw_handle : UInt64
}

///|
pub fn Tracer::new() -> Tracer {
  {
    next_query: 1,
    queries: [],
    phases: [],
    anomalies: [],
    closed: false,
    current_frame: 0L,
    device_generation: 1,
    dropped_samples: 0,
    out_of_order: 0,
    invalid_frequency: 0,
    close_rejected: 0,
    etw_events: 0,
    etw_write_errors: 0,
    last_resolved_frame: 0L,
    has_resolved_frame: false,
    etw_handle: 0UL,
  }
}

///|
pub fn Tracer::begin_frame(self : Tracer, seq : Int64) -> Result[Unit, String] {
  if self.closed {
    self.close_rejected = self.close_rejected + 1
    return Err("tracer is closed")
  }
  if seq <= self.current_frame {
    self.anomalies.push("non_monotonic_frame_seq")
  }
  self.current_frame = seq
  Ok(())
}

///|
/// Record a CPU phase (microsecond domain). End < start is flagged and never
/// reported as a negative duration.
pub fn Tracer::record_cpu_phase(
  self : Tracer,
  seq : Int64,
  name : String,
  start_us : Int64,
  end_us : Int64,
) -> Result[Unit, String] {
  if self.closed {
    self.close_rejected = self.close_rejected + 1
    return Err("tracer is closed")
  }
  let gen = self.device_generation
  if end_us < start_us {
    self.anomalies.push("backward_cpu_phase:" + name)
    self.phases.push({
      frame_seq: seq,
      name,
      clock: Cpu,
      start: start_us,
      end: end_us,
      duration: 0L,
      valid: false,
      device_generation: gen,
    })
    self.emit_etw(seq, name, Cpu, start_us, end_us, 0L, false, gen)
    return Ok(())
  }
  self.phases.push({
    frame_seq: seq,
    name,
    clock: Cpu,
    start: start_us,
    end: end_us,
    duration: end_us - start_us,
    valid: true,
    device_generation: gen,
  })
  self.emit_etw(seq, name, Cpu, start_us, end_us, end_us - start_us, true, gen)
  Ok(())
}

///|
fn Tracer::emit_etw(
  self : Tracer,
  seq : Int64,
  name : String,
  clock : TraceClock,
  start : Int64,
  end : Int64,
  duration : Int64,
  valid : Bool,
  generation : Int32,
) -> Unit {
  if self.etw_handle != 0UL && !self.closed {
    self.etw_events = self.etw_events + 1
    let hr = etw_write_event(
      self.etw_handle,
      seq,
      generation,
      clock,
      start,
      end,
      duration,
      valid,
      name,
    )
    if hr != 0 {
      self.etw_write_errors = self.etw_write_errors + 1
    }
  }
}

///|
/// Begin an asynchronous GPU query (timestamp in nanosecond GPU clock domain).
/// Non-blocking; result arrives later via `resolve_gpu_query`.
pub fn Tracer::begin_gpu_query(
  self : Tracer,
  seq : Int64,
  name : String,
  begin_ns : Int64,
) -> Result[Int32, String] {
  if self.closed {
    self.close_rejected = self.close_rejected + 1
    return Err("tracer is closed")
  }
  let id = self.next_query
  self.next_query = self.next_query + 1
  self.queries.push({
    id,
    frame_seq: seq,
    name,
    begin_ns,
    end_ns: None,
    state: 1,
    device_generation: self.device_generation,
  })
  Ok(id)
}

///|
pub fn Tracer::resolve_gpu_query(
  self : Tracer,
  id : Int32,
  end_ns : Int64,
) -> Result[Unit, String] {
  self.resolve_gpu_query_with_frequency(id, end_ns, true)
}

///|
pub fn Tracer::resolve_gpu_query_with_frequency(
  self : Tracer,
  id : Int32,
  end_ns : Int64,
  valid_frequency : Bool,
) -> Result[Unit, String] {
  if self.closed {
    self.close_rejected = self.close_rejected + 1
    return Err("tracer is closed")
  }
  for i in 0..<self.queries.length() {
    if self.queries[i].id == id {
      if self.queries[i].state != 1 {
        self.anomalies.push("duplicate_gpu_result")
        return Err("query already resolved or dropped")
      }
      let seq = self.queries[i].frame_seq
      let name = self.queries[i].name
      let begin_ns = self.queries[i].begin_ns
      let gen = self.queries[i].device_generation
      if self.has_resolved_frame && seq < self.last_resolved_frame {
        self.out_of_order = self.out_of_order + 1
        self.anomalies.push("out_of_order_gpu_result:" + name)
      }
      if !self.has_resolved_frame || seq > self.last_resolved_frame {
        self.last_resolved_frame = seq
      }
      self.has_resolved_frame = true
      if !valid_frequency {
        self.invalid_frequency = self.invalid_frequency + 1
        self.anomalies.push("invalid_gpu_frequency:" + name)
        self.queries[i].end_ns = Some(begin_ns)
        self.queries[i].state = 4
        self.emit_etw(seq, name, Gpu, begin_ns, begin_ns, 0L, false, gen)
        return Ok(())
      }
      if end_ns < begin_ns {
        self.anomalies.push("backward_gpu_query")
        self.queries[i].end_ns = Some(begin_ns)
      } else {
        self.queries[i].end_ns = Some(end_ns)
      }
      self.queries[i].state = 2
      let eff_end = match self.queries[i].end_ns {
        Some(v) => v
        None => begin_ns
      }
      self.emit_etw(
        seq,
        name,
        Gpu,
        begin_ns,
        eff_end,
        (eff_end - begin_ns).max(0L),
        eff_end >= begin_ns,
        gen,
      )
      return Ok(())
    }
  }
  self.anomalies.push("unknown_gpu_query")
  Err("unknown query id")
}

///|
/// Device loss drops all pending queries (never blocks waiting for them).
pub fn Tracer::device_lost(self : Tracer) -> Int32 {
  let mut dropped = 0
  for i in 0..<self.queries.length() {
    if self.queries[i].state == 1 {
      self.queries[i].state = 3
      dropped = dropped + 1
    }
  }
  self.dropped_samples = self.dropped_samples + dropped
  self.device_generation = self.device_generation + 1
  self.anomalies.push("device_lost_queries_dropped")
  dropped
}

///|
pub fn Tracer::dropped_queries(self : Tracer) -> Int32 {
  let mut dropped = 0
  for q in self.queries {
    if q.state == 3 {
      dropped = dropped + 1
    }
  }
  dropped
}

///|
pub fn Tracer::frame_timing(self : Tracer, seq : Int64) -> FrameTiming {
  let out : Array[PhaseTiming] = []
  let anomalies : Array[String] = []
  let mut pending = 0
  for p in self.phases {
    if p.frame_seq == seq {
      out.push(p)
      if !p.valid {
        anomalies.push("invalid_phase:" + p.name)
      }
    }
  }
  for q in self.queries {
    if q.frame_seq == seq {
      if q.state == 1 {
        pending = pending + 1
        anomalies.push("missing_gpu_result:" + q.name)
      } else if q.state == 3 {
        anomalies.push("dropped_gpu_query:" + q.name)
      } else if q.state == 4 {
        anomalies.push("invalid_gpu_frequency:" + q.name)
        out.push({
          frame_seq: seq,
          name: q.name,
          clock: Gpu,
          start: q.begin_ns,
          end: q.begin_ns,
          duration: 0L,
          valid: false,
          device_generation: q.device_generation,
        })
      } else if q.state == 2 {
        let end_v = match q.end_ns {
          Some(v) => v
          None => q.begin_ns
        }
        out.push({
          frame_seq: seq,
          name: q.name,
          clock: Gpu,
          start: q.begin_ns,
          end: end_v,
          duration: (end_v - q.begin_ns).max(0L),
          valid: end_v >= q.begin_ns,
          device_generation: q.device_generation,
        })
      }
    }
  }
  { frame_seq: seq, phases: out, pending_queries: pending, anomalies }
}

///|
pub fn Tracer::anomalies(self : Tracer) -> Array[String] {
  self.anomalies.copy()
}

///|
pub fn Tracer::counters(self : Tracer) -> TraceCounters {
  {
    dropped_samples: self.dropped_samples,
    out_of_order: self.out_of_order,
    invalid_frequency: self.invalid_frequency,
    close_rejected: self.close_rejected,
    etw_events: self.etw_events,
    etw_write_errors: self.etw_write_errors,
  }
}

///|
pub fn Tracer::device_generation(self : Tracer) -> Int32 {
  self.device_generation
}

///|
pub fn Tracer::etw_enable(self : Tracer) -> Result[Unit, String] {
  if self.closed {
    self.close_rejected = self.close_rejected + 1
    return Err("tracer is closed")
  }
  if self.etw_handle != 0UL {
    return Ok(())
  }
  let handle = etw_register()
  if handle == 0UL {
    Err("EventRegister failed")
  } else {
    self.etw_handle = handle
    Ok(())
  }
}

///|
pub fn Tracer::etw_enabled(self : Tracer) -> Bool {
  self.etw_handle != 0UL && !self.closed
}

///|
/// Ingest a real native GPU query completion (D3D11 timestamp/disjoint ring)
/// into the tracer: correlates by frame sequence, counts anomalies and emits an
/// ETW event carrying the device generation.
pub fn Tracer::record_gpu_completion(
  self : Tracer,
  comp : GpuQueryCompletion,
) -> Result[Unit, String] {
  if self.closed {
    self.close_rejected = self.close_rejected + 1
    return Err("tracer is closed")
  }
  if self.has_resolved_frame && comp.frame_seq < self.last_resolved_frame {
    self.out_of_order = self.out_of_order + 1
    self.anomalies.push("out_of_order_gpu_result:" + comp.name)
  }
  if !self.has_resolved_frame || comp.frame_seq > self.last_resolved_frame {
    self.last_resolved_frame = comp.frame_seq
  }
  self.has_resolved_frame = true
  if comp.status == 1 {
    self.invalid_frequency = self.invalid_frequency + 1
    self.anomalies.push("invalid_gpu_frequency:" + comp.name)
  } else if !comp.valid {
    self.anomalies.push("gpu_query_status:" + comp.status.to_string() + ":" + comp.name)
  }
  self.phases.push({
    frame_seq: comp.frame_seq,
    name: comp.name,
    clock: Gpu,
    start: comp.begin_ns,
    end: comp.end_ns,
    duration: comp.duration_ns,
    valid: comp.valid,
    device_generation: comp.device_generation,
  })
  self.emit_etw(
    comp.frame_seq,
    comp.name,
    Gpu,
    comp.begin_ns,
    comp.end_ns,
    comp.duration_ns,
    comp.valid,
    comp.device_generation,
  )
  Ok(())
}

///|
pub fn Tracer::close(self : Tracer) -> Unit {
  if !self.closed {
    self.closed = true
    self.queries = []
    self.phases = []
    if self.etw_handle != 0UL {
      etw_unregister(self.etw_handle)
      self.etw_handle = 0UL
    }
  }
}

///|
pub fn Tracer::is_closed(self : Tracer) -> Bool {
  self.closed
}

///|
/// Deterministic ETW-style event encoding. Durations are preserved in their
/// source clock domain; encoder never mixes fields from different clocks.
pub fn encode_trace_event(
  seq : Int64,
  name : String,
  clock : TraceClock,
  start : Int64,
  end : Int64,
) -> Bytes {
  let out : Array[Byte] = []
  out.push(b'T')
  out.push(b'R')
  out.push(b'C')
  out.push(b'1')
  let seq_u = seq.reinterpret_as_uint64()
  for i in 0..<8 {
    out.push(((seq_u >> (8 * i)) & 0xFFUL).to_byte())
  }
  out.push(match clock {
    Cpu => b'C'
    Gpu => b'G'
  })
  let dur = (end - start).max(0L)
  let dur_u = dur.reinterpret_as_uint64()
  for i in 0..<8 {
    out.push(((dur_u >> (8 * i)) & 0xFFUL).to_byte())
  }
  let bytes = @utf8.encode(name)
  out.push((bytes.length() & 0xFF).to_byte())
  for b in bytes {
    out.push(b)
  }
  Bytes::from_array(out[:])
}
