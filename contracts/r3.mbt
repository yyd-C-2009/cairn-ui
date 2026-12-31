// R3 shared contract types frozen before distributing the 16 upper-layer
// packages. Units are DIP unless noted; text offsets are UTF-16 code units.

///|
pub const R3_DEFAULT_FONT_SIZE : Double = 16.0

///|
pub const R3_DEFAULT_WHEEL_STEP_DIP : Double = 48.0

///|
pub const R3_LEGACY_WHEEL_STEP_DIP : Double = 24.0

///|
pub fn r3_is_finite(x : Double) -> Bool {
  x - x == 0.0
}

///|
pub fn r3_dip_to_px(dip : Double, dpi : Int32) -> Double {
  let d = if dpi > 0 { dpi } else { 96 }
  dip * d.to_double() / 96.0
}

///|
pub fn r3_px_to_dip(px : Double, dpi : Int32) -> Double {
  let d = if dpi > 0 { dpi } else { 96 }
  px * 96.0 / d.to_double()
}

///|
/// Number of UTF-16 code units in a MoonBit string (MoonBit String::length
/// already uses UTF-16 code units, but this helper documents the contract).
pub fn r3_utf16_len(s : String) -> Int32 {
  let mut n = 0
  for c in s {
    n = n + (if c.to_int() > 0xFFFF { 2 } else { 1 })
  }
  n
}

///|
pub fn r3_codepoint_count(s : String) -> Int32 {
  let mut n = 0
  for _ in s {
    n = n + 1
  }
  n
}

///|
/// True when `offset` is a valid UTF-16 boundary (not inside a surrogate pair).
pub fn r3_is_utf16_boundary(s : String, offset : Int32) -> Bool {
  if offset < 0 || offset > r3_utf16_len(s) {
    return false
  }
  let mut pos = 0
  for c in s {
    let units = if c.to_int() > 0xFFFF { 2 } else { 1 }
    if offset > pos && offset < pos + units {
      return false
    }
    pos = pos + units
  }
  true
}

///|
/// Slice by UTF-16 offsets. Returns None for out-of-range or surrogate-splitting
/// boundaries; never silently adjusts offsets.
pub fn r3_slice_utf16(s : String, start : Int32, end : Int32) -> String? {
  let total = r3_utf16_len(s)
  if start < 0 || end < start || end > total {
    return None
  }
  if !r3_is_utf16_boundary(s, start) || !r3_is_utf16_boundary(s, end) {
    return None
  }
  let mut out = ""
  let mut pos = 0
  for c in s {
    let units = if c.to_int() > 0xFFFF { 2 } else { 1 }
    let next = pos + units
    if pos >= start && next <= end {
      out += c.to_string()
    }
    pos = next
  }
  Some(out)
}

///|
fn r3_is_extend(cp : Int) -> Bool {
  (cp >= 0x0300 && cp <= 0x036F) ||
  (cp >= 0x1AB0 && cp <= 0x1AFF) ||
  (cp >= 0x1DC0 && cp <= 0x1DFF) ||
  (cp >= 0x20D0 && cp <= 0x20FF) ||
  (cp >= 0xFE20 && cp <= 0xFE2F) ||
  cp == 0x200D ||
  (cp >= 0xFE00 && cp <= 0xFE0F) ||
  (cp >= 0x1F3FB && cp <= 0x1F3FF) ||
  (cp >= 0xE0100 && cp <= 0xE01EF)
}

///|
fn r3_is_regional(cp : Int) -> Bool {
  cp >= 0x1F1E6 && cp <= 0x1F1FF
}

