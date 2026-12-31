// D04 real native D3D11 offscreen canvas host wrapper.
//
// FFI conventions: opaque UInt64 host handles, fixed-width integers/doubles,
// UTF-8 Bytes allocated by the native stub for adapter names, borrowed Bytes
// for upload payloads, owned Bytes returned for full-image readback. No
// MoonBit GC pointers are retained across calls or threads.

///|
#derive(Eq, Debug)
pub(all) enum CanvasGpuKind {
  Hardware
  Warp
}

///|
#derive(Eq, Debug)
pub(all) enum CanvasGpuFormat {
  Bgra8
  Rgba8
}

///|
extern "C" fn cairn_canvas_host_create(
  kind : Int32,
  width : Int32,
  height : Int32,
  format : Int32,
) -> UInt64 = "cairn_canvas_host_create"

///|
/// Creates an offscreen canvas host that borrows the given ID3D11Device and
/// its immediate context (AddRef'ed, shared with the application renderer).
extern "C" fn cairn_canvas_host_create_attached(
  device_ptr : UInt64,
  width : Int32,
  height : Int32,
  format : Int32,
) -> UInt64 = "cairn_canvas_host_create_attached"

///|
extern "C" fn cairn_canvas_host_release(host : UInt64) = "cairn_canvas_host_release"

///|
extern "C" fn cairn_canvas_host_last_hresult() -> Int32 = "cairn_canvas_host_last_hresult"

///|
extern "C" fn cairn_canvas_host_last_stage() -> Int32 = "cairn_canvas_host_last_stage"

///|
extern "C" fn cairn_canvas_host_adapter_name(host : UInt64) -> Bytes = "cairn_canvas_host_adapter_name"

///|
extern "C" fn cairn_canvas_host_adapter_is_software(host : UInt64) -> Int32 = "cairn_canvas_host_adapter_is_software"

///|
extern "C" fn cairn_canvas_host_vendor_id(host : UInt64) -> UInt32 = "cairn_canvas_host_vendor_id"

///|
extern "C" fn cairn_canvas_host_device_id(host : UInt64) -> UInt32 = "cairn_canvas_host_device_id"

///|
extern "C" fn cairn_canvas_host_feature_level(host : UInt64) -> Int32 = "cairn_canvas_host_feature_level"

///|
extern "C" fn cairn_canvas_host_luid_low(host : UInt64) -> UInt32 = "cairn_canvas_host_luid_low"

///|
extern "C" fn cairn_canvas_host_luid_high(host : UInt64) -> Int32 = "cairn_canvas_host_luid_high"

///|
extern "C" fn cairn_canvas_host_generation(host : UInt64) -> Int32 = "cairn_canvas_host_generation"

///|
extern "C" fn cairn_canvas_host_active_handle(host : UInt64) -> Int32 = "cairn_canvas_host_active_handle"

///|
extern "C" fn cairn_canvas_host_vertex_count(host : UInt64) -> Int32 = "cairn_canvas_host_vertex_count"

///|
extern "C" fn cairn_canvas_host_last_row_pitch(host : UInt64) -> Int32 = "cairn_canvas_host_last_row_pitch"

///|
#borrow(data)
extern "C" fn cairn_canvas_host_upload(
  host : UInt64,
  resource_generation : Int32,
  data_version : Int64,
  data : Bytes,
  data_len : Int32,
) -> Int32 = "cairn_canvas_host_upload"

///|
extern "C" fn cairn_canvas_host_draw(
  host : UInt64,
  resource_generation : Int32,
  handle_slot : Int32,
  handle_generation : Int32,
  clear_argb : UInt32,
) -> Int32 = "cairn_canvas_host_draw"

///|
extern "C" fn cairn_canvas_host_readback(host : UInt64) -> Bytes = "cairn_canvas_host_readback"

///|
extern "C" fn cairn_canvas_host_simulate_rebuild(host : UInt64) -> Int32 = "cairn_canvas_host_simulate_rebuild"

///|
extern "C" fn cairn_canvas_native_live_hosts() -> Int32 = "cairn_canvas_native_live_hosts"

