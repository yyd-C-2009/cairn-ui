// D05 GPU/WARP offscreen compositor host and parity helpers.
//
// The FFI surface is fixed-width only: opaque UInt64 device/texture handles,
// Int32/Int64 counters and UTF-8 bytes. No MoonBit GC pointer is stored across
// calls or passed to another thread. Each created device/texture has a paired
// explicit release method; readback uses a temporary staging texture created
// and released within one call. No system GPU force-reset or popup is used.

///|
extern "C" fn cairn_comp_create_device(kind : Int32) -> UInt64 = "cairn_comp_create_device"

///|
/// Borrows the application's render ID3D11Device/immediate context (AddRef'ed)
/// so compositor copies/uploads run on the same GPU timeline as the renderer.
extern "C" fn cairn_comp_create_device_attached(
  device_ptr : UInt64,
) -> UInt64 = "cairn_comp_create_device_attached"

///|
extern "C" fn cairn_comp_release_device(handle : UInt64) -> Int32 = "cairn_comp_release_device"

///|
extern "C" fn cairn_comp_device_vendor_id(handle : UInt64) -> UInt32 = "cairn_comp_device_vendor_id"

///|
extern "C" fn cairn_comp_device_device_id(handle : UInt64) -> UInt32 = "cairn_comp_device_device_id"

///|
extern "C" fn cairn_comp_device_dedicated_video_memory(
  handle : UInt64,
) -> UInt64 = "cairn_comp_device_dedicated_video_memory"

///|
extern "C" fn cairn_comp_device_feature_level(handle : UInt64) -> Int32 = "cairn_comp_device_feature_level"

///|
extern "C" fn cairn_comp_device_adapter_name(handle : UInt64) -> Bytes = "cairn_comp_device_adapter_name"

///|
extern "C" fn cairn_comp_device_removed_reason(handle : UInt64) -> Int32 = "cairn_comp_device_removed_reason"

///|
extern "C" fn cairn_comp_device_live_textures(handle : UInt64) -> Int32 = "cairn_comp_device_live_textures"

///|
extern "C" fn cairn_comp_device_upload_calls(handle : UInt64) -> Int32 = "cairn_comp_device_upload_calls"

///|
extern "C" fn cairn_comp_device_upload_pixels(handle : UInt64) -> Int64 = "cairn_comp_device_upload_pixels"

///|
extern "C" fn cairn_comp_device_copy_calls(handle : UInt64) -> Int32 = "cairn_comp_device_copy_calls"

///|
extern "C" fn cairn_comp_device_copy_pixels(handle : UInt64) -> Int64 = "cairn_comp_device_copy_pixels"

///|
extern "C" fn cairn_comp_device_update_calls(handle : UInt64) -> Int32 = "cairn_comp_device_update_calls"

///|
extern "C" fn cairn_comp_device_update_pixels(handle : UInt64) -> Int64 = "cairn_comp_device_update_pixels"

///|
extern "C" fn cairn_comp_device_readback_calls(handle : UInt64) -> Int32 = "cairn_comp_device_readback_calls"

///|
extern "C" fn cairn_comp_device_staging_created(handle : UInt64) -> Int32 = "cairn_comp_device_staging_created"

///|
extern "C" fn cairn_comp_device_staging_released(handle : UInt64) -> Int32 = "cairn_comp_device_staging_released"

///|
extern "C" fn cairn_comp_global_live_devices() -> Int32 = "cairn_comp_global_live_devices"

///|
extern "C" fn cairn_comp_global_live_textures() -> Int32 = "cairn_comp_global_live_textures"

///|
extern "C" fn cairn_comp_last_hresult() -> Int32 = "cairn_comp_last_hresult"

///|
extern "C" fn cairn_comp_last_stage() -> Int32 = "cairn_comp_last_stage"

///|
extern "C" fn cairn_comp_create_texture(
  device : UInt64,
  width : Int32,
  height : Int32,
) -> UInt64 = "cairn_comp_create_texture"

///|
extern "C" fn cairn_comp_release_texture(
  device : UInt64,
  texture : UInt64,
) -> Int32 = "cairn_comp_release_texture"

///|
#borrow(data)
extern "C" fn cairn_comp_upload_full(
  device : UInt64,
  texture : UInt64,
  data : Bytes,
  data_len : Int32,
) -> Int32 = "cairn_comp_upload_full"

