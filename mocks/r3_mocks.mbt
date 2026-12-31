// Shared R3 mock providers. Tests use these instead of importing another R3
// module, keeping same-round packages independent while exercising contracts.

///|
/// Fixed-width glyph measure: every UTF-16 code unit is 8 DIP wide at 16 DIP
/// font size, scaled linearly with font size. Deterministic for tests.
pub struct FixedMeasure {
  priv char_width : Double
  priv line_height : Double
}

///|
pub fn FixedMeasure::new(char_width : Double, line_height : Double) -> FixedMeasure {
  { char_width, line_height, }
}

///|
pub fn FixedMeasure::default() -> FixedMeasure {
  FixedMeasure::new(8.0, 20.0)
}

///|
pub impl @c.Measure for FixedMeasure with fn measure(_, text, size, limit) {
  let scale = size / 16.0
  let raw_w = @c.r3_utf16_len(text).to_double() * 8.0 * scale
  let w = if limit > 0.0 && raw_w > limit { limit } else { raw_w }
  let lines = if limit > 0.0 && raw_w > limit && limit > 0.0 {
    (raw_w / limit).ceil().to_int().max(1)
  } else if text.length() == 0 {
    0
  } else {
    1
  }
  {
    width: w,
    height: (size * 1.25).max(20.0) * lines.to_double(),
    baseline: size,
    lines,
  }
}

///|
/// In-memory TextStore mock with snapshot undo/redo and injectable failure.
pub struct MockTextStore {
  mut content : String
  mut rev : Int64
  priv undo_stack : Array[(String, Int64)]
  priv redo_stack : Array[(String, Int64)]
  priv mut fail_next : Bool
  priv mut text_reads : Int32
  priv mut line_reads : Int32
  priv mut range_reads : Int32
}

///|
pub fn MockTextStore::new(initial : String) -> MockTextStore {
  {
    content: initial,
    rev: 1L,
    undo_stack: [],
    redo_stack: [],
    fail_next: false,
    text_reads: 0,
    line_reads: 0,
    range_reads: 0,
  }
}

///|
pub fn MockTextStore::text_reads(self : MockTextStore) -> Int32 {
  self.text_reads
}

///|
pub fn MockTextStore::line_reads(self : MockTextStore) -> Int32 {
  self.line_reads
}

///|
pub fn MockTextStore::range_reads(self : MockTextStore) -> Int32 {
  self.range_reads
}

///|
fn mock_line_ranges(content : String) -> (Array[Int32], Array[Int32]) {
  let scalars : Array[(Int32, Int32)] = []
  let mut pos = 0
  for c in content {
    let cp = c.to_int()
    scalars.push((pos, cp))
    pos = pos + (if cp > 0xFFFF { 2 } else { 1 })
  }
  let starts : Array[Int32] = [0]
  let ends : Array[Int32] = []
  let mut i = 0
  while i < scalars.length() {
    let (p, cp) = scalars[i]
    if cp == 13 {
      ends.push(p)
      if i + 1 < scalars.length() && scalars[i + 1].1 == 10 {
        starts.push(p + 2)
        i = i + 2
      } else {
        starts.push(p + 1)
        i = i + 1
      }
    } else if cp == 10 {
      ends.push(p)
      starts.push(p + 1)
      i = i + 1
    } else {
      i = i + 1
    }
  }
  ends.push(pos)
  (starts, ends)
}

///|
pub fn MockTextStore::set_fail_next(self : MockTextStore, fail : Bool) -> Unit {
  self.fail_next = fail
}

///|
pub fn MockTextStore::can_undo(self : MockTextStore) -> Bool {
  self.undo_stack.length() > 0
}

///|
pub fn MockTextStore::can_redo(self : MockTextStore) -> Bool {
  self.redo_stack.length() > 0
}

///|
pub impl @c.TextStore for MockTextStore with fn revision(self) {
  self.rev
}

///|
pub impl @c.TextStore for MockTextStore with fn text(self) {
  self.text_reads = self.text_reads + 1
  self.content
}

///|
pub impl @c.TextStore for MockTextStore with fn utf16_len(self) {
  @c.r3_utf16_len(self.content)
}

///|
pub impl @c.TextStore for MockTextStore with fn replace(self, start, end, insert) {
  if self.fail_next {
    self.fail_next = false
    return Err(@c.TextError::NotEditable)
  }
  let total = @c.r3_utf16_len(self.content)
  if start < 0 || end < start || end > total {
    return Err(@c.TextError::OutOfRange)
  }
  if !@c.r3_is_utf16_boundary(self.content, start) ||
    !@c.r3_is_utf16_boundary(self.content, end) {
    return Err(@c.TextError::SurrogateBoundary)
  }
  let old = match @c.r3_slice_utf16(self.content, start, end) {
    Some(s) => s
    None => return Err(@c.TextError::OutOfRange)
  }
  let prefix = match @c.r3_slice_utf16(self.content, 0, start) {
    Some(s) => s
    None => return Err(@c.TextError::OutOfRange)
  }
  let suffix = match @c.r3_slice_utf16(self.content, end, total) {
    Some(s) => s
    None => return Err(@c.TextError::OutOfRange)
  }
  self.undo_stack.push((self.content, self.rev))
  self.content = prefix + insert + suffix
  self.rev = self.rev + 1L
  self.redo_stack.clear()
  let change : @c.TextChange = {
    revision: self.rev,
    start_utf16: start,
    end_utf16: end,
    removed_utf16: @c.r3_utf16_len(old),
    inserted_utf16: @c.r3_utf16_len(insert),
  }
  Ok(change)
}

