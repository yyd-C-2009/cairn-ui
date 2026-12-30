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
/// Cluster starts in UTF-16 offsets. This is a practical grapheme
/// approximation covering CRLF, combining marks, variation selectors, emoji
/// modifiers, ZWJ sequences and regional indicator pairs.
fn r3_grapheme_starts(s : String) -> Array[Int32] {
  let starts : Array[Int32] = []
  let cps : Array[Int32] = []
  let mut pos = 0
  for c in s {
    let cp = c.to_int()
    starts.push(pos)
    cps.push(cp)
    pos = pos + (if cp > 0xFFFF { 2 } else { 1 })
  }
  let breaks : Array[Int32] = []
  for i in 0..<starts.length() {
    let mut brk = i == 0
    if i > 0 {
      let cp = cps[i]
      let prev = cps[i - 1]
      let is_ext = r3_is_extend(cp)
      let after_zwj = prev == 0x200D
      let crlf = prev == 13 && cp == 10
      let regional_pair = r3_is_regional(cp) && r3_is_regional(prev) &&
        (breaks.length() == 0 || (breaks[breaks.length() - 1] != starts[i - 1]))
      let mut in_regional_run = false
      if regional_pair {
        // Count consecutive regional indicators ending at i-1.
        let mut count = 0
        let mut k = i - 1
        while k >= 0 && r3_is_regional(cps[k]) {
          count = count + 1
          k = k - 1
        }
        in_regional_run = count % 2 == 1
      }
      brk = !(is_ext || after_zwj || crlf || in_regional_run)
    }
    if brk {
      breaks.push(starts[i])
    }
  }
  breaks
}

///|
pub fn r3_next_grapheme_boundary(s : String, offset : Int32) -> Int32 {
  let total = r3_utf16_len(s)
  let clamped = offset.max(0).min(total)
  let starts = r3_grapheme_starts(s)
  for p in starts {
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
  let starts = r3_grapheme_starts(s)
  let mut result = 0
  for p in starts {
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
/// UTF-16 code units with left-closed / right-open ranges.
pub(open) trait TextStore {
  fn revision(Self) -> Int64
  fn text(Self) -> String
  fn utf16_len(Self) -> Int32
  fn replace(Self, Int32, Int32, String) -> Result[TextChange, TextError]
  fn undo(Self) -> Result[TextChange, TextError]
  fn redo(Self) -> Result[TextChange, TextError]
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
