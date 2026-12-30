///|
/// Pixel formats supported by the TexturePool texture pool.
pub(all) enum TextureFormat {
  RGBA8
  BGRA8
  R8
}

///|
pub fn TextureFormat::bytes_per_pixel(self : TextureFormat) -> Int32 {
  match self {
    RGBA8 => 4
    BGRA8 => 4
    R8 => 1
  }
}

///|
fn texture_format_code(format : TextureFormat) -> Int32 {
  match format {
    RGBA8 => 0
    BGRA8 => 1
    R8 => 2
  }
}

///|
fn texture_format_eq(a : TextureFormat, b : TextureFormat) -> Bool {
  texture_format_code(a) == texture_format_code(b)
}

///|
/// Descriptor of a pooled two-dimensional texture resource.
pub(all) struct TextureDesc {
  width : Int32
  height : Int32
  format : TextureFormat
}

///|
fn checked_texture_bytes(
  width : Int32,
  height : Int32,
  format : TextureFormat,
) -> Result[Int64, TextureError] {
  if width <= 0 || height <= 0 {
    return Err(InvalidDescriptor("width and height must be positive"))
  }
  let w : Int64 = width.to_int64()
  let h : Int64 = height.to_int64()
  let bpp : Int64 = format.bytes_per_pixel().to_int64()
  let max_i64 : Int64 = 9223372036854775807L
  let area : Int64 = w * h
  if area > max_i64 / bpp {
    return Err(InvalidDescriptor("texture byte size overflows Int64"))
  }
  Ok(area * bpp)
}

///|
pub fn TextureDesc::new(
  width : Int32,
  height : Int32,
  format : TextureFormat,
) -> Result[TextureDesc, TextureError] {
  match checked_texture_bytes(width, height, format) {
    Ok(_) => Ok({ width, height, format, })
    Err(e) => Err(e)
  }
}

///|
pub fn TextureDesc::byte_size(
  self : TextureDesc,
) -> Result[Int64, TextureError] {
  checked_texture_bytes(self.width, self.height, self.format)
}

///|
fn texture_desc_eq(a : TextureDesc, b : TextureDesc) -> Bool {
  a.width == b.width &&
  a.height == b.height &&
  texture_format_eq(a.format, b.format)
}

///|
/// Native error with the HRESULT and stage preserved (never collapsed into a
/// bare string before the caller sees it).
pub(all) struct NativeError {
  hresult : Int32
  stage : String
  message : String
}

///|
pub fn NativeError::to_string(self : NativeError) -> String {
  self.stage + ": " + self.message + " (hr=" + self.hresult.to_string() + ")"
}

///|
pub(all) enum TextureError {
  InvalidConfiguration(String)
  InvalidDescriptor(String)
  InvalidHandle(@c.ResourceId)
  NotPinned(@c.ResourceId)
  ResourceInUse(@c.ResourceId)
  BudgetExceeded(Int64, Int64)
  SlotLimitExceeded(Int32)
  ResourcesInUse(Int32)
  GenerationExhausted(Int32)
  DeviceError(NativeError)
  PoolClosed
}

///|
/// Device-independent backend contract for the texture pool.
pub(open) trait TextureDevice {
  /// Add a reference to the device handle held by this backend.
  fn device_add_ref(Self) -> Int32

  /// Release one reference to the device handle.
  fn device_release(Self) -> Int32

  /// Current reference count of the device handle (diagnostics/tests).
  fn device_ref_count(Self) -> Int32

  /// Create an owned texture with one reference on success.
  fn create_texture(Self, TextureDesc) -> Result[UInt64, NativeError]

  /// Add a reference to an existing texture handle.
  fn texture_add_ref(Self, UInt64) -> Int32

  /// Release one reference to an existing texture handle.
  fn texture_release(Self, UInt64) -> Int32

  /// Current reference count of a texture handle (diagnostics/tests).
  fn texture_ref_count(Self, UInt64) -> Int32

  /// Upload CPU pixel bytes into an existing texture. `data` length must
  /// equal `desc.byte_size()`; bytes are borrowed only for this call.
  fn update_texture(
    Self,
    UInt64,
    TextureDesc,
    Bytes,
  ) -> Result[Unit, NativeError]
}

///|
/// Budget and slot capacity configuration of a texture pool.
pub(all) struct PoolConfig {
  budget_bytes : Int64
  max_slots : Int32
}

///|
pub fn PoolConfig::new(
  budget_bytes : Int64,
  max_slots : Int32,
) -> Result[PoolConfig, TextureError] {
  if budget_bytes <= 0 {
    return Err(InvalidConfiguration("budget_bytes must be positive"))
  }
  if max_slots <= 0 {
    return Err(InvalidConfiguration("max_slots must be positive"))
  }
  Ok({ budget_bytes, max_slots, })
}

///|
/// Result of a successful pool reset or device rebind.
pub(all) struct ResetReport {
  released_resources : Int32
  released_bytes : Int64
}

///|
/// Snapshot of pool counters for tests and render statistics.
pub(all) struct PoolStats {
  budget_bytes : Int64
  max_slots : Int32
  used_bytes : Int64
  peak_bytes : Int64
  live_resources : Int32
  pinned_resources : Int32
  hits : Int64
  misses : Int64
  allocations : Int64
  evictions : Int64
  releases : Int64
  resets : Int64
  rebinds : Int64
  closed : Bool
}
