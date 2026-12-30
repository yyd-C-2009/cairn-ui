///|
/// Escapes a string for use inside a JSON string literal (without the
/// surrounding quotes).
///
/// `"`, `\`, and control characters below U+0020 are escaped. Short escapes
/// are used where JSON defines them (`\b`, `\f`, `\n`, `\r`, `\t`); every other
/// control character becomes `\u00XX` with lowercase hex digits. Non-ASCII
/// characters are emitted unchanged, which is valid UTF-8 JSON.
pub fn json_escape(s : String) -> String {
  let sb = StringBuilder()
  let hex : Array[String] = [
    "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f",
  ]
  for ch in s.iter() {
    let code = ch.to_int()
    if ch == '"' {
      sb.write_string("\\\"")
    } else if ch == '\\' {
      sb.write_string("\\\\")
    } else if ch == '\n' {
      sb.write_string("\\n")
    } else if ch == '\r' {
      sb.write_string("\\r")
    } else if ch == '\t' {
      sb.write_string("\\t")
    } else if code == 8 {
      sb.write_string("\\b")
    } else if code == 12 {
      sb.write_string("\\f")
    } else if code < 0x20 {
      sb.write_string("\\u00")
      let hi = code / 16 % 16
      let lo = code % 16
      sb.write_string(hex[hi])
      sb.write_string(hex[lo])
    } else {
      sb.write_char(ch)
    }
  }
  sb.to_string()
}

///|
fn pad_zeros_left(digits : String, width : Int32) -> String {
  let sb = StringBuilder()
  let missing = width - digits.length()
  let mut i = 0
  while i < missing {
    sb.write_char('0')
    i = i + 1
  }
  sb.write_string(digits)
  sb.to_string()
}

///|
/// Formats `numerator / denominator` as a decimal ratio in `0.000000` form.
///
/// Uses integer half-up rounding to six decimal places so the JSON output is
/// stable across platforms. An empty sample set (`denominator <= 0`) yields
/// `0.000000`; callers only emit this for non-empty phases.
pub fn format_ratio_fixed6(numerator : Int32, denominator : Int32) -> String {
  if denominator <= 0 {
    return "0.000000"
  }
  let num = numerator.to_int64()
  let den = denominator.to_int64()
  let scaled = (num * 2000000L + den) / (den * 2L)
  let whole = scaled / 1000000L
  let frac = scaled % 1000000L
  whole.to_string() + "." + pad_zeros_left(frac.to_string(), 6)
}

///|
/// Formats `numerator / denominator * 100` as a percentage with two decimals
/// (for example `33.33`, without a trailing `%`). Integer half-up rounding
/// keeps the output deterministic.
pub fn format_percent_fixed2(numerator : Int32, denominator : Int32) -> String {
  if denominator <= 0 {
    return "0.00"
  }
  let num = numerator.to_int64()
  let den = denominator.to_int64()
  let scaled = (num * 20000L + den) / (den * 2L)
  let whole = scaled / 100L
  let frac = scaled % 100L
  whole.to_string() + "." + pad_zeros_left(frac.to_string(), 2)
}
