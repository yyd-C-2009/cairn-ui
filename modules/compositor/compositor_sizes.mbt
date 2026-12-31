// D05 checked size/layout arithmetic shared by the software compositor and
// the D3D11 offscreen host. Every helper validates positive dimensions, the
// 16384 D3D11 device limit, the division upper bound before any wide multiply,
// then the target Int32 width and the actual buffer length. None of these
// helpers allocate a pixel buffer.

///|
/// Maximum 2D texture width/height accepted by the compositor's D3D11 host.
pub const COMPOSITOR_MAX_TEXTURE_DIMENSION : Int32 = 16384

///|
/// Largest signed 32-bit value; used as the Int32 target limit for pixel and
/// byte counts (Array/Bytes lengths are Int32).
const COMPOSITOR_MAX_I32 : Int32 = 2147483647

///|
/// Packed BGRA8/ARGB word size in bytes.
const COMPOSITOR_BYTES_PER_PIXEL : Int32 = 4

///|
/// Allocation-free checked layout of a tightly packed 32-bit pixel buffer.
pub(all) struct CompositorLayout {
  width : Int32
  height : Int32
  pixels : Int32
  row_bytes : Int32
  bytes : Int32
}

///|
/// Validate `width * height` against a caller-supplied positive Int32 bound.
/// The upper bound is checked by division before the wide multiply, and the
/// converted Int32 result is verified after the multiply.
pub fn checked_pixel_count(
  width : Int32,
  height : Int32,
  max_pixels : Int32,
) -> Result[Int32, String] {
  if max_pixels <= 0 {
    return Err("pixel count limit must be positive")
  }
  if width <= 0 || height <= 0 {
    return Err("width and height must be positive")
  }
  if width > max_pixels / height {
    return Err("pixel count exceeds target Int32 limit: \{width} x \{height}")
  }
  let w64 : Int64 = width.to_int64()
  let h64 : Int64 = height.to_int64()
  let product : Int64 = w64 * h64
  let max64 : Int64 = max_pixels.to_int64()
  if product <= 0L || product > max64 || product > COMPOSITOR_MAX_I32.to_int64() {
    return Err("pixel count overflows target Int32: \{width} x \{height}")
  }
  let pixels : Int32 = product.to_int()
  if pixels <= 0 || pixels.to_int64() != product {
    return Err("pixel count conversion to Int32 failed")
  }
  Ok(pixels)
}

///|
/// Validate `pixels * 4` bytes against a positive Int32 bound, checking the
/// division upper bound before the wide multiply.
pub fn checked_rgba8_bytes(
  pixels : Int32,
  max_bytes : Int32,
) -> Result[Int32, String] {
  if max_bytes <= 0 {
    return Err("byte count limit must be positive")
  }
  if pixels <= 0 {
    return Err("pixel count must be positive")
  }
  if pixels > max_bytes / COMPOSITOR_BYTES_PER_PIXEL {
    return Err(
      "byte count exceeds target Int32 limit: \{pixels} pixels x \{COMPOSITOR_BYTES_PER_PIXEL}",
    )
  }
  let product : Int64 = pixels.to_int64() *
    COMPOSITOR_BYTES_PER_PIXEL.to_int64()
  let max64 : Int64 = max_bytes.to_int64()
  if product <= 0L || product > max64 || product > COMPOSITOR_MAX_I32.to_int64() {
    return Err("byte count overflows target Int32: \{pixels} pixels")
  }
  let bytes : Int32 = product.to_int()
  if bytes <= 0 || bytes.to_int64() != product {
    return Err("byte count conversion to Int32 failed")
  }
  Ok(bytes)
}

///|
fn comp_checked_row_bytes(width : Int32) -> Result[Int32, String] {
  if width <= 0 {
    return Err("width must be positive")
  }
  if width > COMPOSITOR_MAX_I32 / COMPOSITOR_BYTES_PER_PIXEL {
    return Err("row byte count exceeds target Int32 limit: \{width}")
  }
  let product : Int64 = width.to_int64() * COMPOSITOR_BYTES_PER_PIXEL.to_int64()
  if product <= 0L || product > COMPOSITOR_MAX_I32.to_int64() {
    return Err("row byte count overflows target Int32: \{width}")
  }
  let row_bytes : Int32 = product.to_int()
  if row_bytes <= 0 || row_bytes.to_int64() != product {
    return Err("row byte count conversion to Int32 failed")
  }
  Ok(row_bytes)
}

