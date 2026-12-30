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
}

///|
pub(all) struct FrameTiming {
  frame_seq : Int64
  phases : Array[PhaseTiming]
  pending_queries : Int32
  anomalies : Array[String]
}

///|
pub struct TraceQuery {
  id : Int32
  frame_seq : Int64
  name : String
  begin_ns : Int64
  mut end_ns : Int64?
  mut state : Int32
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
  }
}

///|
pub fn Tracer::begin_frame(self : Tracer, seq : Int64) -> Result[Unit, String] {
  if self.closed {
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
    return Err("tracer is closed")
  }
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
    })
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
  })
  Ok(())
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
  })
  Ok(id)
}

///|
pub fn Tracer::resolve_gpu_query(
  self : Tracer,
  id : Int32,
  end_ns : Int64,
) -> Result[Unit, String] {
  if self.closed {
    return Err("tracer is closed")
  }
  for i in 0..<self.queries.length() {
    if self.queries[i].id == id {
      if self.queries[i].state != 1 {
        self.anomalies.push("duplicate_gpu_result")
        return Err("query already resolved or dropped")
      }
      if end_ns < self.queries[i].begin_ns {
        self.anomalies.push("backward_gpu_query")
        self.queries[i].end_ns = Some(self.queries[i].begin_ns)
      } else {
        self.queries[i].end_ns = Some(end_ns)
      }
      self.queries[i].state = 2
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
pub fn Tracer::close(self : Tracer) -> Unit {
  if !self.closed {
    self.closed = true
    self.queries = []
    self.phases = []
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