///|
extern "C" fn cairn_comp_copy_region(
  device : UInt64,
  src : UInt64,
  dst : UInt64,
  src_x : Int32,
  src_y : Int32,
  dst_x : Int32,
  dst_y : Int32,
  width : Int32,
  height : Int32,
) -> Int32 = "cairn_comp_copy_region"

///|
#borrow(data)
extern "C" fn cairn_comp_update_region(
  device : UInt64,
  texture : UInt64,
  x : Int32,
  y : Int32,
  width : Int32,
  height : Int32,
  data : Bytes,
  data_len : Int32,
) -> Int32 = "cairn_comp_update_region"

///|
extern "C" fn cairn_comp_readback(device : UInt64, texture : UInt64) -> Bytes = "cairn_comp_readback"

///|
pub(all) enum CompositorAdapter {
  CompositorHardware
  CompositorWarp
}

///|
fn comp_gpu_adapter_label(adapter : CompositorAdapter) -> String {
  match adapter {
    CompositorHardware => "HARDWARE"
    CompositorWarp => "WARP"
  }
}

///|
pub(all) struct CompositorGpuError {
  hresult : Int32
  stage : String
}

///|
pub fn CompositorGpuError::to_string(self : CompositorGpuError) -> String {
  "stage=\{self.stage} hresult=0x\{self.hresult.reinterpret_as_uint().to_string(radix=16)}"
}

///|
fn comp_gpu_stage_name(code : Int32) -> String {
  match code {
    0 => "none"
    1 => "D3D11CreateDevice(HARDWARE)"
    2 => "D3D11CreateDevice(WARP)"
    3 => "adapter query"
    4 => "ID3D11Device::CreateTexture2D"
    5 => "ID3D11DeviceContext::UpdateSubresource(full)"
    6 => "ID3D11DeviceContext::CopySubresourceRegion"
    7 => "ID3D11DeviceContext::UpdateSubresource(region)"
    8 => "ID3D11Device::CreateTexture2D(staging)"
    9 => "ID3D11DeviceContext::CopyResource/Map(readback)"
    10 => "release device (live textures or invalid handle)"
    11 => "invalid argument"
    12 => "ID3D11Texture2D::GetDesc"
    13 => "release texture (invalid handle)"
    _ => "unknown compositor GPU stage"
  }
}

///|
fn comp_gpu_last_error() -> CompositorGpuError {
  {
    hresult: cairn_comp_last_hresult(),
    stage: comp_gpu_stage_name(cairn_comp_last_stage()),
  }
}

///|
fn comp_gpu_arg_error(stage : String) -> CompositorGpuError {
  { hresult: -2147024809, stage, }
}

///|
pub(all) struct GpuAdapterInfo {
  adapter : CompositorAdapter
  name : String
  vendor_id : UInt32
  device_id : UInt32
  dedicated_video_memory_bytes : UInt64
  feature_level : Int32
}

///|
pub fn GpuAdapterInfo::describe(self : GpuAdapterInfo) -> String {
  "kind=\{comp_gpu_adapter_label(self.adapter)} name=\"\{self.name}\" vendor=0x\{self.vendor_id.to_string(radix=16)} device=0x\{self.device_id.to_string(radix=16)} dedicated_mib=\{self.dedicated_video_memory_bytes / 1048576UL} feature_level=0x\{self.feature_level.reinterpret_as_uint().to_string(radix=16)}"
}

///|
pub(all) struct GpuCompositorStats {
  upload_calls : Int32
  upload_pixels : Int64
  copy_calls : Int32
  copy_pixels : Int64
  update_calls : Int32
  update_pixels : Int64
  readback_calls : Int32
  staging_created : Int32
  staging_released : Int32
  live_textures : Int32
}

///|
pub fn GpuCompositorStats::describe(self : GpuCompositorStats) -> String {
  "upload=\{self.upload_calls}/\{self.upload_pixels}px copy=\{self.copy_calls}/\{self.copy_pixels}px update=\{self.update_calls}/\{self.update_pixels}px readback=\{self.readback_calls} staging=\{self.staging_released}/\{self.staging_created} live_textures=\{self.live_textures}"
}

///|
#warnings("-pub_struct_all_private")
pub struct GpuDevice {
  priv mut raw : UInt64
  priv kind : CompositorAdapter
  priv attached : Bool
}

///|
#warnings("-pub_struct_all_private")
pub struct GpuTexture {
  priv mut raw : UInt64
  priv width : Int32
  priv height : Int32
}