///|
pub impl @c.TextStore for MockTextStore with fn undo(self) {
  match self.undo_stack.pop() {
    None => Err(@c.TextError::NothingToUndo)
    Some((old_text, _old_rev)) => {
      let cur = self.content
      let cur_rev = self.rev
      self.redo_stack.push((cur, cur_rev))
      self.content = old_text
      self.rev = self.rev + 1L
      Ok({
        revision: self.rev,
        start_utf16: 0,
        end_utf16: @c.r3_utf16_len(cur),
        removed_utf16: @c.r3_utf16_len(cur),
        inserted_utf16: @c.r3_utf16_len(old_text),
      })
    }
  }
}

///|
pub impl @c.TextStore for MockTextStore with fn redo(self) {
  match self.redo_stack.pop() {
    None => Err(@c.TextError::NothingToRedo)
    Some((new_text, _old_rev)) => {
      let cur = self.content
      self.undo_stack.push((cur, self.rev))
      self.content = new_text
      self.rev = self.rev + 1L
      Ok({
        revision: self.rev,
        start_utf16: 0,
        end_utf16: @c.r3_utf16_len(cur),
        removed_utf16: @c.r3_utf16_len(cur),
        inserted_utf16: @c.r3_utf16_len(new_text),
      })
    }
  }
}

///|
pub impl @c.TextStore for MockTextStore with fn line_count(self) {
  let (starts, _) = mock_line_ranges(self.content)
  starts.length()
}

///|
pub impl @c.TextStore for MockTextStore with fn line_start(self, line) {
  let (starts, _) = mock_line_ranges(self.content)
  if line < 0 || line >= starts.length() {
    None
  } else {
    Some(starts[line])
  }
}

///|
pub impl @c.TextStore for MockTextStore with fn line_end(self, line) {
  let (starts, ends) = mock_line_ranges(self.content)
  if line < 0 || line >= starts.length() {
    None
  } else {
    Some(ends[line])
  }
}

///|
pub impl @c.TextStore for MockTextStore with fn line_of_offset(self, offset) {
  let (starts, _) = mock_line_ranges(self.content)
  let total = @c.r3_utf16_len(self.content)
  let o = offset.max(0).min(total)
  let mut line = 0
  for i in 0..<starts.length() {
    if starts[i] <= o {
      line = i
    }
  }
  line
}

///|
pub impl @c.TextStore for MockTextStore with fn read_range(self, start, end) {
  let total = @c.r3_utf16_len(self.content)
  if start < 0 || end < start || end > total {
    return Err(@c.TextError::OutOfRange)
  }
  if !@c.r3_is_utf16_boundary(self.content, start) ||
    !@c.r3_is_utf16_boundary(self.content, end) {
    return Err(@c.TextError::SurrogateBoundary)
  }
  self.range_reads = self.range_reads + 1
  match @c.r3_slice_utf16(self.content, start, end) {
    Some(s) => Ok(s)
    None => Err(@c.TextError::OutOfRange)
  }
}

///|
pub impl @c.TextStore for MockTextStore with fn read_line(self, line) {
  let (starts, ends) = mock_line_ranges(self.content)
  if line < 0 || line >= starts.length() {
    return Err(@c.TextError::OutOfRange)
  }
  self.line_reads = self.line_reads + 1
  match @c.r3_slice_utf16(self.content, starts[line], ends[line]) {
    Some(s) => Ok(s)
    None => Err(@c.TextError::OutOfRange)
  }
}

///|
pub struct MockClipboard {
  mut text : String
  mut fail : Bool
  mut sets : Int32
}

///|
pub fn MockClipboard::new() -> MockClipboard {
  { text: "", fail: false, sets: 0 }
}

///|
pub fn MockClipboard::set_fail(self : MockClipboard, fail : Bool) -> Unit {
  self.fail = fail
}

///|
pub impl @c.Clipboard for MockClipboard with fn get_text(self) {
  if self.fail {
    Err("clipboard unavailable")
  } else {
    Ok(self.text)
  }
}

///|
pub impl @c.Clipboard for MockClipboard with fn set_text(self, text) {
  if self.fail {
    Err("clipboard unavailable")
  } else {
    self.text = text
    self.sets = self.sets + 1
    Ok(())
  }
}

///|
pub fn mock_theme(dark : Bool) -> @c.ThemeSnapshot {
  if dark {
    {
      name: "mock-dark",
      dark: true,
      background: 0xFF101418U,
      surface: 0xFF1A2028U,
      primary: 0xFF5B9DFFU,
      on_primary: 0xFFFFFFFFU,
      text: 0xFFE6EDF3U,
      border: 0xFF30363DU,
      disabled: 0xFF6E7681U,
      hover: 0xFF222B36U,
      font_size: 16.0,
      border_width: 1.0,
      radius: 4.0,
      padding: 8.0,
      gap: 8.0,
    }
  } else {
    {
      name: "mock-light",
      dark: false,
      background: 0xFFFFFFFFU,
      surface: 0xFFF4F6F8U,
      primary: 0xFF2563EBU,
      on_primary: 0xFFFFFFFFU,
      text: 0xFF1F2937U,
      border: 0xFFD1D5DBU,
      disabled: 0xFF9CA3AFU,
      hover: 0xFFE5E7EBU,
      font_size: 16.0,
      border_width: 1.0,
      radius: 4.0,
      padding: 8.0,
      gap: 8.0,
    }
  }
}