///|
/// Single-pass finite-state grapheme cluster scan over UTF-16 offsets. Keeps
/// the previous codepoint class, the parity of the current consecutive
/// regional-indicator run, the combining/extend state and the ZWJ state.
/// Approximation coverage: CRLF, surrogate pairs (scanned as codepoints),
/// combining marks, variation selectors, emoji skin-tone modifiers, ZWJ
/// sequences and regional indicator pairs. Output starts with 0 and ends with
/// the total UTF-16 length (deduplicated for empty strings).
pub fn r3_grapheme_boundaries(s : String) -> Array[Int32] {
  let boundaries : Array[Int32] = [0]
  let mut pos = 0
  let mut first = true
  let mut prev_cp = -1
  let mut ri_run = 0
  for c in s {
    let cp = c.to_int()
    let units = if cp > 0xFFFF { 2 } else { 1 }
    if first {
      first = false
      pos = pos + units
      ri_run = if r3_is_regional(cp) { 1 } else { 0 }
      prev_cp = cp
      continue
    }
    let is_ext = r3_is_extend(cp)
    let after_zwj = prev_cp == 0x200D
    let crlf = prev_cp == 13 && cp == 10
    let mut join = is_ext || after_zwj || crlf
    if r3_is_regional(cp) {
      if r3_is_regional(prev_cp) && (ri_run % 2 == 1) {
        join = true
      }
      ri_run = ri_run + 1
    } else {
      ri_run = 0
    }
    if !join {
      boundaries.push(pos)
    }
    pos = pos + units
    prev_cp = cp
  }
  if pos > 0 && boundaries[boundaries.length() - 1] != pos {
    boundaries.push(pos)
  }
  boundaries
}

///|
pub fn r3_next_grapheme_boundary(s : String, offset : Int32) -> Int32 {
  let total = r3_utf16_len(s)
  let clamped = offset.max(0).min(total)
  let boundaries = r3_grapheme_boundaries(s)
  for p in boundaries {
    if p > clamped {
      return p
    }
  }
  total
}

///|
pub fn r3_prev_grapheme_boundary(s : String, offset : Int32) -> Int32 {
  let total = r3_utf16_len(s)
  let clamped = offset.max(0).min(total)
  let boundaries = r3_grapheme_boundaries(s)
  let mut result = 0
  for p in boundaries {
    if p < clamped {
      result = p
    }
  }
  result
}

///|
pub fn r3_round_utf16_boundary(s : String, offset : Int32, up : Bool) -> Int32 {
  let total = r3_utf16_len(s)
  let o = offset.max(0).min(total)
  if r3_is_utf16_boundary(s, o) {
    o
  } else if up {
    o + 1
  } else {
    o - 1
  }
}

///|
#derive(Eq, Debug)
pub(all) enum TextError {
  OutOfRange
  NotEditable
  StaleRevision
  SurrogateBoundary
  NothingToUndo
  NothingToRedo
}

///|
pub(all) struct TextRange {
  start_utf16 : Int32
  end_utf16 : Int32
}

///|
pub fn TextRange::new(start_utf16 : Int32, end_utf16 : Int32) -> TextRange {
  { start_utf16, end_utf16, }
}

///|
pub fn TextRange::is_empty(self : TextRange) -> Bool {
  self.start_utf16 >= self.end_utf16
}

///|
/// Normalized half-open range [start, end) in UTF-16 code units.
pub(all) struct TextChange {
  revision : Int64
  start_utf16 : Int32
  end_utf16 : Int32
  removed_utf16 : Int32
  inserted_utf16 : Int32
}

///|
pub fn TextChange::new_caret(self : TextChange) -> Int32 {
  self.start_utf16 + self.inserted_utf16
}

///|
/// Text storage contract consumed by the editor and future document layer.
/// Implementations are single-threaded and own their storage; all offsets are
/// UTF-16 code units with left-closed / right-open ranges. Line ranges exclude
/// CR, LF and CRLF terminators. `read_range`/`read_line` never export the full
/// document and are the hot-path reads for the editor.
pub(open) trait TextStore {
  fn revision(Self) -> Int64
  fn text(Self) -> String
  fn utf16_len(Self) -> Int32
  fn replace(Self, Int32, Int32, String) -> Result[TextChange, TextError]
  fn undo(Self) -> Result[TextChange, TextError]
  fn redo(Self) -> Result[TextChange, TextError]
  fn line_count(Self) -> Int32
  fn line_start(Self, Int32) -> Int32?
  fn line_end(Self, Int32) -> Int32?
  fn line_of_offset(Self, Int32) -> Int32
  fn read_range(Self, Int32, Int32) -> Result[String, TextError]
  fn read_line(Self, Int32) -> Result[String, TextError]
}

