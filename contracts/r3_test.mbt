// Scale regression for the single-pass line geometry builder (R3.1.2).

///|
struct GeomCountingMeasure {
  calls : Array[Int32]
  chars : Array[Int32]
}

///|
fn GeomCountingMeasure::new() -> GeomCountingMeasure {
  { calls: [0], chars: [0] }
}

///|
pub impl Measure for GeomCountingMeasure with fn measure(self, text, size, limit) {
  self.calls[0] = self.calls[0] + 1
  let scale = size / 16.0
  let mut units = 0
  for c in text {
    let cp = c.to_int()
    let u = if cp > 0xFFFF { 2 } else { 1 }
    units = units + u
    self.chars[0] = self.chars[0] + u
  }
  let raw_w = units.to_double() * 8.0 * scale
  let w = if limit > 0.0 && raw_w > limit { limit } else { raw_w }
  let lines = if text.length() == 0 { 0 } else { 1 }
  {
    width: w,
    height: (size * 1.25).max(20.0) * lines.to_double(),
    baseline: size,
    lines,
  }
}

///|
test "line geometry builder scale 1000/2000/4000/8000 chars is linear" {
  // Pattern is exactly 10 UTF-16 units with ASCII, CJK, emoji, combining and
  // regional-indicator clusters.
  let unit = "a中😀e\u{0301}🇨🇳"
  if r3_utf16_len(unit) != 10 {
    fail("test pattern should be 10 UTF-16 units")
  }
  let sizes : Array[Int32] = [1000, 2000, 4000, 8000]
  for n in sizes {
    let text = unit.repeat(n / 10)
    if r3_utf16_len(text) != n {
      fail("scale text length wrong for n=\{n}")
    }
    let cm = GeomCountingMeasure::new()
    let m : &Measure = cm
    let geom = r3_measure_line_geometry(2, 0, n, text, m, 16.0)
    let offsets = geom.offsets
    if offsets.length() == 0 || offsets[0] != 0 || offsets[offsets.length() - 1] != n {
      fail("n=\{n} offsets endpoints wrong")
    }
    for i in 1..<offsets.length() {
      if offsets[i] <= offsets[i - 1] {
        fail("n=\{n} offsets not strictly increasing at \{i}")
      }
    }
    if geom.xs.length() != offsets.length() {
      fail("n=\{n} xs/offsets length mismatch")
    }
    if !geom.monotonic {
      fail("n=\{n} fixed geometry should be monotonic")
    }
    // One measure call per grapheme cluster plus one full-line metric call.
    if cm.calls[0] != offsets.length() {
      fail(
        "n=\{n} measure calls=\{cm.calls[0]} expected=\{offsets.length()}",
      )
    }
    // Sum of cluster text measured + full line = 2n UTF-16 units, strictly
    // linear in source length (no repeated full-text slicing).
    if cm.chars[0] != 2 * n {
      fail("n=\{n} measured chars=\{cm.chars[0]} expected=\{2 * n}")
    }
    if (geom.width - 8.0 * n.to_double()).abs() > 0.0001 {
      fail("n=\{n} width wrong: \{geom.width}")
    }
    println(
      "R312_GEOM n=\{n} offsets=\{offsets.length()} calls=\{cm.calls[0]} chars=\{cm.chars[0]}",
    )
  }
}
