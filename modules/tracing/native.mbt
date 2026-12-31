// D06 native tracing FFI: QPC clock, real ETW provider registration/writes and
// D3D11 timestamp/disjoint query ring. All handles are opaque 64-bit values;
// strings cross the boundary as borrowed UTF-8 byte buffers.

///|
#borrow(name)
extern "C" fn c_trace_etw_write(
  handle : UInt64,
  frame_seq : Int64,
  device_generation : Int32,
  clock_domain : Int32,
  start : Int64,
  end : Int64,
  duration : Int64,
  valid : Int32,
  name : Bytes,
  name_len : Int32,
) -> Int32 = "cairn_trace_etw_write"

///|
extern "C" fn c_trace_sleep_ms(ms : Int32) -> Unit = "cairn_trace_sleep_ms"

///|
extern "C" fn c_trace_qpc_frequency() -> Int64 = "cairn_trace_qpc_frequency"

///|
extern "C" fn c_trace_qpc_now_ticks() -> Int64 = "cairn_trace_qpc_now_ticks"

///|
extern "C" fn c_trace_qpc_now_us() -> Int64 = "cairn_trace_qpc_now_us"

///|
extern "C" fn c_trace_etw_register() -> UInt64 = "cairn_trace_etw_register"

///|
extern "C" fn c_trace_etw_unregister(handle : UInt64) -> Unit = "cairn_trace_etw_unregister"

///|
extern "C" fn c_trace_etw_capture_count() -> Int32 = "cairn_trace_etw_capture_count"

///|
extern "C" fn c_trace_etw_capture_dropped() -> Int32 = "cairn_trace_etw_capture_dropped"

///|
extern "C" fn c_trace_etw_capture_pop() -> Int32 = "cairn_trace_etw_capture_pop"

///|
extern "C" fn c_trace_etw_last_seq() -> Int64 = "cairn_trace_etw_last_seq"

///|
extern "C" fn c_trace_etw_last_gen() -> Int32 = "cairn_trace_etw_last_gen"

///|
extern "C" fn c_trace_etw_last_clock() -> Int32 = "cairn_trace_etw_last_clock"

///|
extern "C" fn c_trace_etw_last_start() -> Int64 = "cairn_trace_etw_last_start"

///|
extern "C" fn c_trace_etw_last_end() -> Int64 = "cairn_trace_etw_last_end"

///|
extern "C" fn c_trace_etw_last_duration() -> Int64 = "cairn_trace_etw_last_duration"

///|
extern "C" fn c_trace_etw_last_valid() -> Int32 = "cairn_trace_etw_last_valid"

///|
extern "C" fn c_trace_etw_last_hresult() -> Int32 = "cairn_trace_etw_last_hresult"

///|
extern "C" fn c_trace_etw_last_name() -> Bytes = "cairn_trace_etw_last_name"

///|
extern "C" fn c_trace_etw_session_probe() -> Int32 = "cairn_trace_etw_session_probe"

///|
extern "C" fn c_trace_etw_probe_error() -> Int32 = "cairn_trace_etw_probe_error"

///|
extern "C" fn c_trace_gpu_create(force_warp : Int32) -> UInt64 = "cairn_trace_gpu_create"

///|
extern "C" fn c_trace_gpu_create_attached(device_ptr : UInt64, force_warp : Int32) -> UInt64 = "cairn_trace_gpu_create_attached"

///|
#borrow(name)
extern "C" fn c_trace_gpu_begin_range(
  handle : UInt64,
  frame_seq : Int64,
  name : Bytes,
  name_len : Int32,
  device_generation : Int32,
) -> Int32 = "cairn_trace_gpu_begin_range"

///|
extern "C" fn c_trace_gpu_end_range(handle : UInt64) -> Int32 = "cairn_trace_gpu_end_range"

///|
extern "C" fn c_trace_gpu_release(handle : UInt64) -> Unit = "cairn_trace_gpu_release"

///|
extern "C" fn c_trace_gpu_adapter(handle : UInt64) -> Bytes = "cairn_trace_gpu_adapter"

///|
extern "C" fn c_trace_gpu_is_warp(handle : UInt64) -> Int32 = "cairn_trace_gpu_is_warp"

///|
extern "C" fn c_trace_gpu_capacity(handle : UInt64) -> Int32 = "cairn_trace_gpu_capacity"

///|
#borrow(name)
extern "C" fn c_trace_gpu_begin(
  handle : UInt64,
  frame_seq : Int64,
  name : Bytes,
  name_len : Int32,
  device_generation : Int32,
) -> Int32 = "cairn_trace_gpu_begin"

///|
extern "C" fn c_trace_gpu_poll(handle : UInt64) -> Int32 = "cairn_trace_gpu_poll"

///|
extern "C" fn c_trace_gpu_pop_ready(handle : UInt64) -> Int32 = "cairn_trace_gpu_pop_ready"

///|
extern "C" fn c_trace_gpu_res_seq() -> Int64 = "cairn_trace_gpu_res_seq"

///|
extern "C" fn c_trace_gpu_res_begin() -> Int64 = "cairn_trace_gpu_res_begin"