///|
fn comp_gpu_create_device(
  kind_code : Int32,
  adapter : CompositorAdapter,
) -> Result[GpuDevice, CompositorGpuError] {
  let raw = cairn_comp_create_device(kind_code)
  if raw == 0UL {
    Err(comp_gpu_last_error())
  } else {
    Ok({ raw, kind: adapter, attached: false, })
  }
}

///|
pub fn GpuDevice::create_hardware() -> Result[GpuDevice, CompositorGpuError] {
  comp_gpu_create_device(0, CompositorHardware)
}

///|
pub fn GpuDevice::create_warp() -> Result[GpuDevice, CompositorGpuError] {
  comp_gpu_create_device(1, CompositorWarp)
}

///|
pub fn GpuDevice::create_attached(
  device_ptr : UInt64,
) -> Result[GpuDevice, CompositorGpuError] {
  let raw = cairn_comp_create_device_attached(device_ptr)
  if raw == 0UL {
    Err(comp_gpu_last_error())
  } else {
    let is_warp = cairn_comp_device_vendor_id(raw) == 0x1414U
    Ok({
      raw,
      kind: if is_warp { CompositorWarp } else { CompositorHardware },
      attached: true,
    })
  }
}

///|
pub fn GpuDevice::is_attached(self : GpuDevice) -> Bool {
  self.attached
}

///|
pub fn GpuDevice::kind(self : GpuDevice) -> CompositorAdapter {
  self.kind
}

///|
pub fn GpuDevice::raw_handle(self : GpuDevice) -> UInt64 {
  self.raw
}

///|
pub fn GpuDevice::is_released(self : GpuDevice) -> Bool {
  self.raw == 0UL
}

///|
pub fn GpuDevice::adapter_info(self : GpuDevice) -> GpuAdapterInfo {
  if self.raw == 0UL {
    return {
      adapter: self.kind,
      name: "<released>",
      vendor_id: 0U,
      device_id: 0U,
      dedicated_video_memory_bytes: 0UL,
      feature_level: 0,
    }
  }
  let name_bytes = cairn_comp_device_adapter_name(self.raw)
  {
    adapter: self.kind,
    name: @utf8.decode_lossy(name_bytes),
    vendor_id: cairn_comp_device_vendor_id(self.raw),
    device_id: cairn_comp_device_device_id(self.raw),
    dedicated_video_memory_bytes: cairn_comp_device_dedicated_video_memory(
      self.raw,
    ),
    feature_level: cairn_comp_device_feature_level(self.raw),
  }
}

///|
pub fn GpuDevice::device_removed_reason(self : GpuDevice) -> Int32 {
  if self.raw == 0UL {
    return -2147024809
  }
  cairn_comp_device_removed_reason(self.raw)
}

///|
pub fn GpuDevice::stats(self : GpuDevice) -> GpuCompositorStats {
  if self.raw == 0UL {
    return {
      upload_calls: 0,
      upload_pixels: 0L,
      copy_calls: 0,
      copy_pixels: 0L,
      update_calls: 0,
      update_pixels: 0L,
      readback_calls: 0,
      staging_created: 0,
      staging_released: 0,
      live_textures: 0,
    }
  }
  {
    upload_calls: cairn_comp_device_upload_calls(self.raw),
    upload_pixels: cairn_comp_device_upload_pixels(self.raw),
    copy_calls: cairn_comp_device_copy_calls(self.raw),
    copy_pixels: cairn_comp_device_copy_pixels(self.raw),
    update_calls: cairn_comp_device_update_calls(self.raw),
    update_pixels: cairn_comp_device_update_pixels(self.raw),
    readback_calls: cairn_comp_device_readback_calls(self.raw),
    staging_created: cairn_comp_device_staging_created(self.raw),
    staging_released: cairn_comp_device_staging_released(self.raw),
    live_textures: cairn_comp_device_live_textures(self.raw),
  }
}

///|
pub fn GpuDevice::create_texture(
  self : GpuDevice,
  width : Int32,
  height : Int32,
) -> Result[GpuTexture, CompositorGpuError] {
  if self.raw == 0UL {
    return Err(comp_gpu_arg_error("create_texture"))
  }
  let layout = match checked_texture_layout(width, height) {
    Ok(l) => l
    Err(e) => return Err(comp_gpu_arg_error("create_texture: " + e))
  }
  let raw = cairn_comp_create_texture(self.raw, layout.width, layout.height)
  if raw == 0UL {
    Err(comp_gpu_last_error())
  } else {
    Ok({ raw, width: layout.width, height: layout.height, })
  }
}