///|
extern "C" fn cairn_canvas_native_live_devices() -> Int32 = "cairn_canvas_native_live_devices"

///|
extern "C" fn cairn_canvas_native_live_textures() -> Int32 = "cairn_canvas_native_live_textures"

///|
extern "C" fn cairn_canvas_native_live_buffers() -> Int32 = "cairn_canvas_native_live_buffers"

///|
extern "C" fn cairn_canvas_native_created_textures() -> Int32 = "cairn_canvas_native_created_textures"

///|
extern "C" fn cairn_canvas_native_destroyed_textures() -> Int32 = "cairn_canvas_native_destroyed_textures"

///|
extern "C" fn cairn_canvas_native_created_buffers() -> Int32 = "cairn_canvas_native_created_buffers"

///|
extern "C" fn cairn_canvas_native_destroyed_buffers() -> Int32 = "cairn_canvas_native_destroyed_buffers"

///|
/// Process-wide native host/device/texture/buffer live counts for lifetime
/// verification. Single render thread; tests run with max_concurrent_tests=1.
pub fn canvas_native_live_hosts() -> Int32 {
  cairn_canvas_native_live_hosts()
}

///|
pub fn canvas_native_live_devices() -> Int32 {
  cairn_canvas_native_live_devices()
}

///|
pub fn canvas_native_live_textures() -> Int32 {
  cairn_canvas_native_live_textures()
}

///|
pub fn canvas_native_live_buffers() -> Int32 {
  cairn_canvas_native_live_buffers()
}

///|
pub fn canvas_native_created_textures() -> Int32 {
  cairn_canvas_native_created_textures()
}

///|
pub fn canvas_native_destroyed_textures() -> Int32 {
  cairn_canvas_native_destroyed_textures()
}

///|
pub fn canvas_native_created_buffers() -> Int32 {
  cairn_canvas_native_created_buffers()
}

///|
pub fn canvas_native_destroyed_buffers() -> Int32 {
  cairn_canvas_native_destroyed_buffers()
}

///|
fn canvas_stage_name(code : Int32) -> String {
  match code {
    1 => "D3D11CreateDevice"
    2 => "IDXGIDevice"
    3 => "IDXGIAdapter"
    4 => "GetAdapterDesc"
    5 => "CreateTexture2D(target)"
    6 => "CreateRenderTargetView"
    7 => "CreateTexture2D(staging)"
    8 => "CreateVertexShader"
    9 => "CreatePixelShader"
    10 => "CreateInputLayout"
    11 => "CreateBuffer(vertex)"
    12 => "Map(vertex)"
    13 => "ParseCommandStream"
    14 => "Draw"
    15 => "ReadbackCopyResource"
    16 => "ReadbackMap"
    17 => "ReadbackBuffer"
    18 => "StaleGenerationOrHandle"
    19 => "Rebuild"
    20 => "CreateBlendState"
    21 => "CreateRasterizerState"
    22 => "LoadD3DCompiler"
    23 => "D3DCompile"
    24 => "InvalidArgument"
    25 => "InvalidHandle"
    _ => "unknown"
  }
}

///|
fn canvas_last_error_text() -> String {
  let hr = cairn_canvas_host_last_hresult()
  let stage = canvas_stage_name(cairn_canvas_host_last_stage())
  "stage=" +
  stage +
  " hresult=" +
  hr.to_string() +
  " (0x" +
  hr.reinterpret_as_uint().to_string(radix=16) +
  ")"
}

///|
/// One captured offscreen frame. `bytes` contains `row_pitch * height` bytes
/// using the D3D11 staging RowPitch, so rows with hardware padding are
/// addressed correctly. Channel order depends on `format` (BGRA8 or RGBA8)
/// and is decoded by `pixel_argb`. Fields are public so tests can construct
/// synthetic readbacks; always validate via `validate` or the checked pixel
/// entry before relying on geometry.
pub(all) struct CanvasReadback {
  width : Int32
  height : Int32
  row_pitch : Int32
  format : CanvasGpuFormat
  bytes : Bytes
}