///|
/// Measured legal grapheme stops for one line, cached by the editor. `offsets`
/// are relative UTF-16 offsets including 0 and the line length; `xs` are the
/// corresponding relative x positions. `monotonic` is false when a layout can
/// place a later logical offset left of an earlier one.
pub(all) struct LineGeometry {
  line : Int32
  start_utf16 : Int32
  end_utf16 : Int32
  offsets : Array[Int32]
  xs : Array[Double]
  width : Double
  height : Double
  baseline : Double
  monotonic : Bool
}

///|
/// Optional native line hit-test provider (for DirectWrite proportional,
/// ligature or bidi text). Returns a UTF-16 offset relative to the line text;
/// the editor snaps it to the nearest legal grapheme stop. Implementations
/// must not assume logical offsets map monotonically to x.
pub(open) trait LineHitTester {
  fn hit_line(Self, String, Double, Double) -> Result[Int32, String]
}

///|
/// Build line geometry with precomputed grapheme boundaries, one linear
/// character scan and a reusable StringBuilder: the current cluster is
/// accumulated incrementally and measured (then the builder cleared) when a
/// precomputed boundary is reached. No r3_slice_utf16 loop is used. Each source
/// char is visited O(1) times by this function; summed cluster text passed to
/// `measure` plus the one full-line call is O(n) for linear measures. No global
/// monotonicity is assumed; `monotonic` records it.
pub fn r3_measure_line_geometry(
  line : Int32,
  start_utf16 : Int32,
  end_utf16 : Int32,
  text : String,
  measure : &Measure,
  font_size : Double,
) -> LineGeometry {
  let offsets = r3_grapheme_boundaries(text)
  let xs : Array[Double] = [0.0]
  let mut x = 0.0
  let sb = StringBuilder()
  let mut next = 1
  let mut pos = 0
  for c in text {
    sb.write_char(c)
    let cp = c.to_int()
    pos = pos + (if cp > 0xFFFF { 2 } else { 1 })
    if next < offsets.length() && pos >= offsets[next] {
      let cluster = sb.to_string()
      sb.reset(keep_capacity=true)
      x = x + measure.measure(cluster, font_size, 0.0).width
      xs.push(x)
      next = next + 1
    }
  }
  let full = measure.measure(text, font_size, 0.0)
  let mut monotonic = true
  for i in 1..<xs.length() {
    if xs[i] < xs[i - 1] {
      monotonic = false
    }
  }
  {
    line,
    start_utf16,
    end_utf16,
    offsets,
    xs,
    width: full.width,
    height: full.height,
    baseline: full.baseline,
    monotonic,
  }
}