///|
pub fn GpuTexture::width(self : GpuTexture) -> Int32 {
  self.width
}

///|
pub fn GpuTexture::height(self : GpuTexture) -> Int32 {
  self.height
}

///|
pub fn GpuTexture::is_released(self : GpuTexture) -> Bool {
  self.raw == 0UL
}

///|
pub fn GpuDevice::release_texture(
  self : GpuDevice,
  texture : GpuTexture,
) -> Result[Unit, CompositorGpuError] {
  if texture.raw == 0UL {
    return Ok(())
  }
  if self.raw == 0UL {
    return Err(comp_gpu_arg_error("release_texture"))
  }
  let ok = cairn_comp_release_texture(self.raw, texture.raw)
  if ok == 0 {
    return Err(comp_gpu_last_error())
  }
  texture.raw = 0UL
  Ok(())
}

///|
/// Release the device after all textures have been released. Returns an error
/// (and keeps the device alive) if live textures remain, enforcing paired
/// release.
pub fn GpuDevice::release(self : GpuDevice) -> Result[Unit, CompositorGpuError] {
  if self.raw == 0UL {
    return Ok(())
  }
  let ok = cairn_comp_release_device(self.raw)
  if ok == 0 {
    return Err(comp_gpu_last_error())
  }
  self.raw = 0UL
  Ok(())
}

///|
fn comp_gpu_pixels_to_bytes(
  pixels : Array[UInt32],
  expected_pixels : Int32,
  expected_bytes : Int32,
) -> Result[Bytes, String] {
  if expected_pixels <= 0 || expected_bytes <= 0 {
    return Err("pixel and byte counts must be positive")
  }
  let actual_pixels = pixels.length()
  if actual_pixels != expected_pixels {
    return Err(
      "pixel buffer length mismatch: expected \{expected_pixels}, got \{actual_pixels}",
    )
  }
  let n64 : Int64 = actual_pixels.to_int64()
  if n64 > COMPOSITOR_MAX_I32.to_int64() / COMPOSITOR_BYTES_PER_PIXEL.to_int64() {
    return Err("pixel buffer byte count exceeds Int32 target")
  }
  let bytes64 : Int64 = n64 * COMPOSITOR_BYTES_PER_PIXEL.to_int64()
  if bytes64 <= 0L ||
    bytes64 > COMPOSITOR_MAX_I32.to_int64() ||
    bytes64 != expected_bytes.to_int64() {
    return Err("pixel buffer byte count mismatch")
  }
  Ok(
    Bytes::makei(expected_bytes, fn(i) {
      let pixel = pixels[i / 4]
      let shift = i % 4 * 8
      ((pixel >> shift) & 0xFFU).to_byte()
    }),
  )
}

///|
fn comp_gpu_bytes_to_pixels(
  data : Bytes,
  count : Int32,
) -> Result[Array[UInt32], String] {
  if count <= 0 {
    return Err("pixel count must be positive")
  }
  let expected_bytes = match checked_rgba8_bytes(count, COMPOSITOR_MAX_I32) {
    Ok(b) => b
    Err(e) => return Err(e)
  }
  if data.length() != expected_bytes {
    return Err(
      "byte buffer length mismatch: expected \{expected_bytes}, got \{data.length()}",
    )
  }
  let pixels : Array[UInt32] = Array::make(count, 0U)
  for i in 0..<count {
    let b0 = data[i * 4].to_uint()
    let b1 = data[i * 4 + 1].to_uint()
    let b2 = data[i * 4 + 2].to_uint()
    let b3 = data[i * 4 + 3].to_uint()
    pixels[i] = b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
  }
  Ok(pixels)
}

