// Display-only numeric formatting for the R5 app. Mirrors the Web formatting
// contract (fmtReal / fmtMeasure / sigRound) without participating in kernel
// calculation.

///|
pub fn abs_d(x : Double) -> Double {
  if x < 0.0 { -x } else { x }
}

///|
pub fn pow10i(d : Int) -> Double {
  let mut r = 1.0
  let ad = if d < 0 { -d } else { d }
  for _ in 0..<ad {
    r = r * 10.0
  }
  if d < 0 { 1.0 / r } else { r }
}

///|
pub fn round_to(x : Double, d : Int) -> Double {
  let f = pow10i(d)
  (x * f).round() / f
}

///|
fn pad_zeros_left(s : String, width : Int) -> String {
  let mut out = s
  while out.length() < width {
    out = "0" + out
  }
  out
}

///|
fn trim_trailing_zeros(s : String) -> String {
  if !s.contains(".") {
    return s
  }
  let mut out = s
  while out.has_suffix("0") {
    out = out.substring(start=0, end=out.length() - 1)
  }
  if out.has_suffix(".") {
    out = out.substring(start=0, end=out.length() - 1)
  }
  if out == "" || out == "-" { "0" } else { out }
}

///|
pub fn fmt_fixed(v : Double, d : Int) -> String {
  if !v.is_finite() {
    return "—"
  }
  let dd = if d > 20 {
    20
  } else if d < -20 {
    -20
  } else {
    d
  }
  if dd <= 0 {
    let r = round_to(v, dd).round()
    if r == 0.0 {
      "0"
    } else {
      r.to_string()
    }
  } else {
    let r = round_to(v, dd)
    let scale = pow10i(dd)
    let scaled_d = (r * scale).round()
    if !scaled_d.is_finite() || abs_d(scaled_d) > 9.0e15 {
      return r.to_string()
    }
    let neg = scaled_d < 0.0
    let ad = if neg { -scaled_d } else { scaled_d }
    let n = ad.to_int64()
    let base = pow10i(dd).to_int64()
    let ip = n / base
    let fp = n % base
    let frac = pad_zeros_left(fp.to_string(), dd)
    let sign = if neg && n != 0L { "-" } else { "" }
    sign + ip.to_string() + "." + frac
  }
}

///|
pub fn sig_round(x : Double, digits : Int) -> (Double, Int, String) {
  if !x.is_finite() {
    return (x, 0, "—")
  }
  if x == 0.0 {
    return (0.0, 0, "0")
  }
  let exp = @math.log10(abs_d(x)).floor().to_int()
  let mut decimals = digits - 1 - exp
  let mut value = round_to(x, decimals)
  let exp2 = if value == 0.0 {
    exp
  } else {
    @math.log10(abs_d(value)).floor().to_int()
  }
  if exp2 != exp {
    decimals = digits - 1 - exp2
    value = round_to(x, decimals)
  }
  (value, decimals, fmt_fixed(value, decimals))
}

///|
pub fn needs_sci(v : Double) -> Bool {
  abs_d(v) >= 10_000_000.0 || (v != 0.0 && abs_d(v) < 0.000001)
}

///|
pub fn fmt_sci_from(v : Double, frac_digits : Int) -> String {
  if v == 0.0 {
    return "0"
  }
  let k = @math.log10(abs_d(v)).floor().to_int()
  let mant = v / pow10i(k)
  let ms = trim_trailing_zeros(fmt_fixed(mant, frac_digits))
  let sign = if k >= 0 { "+" } else { "-" }
  let ak = if k < 0 { -k } else { k }
  ms + "e" + sign + ak.to_string()
}

///|
pub fn fmt_real(v : Double, notation : String) -> String {
  if !v.is_finite() {
    return "—"
  }
  if notation == "sci" || (notation == "auto" && needs_sci(v)) {
    return fmt_sci_from(v, 8)
  }
  if v == v.floor() && abs_d(v) < 1.0e15 {
    let iv = v.round()
    if iv == 0.0 {
      "0"
    } else {
      iv.to_string()
    }
  } else {
    v.to_string()
  }
}

///|
pub fn fmt_measure(
  value : Double,
  uncertainty : Double,
  unit : String,
  uncertainty_digits : Int,
  notation : String,
) -> String {
  let unit_text = if unit == "" { "" } else { " " + unit }
  if !value.is_finite() {
    return "—"
  }
  if uncertainty > 0.0 && uncertainty.is_finite() {
    let digits = if uncertainty_digits < 1 {
      1
    } else if uncertainty_digits > 3 {
      3
    } else {
      uncertainty_digits
    }
    let (_, ur_dec, ur_text) = sig_round(uncertainty, digits)
    let sci = notation == "sci" || (notation == "auto" && needs_sci(value))
    if sci {
      let k = if value == 0.0 {
        0
      } else {
        @math.log10(abs_d(value)).floor().to_int()
      }
      let scale = pow10i(k)
      let cm = value / scale
      let um = uncertainty / scale
      let (_, ur2_dec, ur2_text) = sig_round(um, digits)
      let cm_text = fmt_fixed(cm, ur2_dec.max(-20))
      "(" + cm_text + " ± " + ur2_text + ")×10^" + k.to_string() + unit_text
    } else {
      let c_text = fmt_fixed(value, ur_dec.max(-20))
      "(" + c_text + " ± " + ur_text + ")" + unit_text
    }
  } else {
    fmt_real(value, notation) + unit_text
  }
}

///|
pub fn truncate_text(s : String, max_len : Int) -> String {
  if s.length() <= max_len {
    s
  } else {
    s.substring(start=0, end=max_len) + "…"
  }
}