///|
/// Pure checked layout for a texture/buffer of `width x height` packed 32-bit
/// pixels. Order: positive dimensions, D3D11 device dimension cap, division
/// upper bound and wide multiply for pixels, row bytes and total bytes, each
/// converted only after its Int32 target is verified.
pub fn checked_texture_layout(
  width : Int32,
  height : Int32,
) -> Result[CompositorLayout, String] {
  if width <= 0 || height <= 0 {
    return Err("width and height must be positive")
  }
  if width > COMPOSITOR_MAX_TEXTURE_DIMENSION ||
    height > COMPOSITOR_MAX_TEXTURE_DIMENSION {
    return Err(
      "texture dimension exceeds device limit \{COMPOSITOR_MAX_TEXTURE_DIMENSION}: \{width} x \{height}",
    )
  }
  let pixels = match checked_pixel_count(width, height, COMPOSITOR_MAX_I32) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let row_bytes = match comp_checked_row_bytes(width) {
    Ok(b) => b
    Err(e) => return Err(e)
  }
  let bytes = match checked_rgba8_bytes(pixels, COMPOSITOR_MAX_I32) {
    Ok(b) => b
    Err(e) => return Err(e)
  }
  Ok({ width, height, pixels, row_bytes, bytes, })
}

///|
/// Pure checked layout for a readback whose staging RowPitch may be padded.
/// Validates texture layout, `RowPitch >= packed row bytes`, the 64-bit/size_t
/// stride bound before multiplying, and that the packed destination buffer
/// length matches the expected byte count exactly.
pub fn checked_readback_layout(
  width : Int32,
  height : Int32,
  row_pitch : Int32,
  data_len : Int32,
) -> Result[CompositorLayout, String] {
  let layout = match checked_texture_layout(width, height) {
    Ok(l) => l
    Err(e) => return Err(e)
  }
  if row_pitch < layout.row_bytes {
    return Err(
      "RowPitch \{row_pitch} is smaller than packed row bytes \{layout.row_bytes}",
    )
  }
  let rp64 : Int64 = row_pitch.to_int64()
  let h64 : Int64 = height.to_int64()
  let max_i64 : Int64 = 9223372036854775807L
  if rp64 > max_i64 / h64 {
    return Err("RowPitch x height overflows 64-bit size_t")
  }
  let stride64 : Int64 = rp64 * h64
  if stride64 <= 0L || stride64 > max_i64 - layout.row_bytes.to_int64() {
    return Err("RowPitch stride exceeds 64-bit size_t")
  }
  if data_len < 0 {
    return Err("buffer length must be non-negative")
  }
  if data_len < layout.bytes {
    return Err(
      "buffer too short: expected \{layout.bytes} bytes, got \{data_len}",
    )
  }
  if data_len != layout.bytes {
    return Err(
      "buffer length mismatch: expected \{layout.bytes} bytes, got \{data_len}",
    )
  }
  Ok(layout)
}

///|
/// Pure checked previous-frame buffer validation for incremental rendering.
/// Zero-size is rejected by the texture layout; an undersized `prev` buffer is
/// rejected before any indexing or allocation.
pub fn checked_previous_buffer_length(
  prev_len : Int32,
  width : Int32,
  height : Int32,
) -> Result[CompositorLayout, String] {
  let layout = match checked_texture_layout(width, height) {
    Ok(l) => l
    Err(e) => return Err(e)
  }
  if prev_len < 0 {
    return Err("previous buffer length must be non-negative")
  }
  if prev_len < layout.pixels {
    return Err(
      "previous buffer too short: expected at least \{layout.pixels} pixels, got \{prev_len}",
    )
  }
  Ok(layout)
}

///|
/// Validate an integer scroll delta for a reuse plan without letting a
/// non-finite, out-of-range or Int32-min absolute value reach indexing.
fn comp_checked_scroll_delta(
  delta : Double,
  limit : Int32,
) -> Result[Int32, String] {
  if !delta.is_finite() {
    return Err("scroll delta is not finite")
  }
  if limit <= 0 {
    return Err("scroll viewport limit must be positive")
  }
  let rounded = delta.round()
  let bound = limit.to_double()
  if rounded <= -bound || rounded >= bound {
    return Err("scroll delta \{delta} exceeds viewport limit \{limit}")
  }
  if rounded < -2147483648.0 || rounded > 2147483647.0 {
    return Err("scroll delta exceeds Int32 range")
  }
  let value = rounded.to_int()
  if value.to_double() != rounded {
    return Err("scroll delta conversion to Int32 failed")
  }
  Ok(value)
}