///|
/// Upload a full BGRA8 frame (0xAARRGGBB words in memory order) into a texture.
pub fn GpuDevice::upload_full(
  self : GpuDevice,
  texture : GpuTexture,
  pixels : Array[UInt32],
) -> Result[Unit, CompositorGpuError] {
  if self.raw == 0UL || texture.raw == 0UL {
    return Err(comp_gpu_arg_error("upload_full"))
  }
  let layout = match checked_texture_layout(texture.width, texture.height) {
    Ok(l) => l
    Err(e) => return Err(comp_gpu_arg_error("upload_full: " + e))
  }
  if pixels.length() != layout.pixels {
    return Err(
      comp_gpu_arg_error(
        "upload_full pixel count: expected \{layout.pixels}, got \{pixels.length()}",
      ),
    )
  }
  let data = match
    comp_gpu_pixels_to_bytes(pixels, layout.pixels, layout.bytes) {
    Ok(d) => d
    Err(e) => return Err(comp_gpu_arg_error("upload_full: " + e))
  }
  let ok = cairn_comp_upload_full(self.raw, texture.raw, data, data.length())
  if ok == 0 {
    Err(comp_gpu_last_error())
  } else {
    Ok(())
  }
}

///|
/// Copy a rectangular intersection from `src` to `dst` with
/// ID3D11DeviceContext::CopySubresourceRegion.
pub fn GpuDevice::copy_region(
  self : GpuDevice,
  src : GpuTexture,
  dst : GpuTexture,
  src_x : Int32,
  src_y : Int32,
  dst_x : Int32,
  dst_y : Int32,
  width : Int32,
  height : Int32,
) -> Result[Unit, CompositorGpuError] {
  if self.raw == 0UL || src.raw == 0UL || dst.raw == 0UL {
    return Err(comp_gpu_arg_error("copy_region"))
  }
  match checked_texture_layout(src.width, src.height) {
    Ok(_) => ()
    Err(e) => return Err(comp_gpu_arg_error("copy_region src: " + e))
  }
  match checked_texture_layout(dst.width, dst.height) {
    Ok(_) => ()
    Err(e) => return Err(comp_gpu_arg_error("copy_region dst: " + e))
  }
  if width <= 0 ||
    height <= 0 ||
    src_x < 0 ||
    src_y < 0 ||
    dst_x < 0 ||
    dst_y < 0 ||
    src_x > src.width ||
    src_y > src.height ||
    dst_x > dst.width ||
    dst_y > dst.height ||
    width > src.width - src_x ||
    width > dst.width - dst_x ||
    height > src.height - src_y ||
    height > dst.height - dst_y {
    return Err(comp_gpu_arg_error("copy_region bounds"))
  }
  match checked_texture_layout(width, height) {
    Ok(_) => ()
    Err(e) => return Err(comp_gpu_arg_error("copy_region size: " + e))
  }
  let ok = cairn_comp_copy_region(
    self.raw,
    src.raw,
    dst.raw,
    src_x,
    src_y,
    dst_x,
    dst_y,
    width,
    height,
  )
  if ok == 0 {
    Err(comp_gpu_last_error())
  } else {
    Ok(())
  }
}

///|
/// Upload a tightly packed strip into a texture region with
/// ID3D11DeviceContext::UpdateSubresource (no full-frame repaint).
pub fn GpuDevice::update_region(
  self : GpuDevice,
  texture : GpuTexture,
  x : Int32,
  y : Int32,
  width : Int32,
  height : Int32,
  pixels : Array[UInt32],
) -> Result[Unit, CompositorGpuError] {
  if self.raw == 0UL || texture.raw == 0UL {
    return Err(comp_gpu_arg_error("update_region"))
  }
  match checked_texture_layout(texture.width, texture.height) {
    Ok(_) => ()
    Err(e) => return Err(comp_gpu_arg_error("update_region texture: " + e))
  }
  if x < 0 || y < 0 || width <= 0 || height <= 0 {
    return Err(comp_gpu_arg_error("update_region region must be positive"))
  }
  if x > texture.width ||
    y > texture.height ||
    width > texture.width - x ||
    height > texture.height - y {
    return Err(comp_gpu_arg_error("update_region bounds"))
  }
  let layout = match checked_texture_layout(width, height) {
    Ok(l) => l
    Err(e) => return Err(comp_gpu_arg_error("update_region region: " + e))
  }
  if pixels.length() != layout.pixels {
    return Err(
      comp_gpu_arg_error(
        "update_region pixel count: expected \{layout.pixels}, got \{pixels.length()}",
      ),
    )
  }
  let data = match
    comp_gpu_pixels_to_bytes(pixels, layout.pixels, layout.bytes) {
    Ok(d) => d
    Err(e) => return Err(comp_gpu_arg_error("update_region: " + e))
  }
  let ok = cairn_comp_update_region(
    self.raw,
    texture.raw,
    x,
    y,
    width,
    height,
    data,
    data.length(),
  )
  if ok == 0 {
    Err(comp_gpu_last_error())
  } else {
    Ok(())
  }
}

