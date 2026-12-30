///|
/// Default DPI used when the OS reports an invalid value or the platform
/// provides no DPI information.
pub const DEFAULT_DPI : Int32 = 96

///|
/// Normalizes a raw DPI value. Any non-positive value falls back to 96 DPI.
pub fn normalize_dpi(dpi : Int32) -> Int32 {
  if dpi <= 0 {
    DEFAULT_DPI
  } else {
    dpi
  }
}

///|
/// `scale = dpi / 96` as required by CONTRACTS.md. Physical pixels are only
/// produced/consumed at the backend boundary; UI values remain in DIPs.
pub fn scale_for_dpi(dpi : Int32) -> Double {
  normalize_dpi(dpi).to_double() / 96.0
}

///|
/// Converts a physical pixel length to DIP using the supplied DPI.
pub fn px_to_dip(px : Int32, dpi : Int32) -> Double {
  px.to_double() / scale_for_dpi(dpi)
}

///|
/// Converts a DIP length to physical pixels, rounded to the nearest integer.
/// Non-positive and NaN inputs map to 0.
pub fn dip_to_px(dip : Double, dpi : Int32) -> Int32 {
  if !(dip > 0.0) {
    return 0
  }
  let px = (dip * scale_for_dpi(dpi)).round()
  if px >= 2147483647.0 {
    2147483647
  } else if px <= 0.0 {
    0
  } else {
    px.to_int()
  }
}