///|
extern "C" fn c_trace_gpu_res_end() -> Int64 = "cairn_trace_gpu_res_end"

///|
extern "C" fn c_trace_gpu_res_status() -> Int32 = "cairn_trace_gpu_res_status"

///|
extern "C" fn c_trace_gpu_res_gen() -> Int32 = "cairn_trace_gpu_res_gen"

///|
extern "C" fn c_trace_gpu_res_name() -> Bytes = "cairn_trace_gpu_res_name"

///|
extern "C" fn c_trace_gpu_counter(handle : UInt64, which : Int32) -> Int32 = "cairn_trace_gpu_counter"

///|
pub fn sleep_ms(ms : Int32) -> Unit {
  c_trace_sleep_ms(ms)
}

///|
pub fn qpc_frequency() -> Int64 {
  c_trace_qpc_frequency()
}

///|
pub fn qpc_now_ticks() -> Int64 {
  c_trace_qpc_now_ticks()
}

///|
pub fn qpc_now_us() -> Int64 {
  c_trace_qpc_now_us()
}

///|
pub(all) struct EtwSessionProbe {
  started : Bool
  error_code : Int32
  blocked : Bool
}

///|
pub fn etw_session_probe() -> EtwSessionProbe {
  let started = c_trace_etw_session_probe() != 0
  let err = c_trace_etw_probe_error()
  { started, error_code: err, blocked: !started }
}

///|
pub(all) struct TraceEventRecord {
  frame_seq : Int64
  device_generation : Int32
  clock : TraceClock
  start : Int64
  end : Int64
  duration : Int64
  valid : Bool
  write_hresult : Int32
  name : String
}

///|
pub fn etw_capture_count() -> Int32 {
  c_trace_etw_capture_count()
}

///|
pub fn etw_capture_dropped() -> Int32 {
  c_trace_etw_capture_dropped()
}

///|
pub fn etw_take_captured() -> Array[TraceEventRecord] {
  let out : Array[TraceEventRecord] = []
  while c_trace_etw_capture_pop() != 0 {
    let clock = if c_trace_etw_last_clock() == 1 {
      Gpu
    } else {
      Cpu
    }
    out.push({
      frame_seq: c_trace_etw_last_seq(),
      device_generation: c_trace_etw_last_gen(),
      clock,
      start: c_trace_etw_last_start(),
      end: c_trace_etw_last_end(),
      duration: c_trace_etw_last_duration(),
      valid: c_trace_etw_last_valid() != 0,
      write_hresult: c_trace_etw_last_hresult(),
      name: @utf8.decode_lossy(c_trace_etw_last_name()),
    })
  }
  out
}

///|
fn etw_register() -> UInt64 {
  c_trace_etw_register()
}

///|
fn etw_unregister(handle : UInt64) -> Unit {
  c_trace_etw_unregister(handle)
}

///|
fn etw_write_event(
  handle : UInt64,
  frame_seq : Int64,
  device_generation : Int32,
  clock : TraceClock,
  start : Int64,
  end : Int64,
  duration : Int64,
  valid : Bool,
  name : String,
) -> Int32 {
  let bytes = @utf8.encode(name)
  c_trace_etw_write(
    handle,
    frame_seq,
    device_generation,
    if clock == Gpu {
      1
    } else {
      0
    },
    start,
    end,
    duration,
    if valid {
      1
    } else {
      0
    },
    bytes,
    bytes.length(),
  )
}

///|
pub(all) struct GpuRingCounters {
  dropped_no_slot : Int32
  invalid_frequency : Int32
  disjoint_invalid : Int32
  begin_errors : Int32
  poll_errors : Int32
  backward_timestamp : Int32
  in_flight : Int32
  ready : Int32
  capacity : Int32
}

///|
pub(all) struct GpuQueryCompletion {
  slot : Int32
  frame_seq : Int64
  name : String
  begin_ns : Int64
  end_ns : Int64
  duration_ns : Int64
  valid : Bool
  status : Int32
  device_generation : Int32
}

///|
pub struct GpuTimestampRing {
  priv mut handle : UInt64
  priv mut released : Bool
}

///|
pub fn GpuTimestampRing::create(force_warp : Bool) -> Result[GpuTimestampRing, String] {
  let handle = c_trace_gpu_create(if force_warp {
    1
  } else {
    0
  })
  if handle == 0 {
    if force_warp {
      Err("D3D11 WARP device/query ring creation failed")
    } else {
      Err("D3D11 hardware device/query ring creation failed")
    }
  } else {
    Ok({ handle, released: false })
  }
}

///|
/// Creates a timestamp ring attached to the caller's real ID3D11Device (for
/// example the device owned by the window GraphicsStack). Query markers are
/// issued on that same immediate context and never on an unrelated device.
pub fn GpuTimestampRing::create_attached(
  device_ptr : UInt64,
) -> Result[GpuTimestampRing, String] {
  if device_ptr == 0UL {
    return Err("attached GPU ring requires a live ID3D11Device pointer")
  }
  let handle = c_trace_gpu_create_attached(device_ptr, 0)
  if handle == 0 {
    return Err("failed to attach timestamp ring to render device")
  }
  Ok({ handle, released: false })
}