///|
/// Read back a full texture through a temporary staging texture, honoring
/// mapped RowPitch row by row. Returns 0xAARRGGBB words.
pub fn GpuDevice::readback(
  self : GpuDevice,
  texture : GpuTexture,
) -> Result[Array[UInt32], CompositorGpuError] {
  if self.raw == 0UL || texture.raw == 0UL {
    return Err(comp_gpu_arg_error("readback"))
  }
  let layout = match checked_texture_layout(texture.width, texture.height) {
    Ok(l) => l
    Err(e) => return Err(comp_gpu_arg_error("readback: " + e))
  }
  let bytes = cairn_comp_readback(self.raw, texture.raw)
  if bytes.length() != layout.bytes {
    return Err(comp_gpu_last_error())
  }
  match comp_gpu_bytes_to_pixels(bytes, layout.pixels) {
    Ok(pixels) => Ok(pixels)
    Err(e) => Err(comp_gpu_arg_error("readback: " + e))
  }
}

///|
/// Process-wide live counters for paired-release diagnostics. They are reported
/// with the actual adapter evidence; tests also check per-device counters.
pub fn gpu_live_device_count() -> Int32 {
  cairn_comp_global_live_devices()
}

///|
pub fn gpu_live_texture_count() -> Int32 {
  cairn_comp_global_live_textures()
}

///|
pub(all) struct GpuIncrementalReport {
  full_redraw : Bool
  redraw_area : Double
  upload_calls : Int32
  upload_pixels : Int64
  copy_calls : Int32
  copy_pixels : Int64
  update_calls : Int32
  update_pixels : Int64
  reason : String
}

///|
pub fn GpuIncrementalReport::describe(self : GpuIncrementalReport) -> String {
  "full_redraw=\{self.full_redraw} redraw_area=\{self.redraw_area} upload=\{self.upload_calls}/\{self.upload_pixels}px copy=\{self.copy_calls}/\{self.copy_pixels}px update=\{self.update_calls}/\{self.update_pixels}px reason=\"\{self.reason}\""
}

///|
/// Produce the full GPU reference frame for `target`.
pub fn gpu_render_full(
  device : GpuDevice,
  target : GpuTexture,
  layers : Array[Layer],
  width : Int32,
  height : Int32,
  scroll_x : Double,
  scroll_y : Double,
  bg : UInt32,
) -> Result[Unit, CompositorGpuError] {
  let render_layout = match checked_texture_layout(width, height) {
    Ok(l) => l
    Err(e) => return Err(comp_gpu_arg_error("gpu_render_full: " + e))
  }
  let target_layout = match
    checked_texture_layout(target.width, target.height) {
    Ok(l) => l
    Err(e) => return Err(comp_gpu_arg_error("gpu_render_full target: " + e))
  }
  if target_layout.width != render_layout.width ||
    target_layout.height != render_layout.height {
    return Err(
      comp_gpu_arg_error(
        "gpu_render_full target size mismatch: target \{target_layout.width}x\{target_layout.height} vs render \{render_layout.width}x\{render_layout.height}",
      ),
    )
  }
  let pixels = match
    render_full_checked(layers, width, height, scroll_x, scroll_y, bg) {
    Ok(p) => p
    Err(e) => return Err(comp_gpu_arg_error("gpu_render_full: " + e))
  }
  device.upload_full(target, pixels)
}