///|
/// Legacy unchecked pixel byte offset: `y * row_pitch + x * 4`.
///
/// Failure behavior (kept for API compatibility): it returns Int32 directly
/// and performs no validation. Negative/zero dimensions, a negative or too
/// small RowPitch, out-of-range coordinates, a short buffer or an overflowing
/// product (`y * row_pitch` or the sum) may wrap in two's-complement Int32
/// and yield a bogus offset; it does not check the buffer length. New and
/// internal code must use `pixel_offset_checked` or `pixel_argb`, which return
/// `Err` on all of these cases instead of wrapping.
pub fn CanvasReadback::pixel_offset(
  self : CanvasReadback,
  x : Int32,
  y : Int32,
) -> Int32 {
  y * self.row_pitch + x * 4
}

///|
/// Validate this readback's dimensions, RowPitch and actual buffer length
/// using the pure checked size helpers. Does not allocate or read pixels.
pub fn CanvasReadback::validate(self : CanvasReadback) -> Result[Unit, String] {
  match
    canvas_gpu_validate_readback(
      self.width,
      self.height,
      self.row_pitch,
      self.bytes.length(),
    ) {
    Ok(_) => Ok(())
    Err(e) => Err(e)
  }
}

///|
/// Checked pixel byte offset. Validates the readback geometry and actual
/// buffer first, rejects negative/out-of-bounds coordinates, then checks
/// `y * RowPitch`, `x * 4` and their sum against Int32 bounds before computing
/// them. Use this (or `pixel_argb`) instead of legacy `pixel_offset`.
pub fn CanvasReadback::pixel_offset_checked(
  self : CanvasReadback,
  x : Int32,
  y : Int32,
) -> Result[Int32, String] {
  match self.validate() {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if x < 0 || y < 0 || x >= self.width || y >= self.height {
    return Err("canvas readback pixel out of bounds")
  }
  let row_off = match canvas_checked_mul_nonnegative(y, self.row_pitch) {
    Ok(v) => v
    Err(e) => return Err("canvas readback row offset invalid: " + e)
  }
  let col_off = match canvas_checked_mul_nonnegative(x, 4) {
    Ok(v) => v
    Err(e) => return Err("canvas readback column offset invalid: " + e)
  }
  if row_off > CANVAS_I32_MAX - col_off {
    return Err("canvas readback pixel offset overflows Int32")
  }
  let off = row_off + col_off
  let len = self.bytes.length()
  if off < 0 || len < 4 || off > len - 4 {
    return Err("canvas readback pixel offset exceeds buffer")
  }
  Ok(off)
}

///|
pub fn CanvasReadback::pixel_argb(
  self : CanvasReadback,
  x : Int32,
  y : Int32,
) -> Result[UInt32, String] {
  let off = match self.pixel_offset_checked(x, y) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  // pixel_offset_checked guarantees off >= 0 and off + 4 <= bytes.length().
  let b0 = self.bytes[off].to_int()
  let b1 = self.bytes[off + 1].to_int()
  let b2 = self.bytes[off + 2].to_int()
  let b3 = self.bytes[off + 3].to_int()
  let argb = match self.format {
    Bgra8 => (b3 << 24) | (b2 << 16) | (b1 << 8) | b0
    Rgba8 => (b3 << 24) | (b0 << 16) | (b1 << 8) | b2
  }
  Ok(argb.reinterpret_as_uint())
}

///|
pub(all) struct CanvasGpuHostStats {
  uploads : Int32
  cache_hits : Int32
  rejected_stale : Int32
  draw_calls : Int32
  rebuilds : Int32
  resource_generation : Int32
}

///|
pub(all) struct CanvasGpuUpload {
  uploaded : Bool
  cache_hit : Bool
  handle : @c.ResourceId
  resource_generation : Int32
  data_version : Int64
  uploads : Int32
  cache_hits : Int32
  vertices : Int32
  triangles : Int32
}

///|
pub(all) struct CanvasGpuDraw {
  draw_calls : Int32
  vertices : Int32
  triangles : Int32
  resource_generation : Int32
  handle : @c.ResourceId
}

///|
/// Independent offscreen D3D11 canvas host. Owns one D3D11 device created with
/// either D3D_DRIVER_TYPE_HARDWARE or D3D_DRIVER_TYPE_WARP (no silent fallback),
/// an offscreen BGRA8/RGBA8 render-target texture, its staging readback
/// texture, shaders/pipeline state and one cached dynamic vertex buffer.
///
/// `upload` caches the uploaded command geometry under
/// `(resource_generation, data_version)` plus a content hash; repeated frames
/// with the same key are cache hits (no CPU->GPU transfer) and reuse the same
/// `@c.ResourceId` handle. A data change or `simulate_device_rebuild` bumps the
/// handle generation and rejects old handles; a device rebuild also bumps the
/// resource generation and rejects uploads using the old generation.
/// Call `close()` explicitly (no GC finalizer exists).
pub struct CanvasGpuHost {
  priv mut raw : UInt64
  priv kind : CanvasGpuKind
  priv format : CanvasGpuFormat
  priv width : Int32
  priv height : Int32
  priv adapter_name : String
  priv adapter_is_software : Bool
  priv vendor_id : UInt32
  priv device_id : UInt32
  priv feature_level : Int32
  priv luid_low : UInt32
  priv luid_high : Int32
  priv mut generation : Int32
  priv mut uploads : Int32
  priv mut cache_hits : Int32
  priv mut rejected_stale : Int32
  priv mut draw_calls : Int32
  priv mut rebuilds : Int32
  priv mut active_handle : @c.ResourceId?
  priv mut closed : Bool
  priv attached : Bool
}

///|
pub fn CanvasGpuHost::create(
  kind : CanvasGpuKind,
  width : Int32,
  height : Int32,
  format : CanvasGpuFormat,
) -> Result[CanvasGpuHost, String] {
  match canvas_gpu_validate_dimensions(width, height) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let kind_code = match kind {
    Hardware => 0
    Warp => 1
  }
  let format_code = match format {
    Bgra8 => 0
    Rgba8 => 1
  }
  let raw = cairn_canvas_host_create(kind_code, width, height, format_code)
  if raw == 0UL {
    return Err("canvas gpu host create failed: " + canvas_last_error_text())
  }
  let name = @utf8.decode_lossy(cairn_canvas_host_adapter_name(raw))
  Ok({
    raw,
    kind,
    format,
    width,
    height,
    adapter_name: name,
    adapter_is_software: cairn_canvas_host_adapter_is_software(raw) != 0,
    vendor_id: cairn_canvas_host_vendor_id(raw),
    device_id: cairn_canvas_host_device_id(raw),
    feature_level: cairn_canvas_host_feature_level(raw),
    luid_low: cairn_canvas_host_luid_low(raw),
    luid_high: cairn_canvas_host_luid_high(raw),
    generation: cairn_canvas_host_generation(raw),
    uploads: 0,
    cache_hits: 0,
    rejected_stale: 0,
    draw_calls: 0,
    rebuilds: 0,
    active_handle: None,
    closed: false,
    attached: false,
  })
}

///|
/// Creates the canvas host on the application's shared render device so its
/// upload/draw work runs on the same GPU context/timeline as the renderer.
/// Owns only its own target/staging textures, shaders and vertex buffer.
pub fn CanvasGpuHost::create_attached(
  device_ptr : UInt64,
  width : Int32,
  height : Int32,
  format : CanvasGpuFormat,
) -> Result[CanvasGpuHost, String] {
  match canvas_gpu_validate_dimensions(width, height) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let format_code = match format {
    Bgra8 => 0
    Rgba8 => 1
  }
  let raw = cairn_canvas_host_create_attached(device_ptr, width, height, format_code)
  if raw == 0UL {
    return Err("attached canvas gpu host create failed: " + canvas_last_error_text())
  }
  let name = @utf8.decode_lossy(cairn_canvas_host_adapter_name(raw))
  let software = cairn_canvas_host_adapter_is_software(raw) != 0
  Ok({
    raw,
    kind: if software { Warp } else { Hardware },
    format,
    width,
    height,
    adapter_name: name,
    adapter_is_software: software,
    vendor_id: cairn_canvas_host_vendor_id(raw),
    device_id: cairn_canvas_host_device_id(raw),
    feature_level: cairn_canvas_host_feature_level(raw),
    luid_low: cairn_canvas_host_luid_low(raw),
    luid_high: cairn_canvas_host_luid_high(raw),
    generation: cairn_canvas_host_generation(raw),
    uploads: 0,
    cache_hits: 0,
    rejected_stale: 0,
    draw_calls: 0,
    rebuilds: 0,
    active_handle: None,
    closed: false,
    attached: true,
  })
}

///|
pub fn CanvasGpuHost::is_attached(self : CanvasGpuHost) -> Bool {
  self.attached
}

///|
pub fn CanvasGpuHost::is_closed(self : CanvasGpuHost) -> Bool {
  self.closed
}

///|
pub fn CanvasGpuHost::kind(self : CanvasGpuHost) -> CanvasGpuKind {
  self.kind
}

///|
pub fn CanvasGpuHost::format(self : CanvasGpuHost) -> CanvasGpuFormat {
  self.format
}

///|
pub fn CanvasGpuHost::width(self : CanvasGpuHost) -> Int32 {
  self.width
}

///|
pub fn CanvasGpuHost::height(self : CanvasGpuHost) -> Int32 {
  self.height
}

///|
pub fn CanvasGpuHost::adapter_name(self : CanvasGpuHost) -> String {
  self.adapter_name
}

///|
pub fn CanvasGpuHost::adapter_is_software(self : CanvasGpuHost) -> Bool {
  self.adapter_is_software
}

///|
pub fn CanvasGpuHost::vendor_id(self : CanvasGpuHost) -> UInt32 {
  self.vendor_id
}

///|
pub fn CanvasGpuHost::device_id(self : CanvasGpuHost) -> UInt32 {
  self.device_id
}

///|
pub fn CanvasGpuHost::feature_level(self : CanvasGpuHost) -> Int32 {
  self.feature_level
}

///|
pub fn CanvasGpuHost::luid_low(self : CanvasGpuHost) -> UInt32 {
  self.luid_low
}

///|
pub fn CanvasGpuHost::luid_high(self : CanvasGpuHost) -> Int32 {
  self.luid_high
}

///|
pub fn CanvasGpuHost::generation(self : CanvasGpuHost) -> Int32 {
  self.generation
}

///|
pub fn CanvasGpuHost::current_handle(self : CanvasGpuHost) -> @c.ResourceId? {
  self.active_handle
}

///|
pub fn CanvasGpuHost::stats(self : CanvasGpuHost) -> CanvasGpuHostStats {
  {
    uploads: self.uploads,
    cache_hits: self.cache_hits,
    rejected_stale: self.rejected_stale,
    draw_calls: self.draw_calls,
    rebuilds: self.rebuilds,
    resource_generation: self.generation,
  }
}

///|
pub fn CanvasGpuHost::upload(
  self : CanvasGpuHost,
  commands : Array[CanvasCommand],
  resource_generation : Int32,
  data_version : Int64,
) -> Result[CanvasGpuUpload, String] {
  if self.closed || self.raw == 0UL {
    return Err("canvas gpu host is closed")
  }
  let payload = canvas_write_commands(commands)
  let code = cairn_canvas_host_upload(
    self.raw,
    resource_generation,
    data_version,
    payload,
    payload.length(),
  )
  match code {
    1 | 2 => {
      let uploaded = code == 2
      let token = cairn_canvas_host_active_handle(self.raw)
      if token <= 0 {
        return Err("canvas gpu host has no active handle after upload")
      }
      let handle : @c.ResourceId = { slot: 0, generation: token, }
      self.active_handle = Some(handle)
      if uploaded {
        self.uploads = self.uploads + 1
      } else {
        self.cache_hits = self.cache_hits + 1
      }
      let verts = cairn_canvas_host_vertex_count(self.raw)
      Ok({
        uploaded,
        cache_hit: !uploaded,
        handle,
        resource_generation: self.generation,
        data_version,
        uploads: self.uploads,
        cache_hits: self.cache_hits,
        vertices: verts,
        triangles: verts / 3,
      })
    }
    3 => {
      self.rejected_stale = self.rejected_stale + 1
      Err("stale canvas gpu upload generation: " + canvas_last_error_text())
    }
    _ => Err("canvas gpu upload failed: " + canvas_last_error_text())
  }
}

///|
pub fn CanvasGpuHost::draw(
  self : CanvasGpuHost,
  handle : @c.ResourceId,
  clear_argb : UInt32,
) -> Result[CanvasGpuDraw, String] {
  if self.closed || self.raw == 0UL {
    return Err("canvas gpu host is closed")
  }
  let code = cairn_canvas_host_draw(
    self.raw,
    self.generation,
    handle.slot,
    handle.generation,
    clear_argb,
  )
  match code {
    1 => {
      self.draw_calls = self.draw_calls + 1
      let verts = cairn_canvas_host_vertex_count(self.raw)
      Ok({
        draw_calls: self.draw_calls,
        vertices: verts,
        triangles: verts / 3,
        resource_generation: self.generation,
        handle,
      })
    }
    3 => {
      self.rejected_stale = self.rejected_stale + 1
      Err("stale canvas gpu handle or generation: " + canvas_last_error_text())
    }
    _ => Err("canvas gpu draw failed: " + canvas_last_error_text())
  }
}

///|
/// Read back the whole offscreen target via a staging texture. The returned
/// buffer has `row_pitch * height` bytes (staging RowPitch, including padding).
pub fn CanvasGpuHost::readback(
  self : CanvasGpuHost,
) -> Result[CanvasReadback, String] {
  if self.closed || self.raw == 0UL {
    return Err("canvas gpu host is closed")
  }
  match canvas_gpu_validate_dimensions(self.width, self.height) {
    Err(e) => return Err("canvas gpu readback size invalid: " + e)
    Ok(_) => ()
  }
  let bytes = cairn_canvas_host_readback(self.raw)
  if bytes.length() == 0 {
    return Err("canvas gpu readback failed: " + canvas_last_error_text())
  }
  let row_pitch = cairn_canvas_host_last_row_pitch(self.raw)
  match
    canvas_gpu_validate_readback(
      self.width,
      self.height,
      row_pitch,
      bytes.length(),
    ) {
    Err(e) =>
      return Err(
        "canvas gpu readback pitch invalid: pitch=" +
        row_pitch.to_string() +
        " bytes=" +
        bytes.length().to_string() +
        " detail=" +
        e,
      )
    Ok(_) => ()
  }
  Ok({
    width: self.width,
    height: self.height,
    row_pitch,
    format: self.format,
    bytes,
  })
}

///|
pub fn CanvasGpuHost::read_pixel(
  self : CanvasGpuHost,
  x : Int32,
  y : Int32,
) -> Result[UInt32, String] {
  match self.readback() {
    Err(e) => Err(e)
    Ok(rb) => rb.pixel_argb(x, y)
  }
}

///|
/// Simulated device rebuild: releases the host's own device/resources and
/// creates a fresh device with the same requested kind/size/format. This never
/// forces or resets the system GPU. Increments the resource generation, clears
/// the upload cache and invalidates the current handle so old handles and old
/// generations are rejected.
pub fn CanvasGpuHost::simulate_device_rebuild(
  self : CanvasGpuHost,
) -> Result[Int32, String] {
  if self.closed || self.raw == 0UL {
    return Err("canvas gpu host is closed")
  }
  let ok = cairn_canvas_host_simulate_rebuild(self.raw)
  if ok == 0 {
    return Err("canvas gpu device rebuild failed: " + canvas_last_error_text())
  }
  self.generation = cairn_canvas_host_generation(self.raw)
  self.active_handle = None
  self.rebuilds = self.rebuilds + 1
  Ok(self.generation)
}

///|
/// Release the native host, device, textures, buffers and shaders. Idempotent;
/// no GC finalizer exists so callers must invoke this explicitly.
pub fn CanvasGpuHost::close(self : CanvasGpuHost) -> Unit {
  if !self.closed && self.raw != 0UL {
    cairn_canvas_host_release(self.raw)
    self.raw = 0UL
  }
  self.closed = true
  self.active_handle = None
}

///|
/// Serialize planner commands into a compact little-endian command stream for
/// the native host. Format: magic int32 0x43414E56, then records
/// {tag, count/rect, fixed-width little-endian fields}. No MoonBit pointers
/// escape beyond the borrowed `Bytes` call.
fn canvas_write_commands(commands : Array[CanvasCommand]) -> Bytes {
  let buf = @buffer.Buffer::Buffer()
  buf.write_int_le(0x43414E56)
  for cmd in commands {
    match cmd {
      SetClip(r) => {
        buf.write_int_le(1)
        buf.write_double_le(r.x)
        buf.write_double_le(r.y)
        buf.write_double_le(r.w)
        buf.write_double_le(r.h)
      }
      DrawPoints(ps) => {
        buf.write_int_le(2)
        buf.write_int_le(ps.length())
        for p in ps {
          buf.write_double_le(p.x)
          buf.write_double_le(p.y)
          buf.write_uint_le(p.color)
        }
      }
      DrawLines(ls) => {
        buf.write_int_le(3)
        buf.write_int_le(ls.length())
        for l in ls {
          buf.write_double_le(l.x1)
          buf.write_double_le(l.y1)
          buf.write_double_le(l.x2)
          buf.write_double_le(l.y2)
          buf.write_double_le(l.width)
          buf.write_uint_le(l.color)
          buf.write_int_le(l.group)
        }
      }
      DrawBlocks(bs) => {
        buf.write_int_le(4)
        buf.write_int_le(bs.length())
        for b in bs {
          buf.write_double_le(b.x)
          buf.write_double_le(b.y)
          buf.write_double_le(b.w)
          buf.write_double_le(b.h)
          buf.write_uint_le(b.color)
        }
      }
    }
  }
  buf.to_bytes()
}

///|
/// Maximum width/height of a D3D11 2D texture
/// (D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION). Both the MoonBit host wrapper and
/// the native stub reject larger dimensions before creating any texture.
pub const CANVAS_GPU_MAX_DIMENSION : Int32 = 16384

///|
/// Largest signed 32-bit value; byte sizes/offsets must stay within this.
const CANVAS_I32_MAX : Int32 = 2147483647

///|
/// Checked positive Int32 multiplication. The division upper bound
/// (`a <= INT32_MAX / b`) is evaluated before multiplying, so neither the
/// multiplication nor any later widening can overflow. Non-positive operands
/// and results beyond Int32 are rejected.
pub fn canvas_checked_mul_positive(
  a : Int32,
  b : Int32,
) -> Result[Int32, String] {
  if a <= 0 || b <= 0 {
    return Err(
      "canvas size operands must be positive: a=" +
      a.to_string() +
      " b=" +
      b.to_string(),
    )
  }
  if a > CANVAS_I32_MAX / b {
    return Err(
      "canvas size multiplication overflows Int32: " +
      a.to_string() +
      "*" +
      b.to_string(),
    )
  }
  let product = a * b
  if product <= 0 {
    return Err(
      "canvas size multiplication invalid: " +
      a.to_string() +
      "*" +
      b.to_string(),
    )
  }
  Ok(product)
}

///|
/// Checked non-negative multiplied offset (used by pixel offset math); zero
/// operands are allowed, negatives rejected, and division bounds are checked
/// before multiplying.
fn canvas_checked_mul_nonnegative(
  a : Int32,
  b : Int32,
) -> Result[Int32, String] {
  if a < 0 || b < 0 {
    return Err("canvas offset operands must be non-negative")
  }
  if a == 0 || b == 0 {
    return Ok(0)
  }
  if a > CANVAS_I32_MAX / b {
    return Err("canvas offset multiplication overflows Int32")
  }
  let product = a * b
  if product <= 0 {
    return Err("canvas offset multiplication invalid")
  }
  Ok(product)
}

///|
/// Checked packed RGBA/BGRA byte size: `row_bytes = width * 4`, then
/// `total = row_bytes * height`, each step validated by a division upper bound
/// before multiplying. This helper intentionally does not apply the D3D11
/// device dimension limit, so callers/tests can exercise Int32 overflow
/// boundaries directly; host sizes also go through
/// `canvas_gpu_validate_dimensions`.
pub fn canvas_gpu_packed_size_bytes(
  width : Int32,
  height : Int32,
) -> Result[Int32, String] {
  let row_bytes = match canvas_checked_mul_positive(width, 4) {
    Ok(v) => v
    Err(e) => return Err("canvas row bytes invalid: " + e)
  }
  match canvas_checked_mul_positive(row_bytes, height) {
    Ok(total) => Ok(total)
    Err(e) => Err("canvas packed bytes invalid: " + e)
  }
}

///|
/// Validate a host texture size without allocating: positive, within the
/// D3D11 2D texture dimension limit, then checked row (`width*4`) and total
/// (`width*4*height`) byte sizes with division bounds before each multiply.
pub fn canvas_gpu_validate_dimensions(
  width : Int32,
  height : Int32,
) -> Result[Unit, String] {
  if width <= 0 || height <= 0 {
    return Err(
      "canvas gpu host size must be positive: width=" +
      width.to_string() +
      " height=" +
      height.to_string(),
    )
  }
  if width > CANVAS_GPU_MAX_DIMENSION || height > CANVAS_GPU_MAX_DIMENSION {
    return Err(
      "canvas gpu host size exceeds device limit " +
      CANVAS_GPU_MAX_DIMENSION.to_string() +
      ": width=" +
      width.to_string() +
      " height=" +
      height.to_string(),
    )
  }
  // The device limit already bounds these, but keep the division-bound checks
  // explicit so each multiply is proven safe rather than inferred.
  let row_bytes = match canvas_checked_mul_positive(width, 4) {
    Ok(v) => v
    Err(e) => return Err("canvas gpu host size invalid: " + e)
  }
  match canvas_checked_mul_positive(row_bytes, height) {
    Ok(_) => Ok(())
    Err(e) => Err("canvas gpu host size invalid: " + e)
  }
}

///|
/// Validate readback geometry and return the checked required byte count
/// (`row_pitch * height`):
/// 1. width/height positive and within the device limit, checked row bytes;
/// 2. row_pitch positive and >= width*4 (padding allowed);
/// 3. actual buffer length positive and `row_pitch <= bytes_len / height`
///    (division upper bound) before computing `row_pitch * height`;
/// 4. final required count positive and <= actual buffer length.
pub fn canvas_gpu_validate_readback(
  width : Int32,
  height : Int32,
  row_pitch : Int32,
  bytes_len : Int32,
) -> Result[Int32, String] {
  match canvas_gpu_validate_dimensions(width, height) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let row_bytes = match canvas_checked_mul_positive(width, 4) {
    Ok(v) => v
    Err(e) => return Err("canvas readback row bytes invalid: " + e)
  }
  if row_pitch <= 0 {
    return Err(
      "canvas readback row pitch must be positive: pitch=" +
      row_pitch.to_string(),
    )
  }
  if row_pitch < row_bytes {
    return Err(
      "canvas readback row pitch too small: pitch=" +
      row_pitch.to_string() +
      " min=" +
      row_bytes.to_string(),
    )
  }
  if bytes_len <= 0 {
    return Err(
      "canvas readback buffer length must be positive: bytes=" +
      bytes_len.to_string(),
    )
  }
  if row_pitch > bytes_len / height {
    return Err(
      "canvas readback buffer too short: bytes=" +
      bytes_len.to_string() +
      " pitch=" +
      row_pitch.to_string() +
      " height=" +
      height.to_string(),
    )
  }
  let required = row_pitch * height
  if required <= 0 || required > bytes_len {
    return Err(
      "canvas readback buffer too short: bytes=" +
      bytes_len.to_string() +
      " required=" +
      required.to_string(),
    )
  }
  Ok(required)
}