///|
/// Issues only the begin marker (disjoint + timestamp begin) on the shared
/// immediate context. Call `end_range` after the measured render commands.
pub fn GpuTimestampRing::begin_range(
  self : GpuTimestampRing,
  frame_seq : Int64,
  name : String,
  device_generation : Int32,
) -> Result[Int32, String] {
  if self.released || self.handle == 0 {
    return Err("gpu query ring is released")
  }
  let bytes = @utf8.encode(name)
  let slot = c_trace_gpu_begin_range(
    self.handle,
    frame_seq,
    bytes,
    bytes.length(),
    device_generation,
  )
  if slot >= 0 {
    Ok(slot)
  } else if slot == -1 {
    Err("gpu query ring full")
  } else {
    Err("gpu query begin_range failed")
  }
}

///|
pub fn GpuTimestampRing::end_range(self : GpuTimestampRing) -> Bool {
  if self.released || self.handle == 0 {
    false
  } else {
    c_trace_gpu_end_range(self.handle) == 1
  }
}

///|
pub fn GpuTimestampRing::adapter_name(self : GpuTimestampRing) -> String {
  if self.released || self.handle == 0 {
    ""
  } else {
    @utf8.decode_lossy(c_trace_gpu_adapter(self.handle))
  }
}

///|
pub fn GpuTimestampRing::is_warp(self : GpuTimestampRing) -> Bool {
  if self.released || self.handle == 0 {
    false
  } else {
    c_trace_gpu_is_warp(self.handle) != 0
  }
}

///|
pub fn GpuTimestampRing::capacity(self : GpuTimestampRing) -> Int32 {
  if self.released || self.handle == 0 {
    0
  } else {
    c_trace_gpu_capacity(self.handle)
  }
}

///|
pub fn GpuTimestampRing::begin(
  self : GpuTimestampRing,
  frame_seq : Int64,
  name : String,
  device_generation : Int32,
) -> Result[Int32, String] {
  if self.released || self.handle == 0 {
    return Err("gpu query ring is released")
  }
  let bytes = @utf8.encode(name)
  let slot = c_trace_gpu_begin(
    self.handle,
    frame_seq,
    bytes,
    bytes.length(),
    device_generation,
  )
  if slot >= 0 {
    Ok(slot)
  } else if slot == -1 {
    Err("gpu query ring full")
  } else {
    Err("gpu query begin failed")
  }
}

///|
pub fn GpuTimestampRing::poll(self : GpuTimestampRing) -> Int32 {
  if self.released || self.handle == 0 {
    0
  } else {
    c_trace_gpu_poll(self.handle)
  }
}

///|
pub fn GpuTimestampRing::take_ready(self : GpuTimestampRing) -> Array[GpuQueryCompletion] {
  let out : Array[GpuQueryCompletion] = []
  if self.released || self.handle == 0 {
    return out
  }
  while true {
    let slot = c_trace_gpu_pop_ready(self.handle)
    if slot < 0 {
      break
    }
    let begin_ns = c_trace_gpu_res_begin()
    let end_ns = c_trace_gpu_res_end()
    let status = c_trace_gpu_res_status()
    let valid = status == 0
    let duration_ns = if valid && end_ns >= begin_ns {
      end_ns - begin_ns
    } else {
      0L
    }
    out.push({
      slot,
      frame_seq: c_trace_gpu_res_seq(),
      name: @utf8.decode_lossy(c_trace_gpu_res_name()),
      begin_ns,
      end_ns,
      duration_ns,
      valid,
      status,
      device_generation: c_trace_gpu_res_gen(),
    })
  }
  out
}

///|
pub fn GpuTimestampRing::counters(self : GpuTimestampRing) -> GpuRingCounters {
  if self.released || self.handle == 0 {
    {
      dropped_no_slot: 0,
      invalid_frequency: 0,
      disjoint_invalid: 0,
      begin_errors: 0,
      poll_errors: 0,
      backward_timestamp: 0,
      in_flight: 0,
      ready: 0,
      capacity: 0,
    }
  } else {
    {
      dropped_no_slot: c_trace_gpu_counter(self.handle, 0),
      invalid_frequency: c_trace_gpu_counter(self.handle, 1),
      disjoint_invalid: c_trace_gpu_counter(self.handle, 2),
      begin_errors: c_trace_gpu_counter(self.handle, 3),
      poll_errors: c_trace_gpu_counter(self.handle, 4),
      in_flight: c_trace_gpu_counter(self.handle, 5),
      ready: c_trace_gpu_counter(self.handle, 6),
      backward_timestamp: c_trace_gpu_counter(self.handle, 7),
      capacity: c_trace_gpu_counter(self.handle, 8),
    }
  }
}

///|
pub fn GpuTimestampRing::release(self : GpuTimestampRing) -> Unit {
  if !self.released && self.handle != 0 {
    c_trace_gpu_release(self.handle)
    self.handle = 0
  }
  self.released = true
}