///|
/// GPU incremental scroll update: for a reuse plan, copy the integer
/// intersection from `prev` to `next` with CopySubresourceRegion and upload
/// only the exposed strips with UpdateSubresource region boxes. A full-redraw
/// plan uploads the complete frame into `next` instead. The report contains
/// the real device-counter deltas and redraw area.
pub fn gpu_render_incremental(
  device : GpuDevice,
  prev : GpuTexture,
  next : GpuTexture,
  layers : Array[Layer],
  plan : CompositorPlan,
  width : Int32,
  height : Int32,
  prev_scroll_x : Double,
  prev_scroll_y : Double,
  scroll_x : Double,
  scroll_y : Double,
  bg : UInt32,
) -> Result[GpuIncrementalReport, CompositorGpuError] {
  let render_layout = match checked_texture_layout(width, height) {
    Ok(l) => l
    Err(e) => return Err(comp_gpu_arg_error("gpu_render_incremental: " + e))
  }
  let next_layout = match checked_texture_layout(next.width, next.height) {
    Ok(l) => l
    Err(e) =>
      return Err(comp_gpu_arg_error("gpu_render_incremental next: " + e))
  }
  if next_layout.width != render_layout.width ||
    next_layout.height != render_layout.height {
    return Err(
      comp_gpu_arg_error(
        "gpu_render_incremental next size mismatch: next \{next_layout.width}x\{next_layout.height} vs render \{render_layout.width}x\{render_layout.height}",
      ),
    )
  }
  let before = device.stats()
  if plan.full_redraw || !plan.reuse {
    let pixels = match
      render_full_checked(layers, width, height, scroll_x, scroll_y, bg) {
      Ok(p) => p
      Err(e) => return Err(comp_gpu_arg_error("gpu_render_incremental: " + e))
    }
    match device.upload_full(next, pixels) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
    let after = device.stats()
    return Ok({
      full_redraw: true,
      redraw_area: render_layout.width.to_double() *
      render_layout.height.to_double(),
      upload_calls: after.upload_calls - before.upload_calls,
      upload_pixels: after.upload_pixels - before.upload_pixels,
      copy_calls: 0,
      copy_pixels: 0L,
      update_calls: 0,
      update_pixels: 0L,
      reason: plan.reason,
    })
  }
  let prev_layout = match checked_texture_layout(prev.width, prev.height) {
    Ok(l) => l
    Err(e) =>
      return Err(comp_gpu_arg_error("gpu_render_incremental prev: " + e))
  }
  if prev_layout.width != render_layout.width ||
    prev_layout.height != render_layout.height {
    return Err(
      comp_gpu_arg_error(
        "gpu_render_incremental prev size mismatch: prev \{prev_layout.width}x\{prev_layout.height} vs render \{render_layout.width}x\{render_layout.height}",
      ),
    )
  }
  let dx = match comp_checked_scroll_delta(scroll_x - prev_scroll_x, width) {
    Ok(d) => d
    Err(e) => return Err(comp_gpu_arg_error("gpu_render_incremental: " + e))
  }
  let dy = match comp_checked_scroll_delta(scroll_y - prev_scroll_y, height) {
    Ok(d) => d
    Err(e) => return Err(comp_gpu_arg_error("gpu_render_incremental: " + e))
  }
  let adx = dx.abs()
  let ady = dy.abs()
  let copy_w = width - adx
  let copy_h = height - ady
  if copy_w > 0 && copy_h > 0 {
    let src_x = if dx >= 0 { dx } else { 0 }
    let dst_x = if dx >= 0 { 0 } else { -dx }
    let src_y = if dy >= 0 { dy } else { 0 }
    let dst_y = if dy >= 0 { 0 } else { -dy }
    match
      device.copy_region(prev, next, src_x, src_y, dst_x, dst_y, copy_w, copy_h) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
  }
  for strip in plan.strips {
    let sx = strip.x.floor().to_int().max(0)
    let sy = strip.y.floor().to_int().max(0)
    let sw = (strip.x + strip.w).ceil().to_int().min(width) - sx
    let sh = (strip.y + strip.h).ceil().to_int().min(height) - sy
    if sw > 0 && sh > 0 {
      let strip_pixels = match
        render_region_checked(
          layers,
          scroll_x,
          scroll_y,
          {
            x: sx.to_double(),
            y: sy.to_double(),
            w: sw.to_double(),
            h: sh.to_double(),
          },
          bg,
        ) {
        Ok(p) => p
        Err(e) =>
          return Err(comp_gpu_arg_error("gpu_render_incremental strip: " + e))
      }
      match device.update_region(next, sx, sy, sw, sh, strip_pixels) {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
    }
  }
  let after = device.stats()
  Ok({
    full_redraw: false,
    redraw_area: plan.redraw_area,
    upload_calls: after.upload_calls - before.upload_calls,
    upload_pixels: after.upload_pixels - before.upload_pixels,
    copy_calls: after.copy_calls - before.copy_calls,
    copy_pixels: after.copy_pixels - before.copy_pixels,
    update_calls: after.update_calls - before.update_calls,
    update_pixels: after.update_pixels - before.update_pixels,
    reason: plan.reason,
  })
}