///|
/// Hit a line geometry at x and return the relative UTF-16 offset of the
/// nearest legal grapheme stop. Monotonic stop arrays use lower_bound with
/// adjacent-distance comparison; ties pick the earlier stop. Non-monotonic
/// layouts (bidi/ligatures) fall back to a full stop comparison without
/// assuming sorted x.
pub fn r3_hit_line_geometry(geom : LineGeometry, x : Double) -> Int32 {
  let n = geom.offsets.length()
  if n == 0 {
    return 0
  }
  if n == 1 {
    return geom.offsets[0]
  }
  if geom.monotonic {
    let mut lo = 0
    let mut hi = n
    while lo < hi {
      let mid = (lo + hi) / 2
      if geom.xs[mid] < x {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    if lo == 0 {
      return geom.offsets[0]
    }
    if lo >= n {
      return geom.offsets[n - 1]
    }
    let dl = x - geom.xs[lo - 1]
    let dr = geom.xs[lo] - x
    if dl <= dr {
      geom.offsets[lo - 1]
    } else {
      geom.offsets[lo]
    }
  } else {
    let mut best = 0
    let mut best_dist = (geom.xs[0] - x).abs()
    for i in 1..<n {
      let dist = (geom.xs[i] - x).abs()
      if dist < best_dist {
        best_dist = dist
        best = i
      }
    }
    geom.offsets[best]
  }
}

///|
#derive(Eq, Debug)
pub(all) enum ImePhase {
  Start
  Update
  Commit
  Cancel
}

///|
/// IME notification normalized to DIP candidate rectangle and UTF-16 offsets.
pub(all) struct ImeEvent {
  phase : ImePhase
  text : String
  cursor_utf16 : Int32
  anchor_utf16 : Int32
  candidate : Rect?
}

///|
pub fn ImeEvent::simple(phase : ImePhase, text : String) -> ImeEvent {
  { phase, text, cursor_utf16: r3_utf16_len(text), anchor_utf16: 0, candidate: None, }
}

///|
/// Theme snapshot used by control/theme contract tests. All colors are
/// straight sRGB 0xAARRGGBB and sizes are DIP.
pub(all) struct ThemeSnapshot {
  name : String
  dark : Bool
  background : UInt32
  surface : UInt32
  primary : UInt32
  on_primary : UInt32
  text : UInt32
  border : UInt32
  disabled : UInt32
  hover : UInt32
  font_size : Double
  border_width : Double
  radius : Double
  padding : Double
  gap : Double
}

///|
pub(open) trait Clipboard {
  fn get_text(Self) -> Result[String, String]
  fn set_text(Self, String) -> Result[Unit, String]
}

///|
/// Shared validation for positive finite configuration values (wheel step,
/// scale factors, budgets). Returns the value or an error message.
pub fn r3_positive_finite(value : Double, name : String) -> Result[Double, String] {
  if !r3_is_finite(value) || !(value > 0.0) {
    return Err("\{name} must be positive and finite (got \{value})")
  }
  Ok(value)
}
///|
/// Metrics of one laid-out text run. `width_including_trailing` includes
/// trailing whitespace (unlike the visible-ink width). All values are DIP.
pub(all) struct TextLayoutMetrics {
  width_including_trailing : Double
  height : Double
  baseline : Double
  line_count : Int32
}

///|
/// One visual line metric from the real text layout engine.
pub(all) struct TextLayoutMetric {
  length_utf16 : Int32
  trailing_whitespace_utf16 : Int32
  newline_utf16 : Int32
  height : Double
  baseline : Double
  is_trimmed : Bool
}

///|
/// Caret geometry for a UTF-16 position on a laid-out text run.
pub(all) struct TextLayoutCaret {
  point_x : Double
  point_y : Double
  rect : Rect
  text_position : Int32
  length : Int32
  bidi_level : Int32
  is_text : Bool
}

///|
/// One selection/fill rectangle returned for a UTF-16 range on a layout.
pub(all) struct TextLayoutRange {
  rect : Rect
  text_position : Int32
  length : Int32
}

///|
/// Hit test result on a laid-out text run (UTF-16 positions).
pub(all) struct TextLayoutHit {
  text_position : Int32
  length : Int32
  is_trailing_hit : Bool
  is_inside : Bool
  rect : Rect
}

///|
/// Single text-layout source shared by drawing, hit testing, caret and
/// selection geometry, composition placement and candidate positioning.
/// Production uses IDWriteTextLayout for every operation with identical font,
/// size, locale and wrapping; the layout width is the editor viewport width.
pub(open) trait TextLayoutEngine {
  fn layout_metrics(Self, String, Double, Double) -> Result[TextLayoutMetrics, String]
  fn layout_line_metrics(Self, String, Double, Double) -> Result[Array[TextLayoutMetric], String]
  fn layout_hit_point(Self, String, Double, Double, Double, Double) -> Result[TextLayoutHit, String]
  fn layout_caret(Self, String, Double, Double, Int32, Bool) -> Result[TextLayoutCaret, String]
  fn layout_range(Self, String, Double, Double, Int32, Int32) -> Result[Array[TextLayoutRange], String]
}
