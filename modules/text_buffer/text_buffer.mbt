// C05 text buffer: balanced rope, UTF-16 range edits, lazy line index,
// undo/redo with branch invalidation and edit accounting. Offsets are UTF-16
// code units; all edits reject out-of-range or surrogate-splitting boundaries.

///|
priv struct EditCounters {
  mut visits : Int32
  mut created : Int32
  mut copied : Int32
}

///|
pub(all) struct EditStats {
  node_visits : Int32
  nodes_created : Int32
  chars_copied : Int32
  depth : Int32
}

///|
pub(all) struct BufferSnapshot {
  revision : Int64
  text : String
  utf16_len : Int32
  line_count : Int32
  root_depth : Int32
}

///|
priv enum Rope {
  Empty
  Leaf(String)
  Branch(Rope, Rope)
}

///|
fn rope_height(r : Rope) -> Int32 {
  match r {
    Empty => 0
    Leaf(_) => 1
    Branch(l, rr) => 1 + rope_height(l).max(rope_height(rr))
  }
}

///|
fn rope_len(r : Rope) -> Int32 {
  match r {
    Empty => 0
    Leaf(s) => @c.r3_utf16_len(s)
    Branch(l, rr) => rope_len(l) + rope_len(rr)
  }
}

///|
fn rope_leaf_count(r : Rope) -> Int32 {
  match r {
    Empty => 0
    Leaf(_) => 1
    Branch(l, rr) => rope_leaf_count(l) + rope_leaf_count(rr)
  }
}

///|
fn make_branch(l : Rope, r : Rope, ctr : EditCounters) -> Rope {
  match (l, r) {
    (Empty, _) => r
    (_, Empty) => l
    _ => {
      ctr.created = ctr.created + 1
      Branch(l, r)
    }
  }
}

///|
fn balance_rope(r : Rope, ctr : EditCounters) -> Rope {
  match r {
    Branch(l, rr) => {
      let hl = rope_height(l)
      let hr = rope_height(rr)
      if hl > hr + 1 {
        match l {
          Branch(ll, lr) =>
            if rope_height(ll) >= rope_height(lr) {
              make_branch(ll, make_branch(lr, rr, ctr), ctr)
            } else {
              match lr {
                Branch(lrl, lrr) =>
                  make_branch(make_branch(ll, lrl, ctr), make_branch(lrr, rr, ctr), ctr)
                _ => make_branch(l, rr, ctr)
              }
            }
          _ => make_branch(l, rr, ctr)
        }
      } else if hr > hl + 1 {
        match rr {
          Branch(rl, rrr) =>
            if rope_height(rrr) >= rope_height(rl) {
              make_branch(make_branch(l, rl, ctr), rrr, ctr)
            } else {
              match rl {
                Branch(rll, rlr) =>
                  make_branch(make_branch(l, rll, ctr), make_branch(rlr, rrr, ctr), ctr)
                _ => make_branch(l, rr, ctr)
              }
            }
          _ => make_branch(l, rr, ctr)
        }
      } else {
        r
      }
    }
    _ => r
  }
}

///|
fn rope_join(l : Rope, r : Rope, ctr : EditCounters) -> Rope {
  match (l, r) {
    (Empty, _) => r
    (_, Empty) => l
    _ => {
      ctr.visits = ctr.visits + 1
      let hl = rope_height(l)
      let hr = rope_height(r)
      if hl > hr + 1 {
        match l {
          Branch(ll, lr) =>
            balance_rope(make_branch(ll, rope_join(lr, r, ctr), ctr), ctr)
          _ => make_branch(l, r, ctr)
        }
      } else if hr > hl + 1 {
        match r {
          Branch(rl, rr) =>
            balance_rope(make_branch(rope_join(l, rl, ctr), rr, ctr), ctr)
          _ => make_branch(l, r, ctr)
        }
      } else {
        make_branch(l, r, ctr)
      }
    }
  }
}

///|
fn rope_slice_leaf(s : String, start : Int32, end : Int32) -> String {
  match @c.r3_slice_utf16(s, start, end) {
    Some(v) => v
    None => ""
  }
}

///|
fn rope_split(r : Rope, pos : Int32, ctr : EditCounters) -> (Rope, Rope) {
  ctr.visits = ctr.visits + 1
  if pos <= 0 {
    return (Empty, r)
  }
  if pos >= rope_len(r) {
    return (r, Empty)
  }
  match r {
    Empty => (Empty, Empty)
    Leaf(s) => {
      let left_s = rope_slice_leaf(s, 0, pos)
      let right_s = rope_slice_leaf(s, pos, rope_len(r))
      ctr.copied = ctr.copied + @c.r3_utf16_len(left_s) + @c.r3_utf16_len(right_s)
      ctr.created = ctr.created + (if left_s.length() > 0 { 1 } else { 0 }) +
        (if right_s.length() > 0 { 1 } else { 0 })
      (
        if left_s.length() > 0 { Leaf(left_s) } else { Empty },
        if right_s.length() > 0 { Leaf(right_s) } else { Empty },
      )
    }
    Branch(l, rr) => {
      let llen = rope_len(l)
      if pos < llen {
        let (a, b) = rope_split(l, pos, ctr)
        (a, rope_join(b, rr, ctr))
      } else if pos == llen {
        (l, rr)
      } else {
        let (a, b) = rope_split(rr, pos - llen, ctr)
        (rope_join(l, a, ctr), b)
      }
    }
  }
}

///|
fn rope_is_boundary(r : Rope, offset : Int32, total : Int32) -> Bool {
  if offset < 0 || offset > total {
    return false
  }
  if offset == 0 || offset == total {
    return true
  }
  match r {
    Empty => true
    Leaf(s) => @c.r3_is_utf16_boundary(s, offset)
    Branch(l, rr) => {
      let llen = rope_len(l)
      if offset < llen {
        rope_is_boundary(l, offset, llen)
      } else if offset == llen {
        true
      } else {
        rope_is_boundary(rr, offset - llen, total - llen)
      }
    }
  }
}

///|
fn rope_to_string(r : Rope) -> String {
  match r {
    Empty => ""
    Leaf(s) => s
    Branch(l, rr) => rope_to_string(l) + rope_to_string(rr)
  }
}

///|
fn build_balanced(
  chunks : Array[String],
  start : Int32,
  end : Int32,
) -> Rope {
  if start >= end {
    return Empty
  }
  if end - start == 1 {
    return Leaf(chunks[start])
  }
  let mid = (start + end) / 2
  Branch(build_balanced(chunks, start, mid), build_balanced(chunks, mid, end))
}

///|
fn build_rope(text : String) -> Rope {
  if text.length() == 0 {
    return Empty
  }
  let chunks : Array[String] = []
  let mut current = ""
  let mut count = 0
  for c in text {
    current += c.to_string()
    count = count + (if c.to_int() > 0xFFFF { 2 } else { 1 })
    if count >= 1024 {
      chunks.push(current)
      current = ""
      count = 0
    }
  }
  if current.length() > 0 {
    chunks.push(current)
  }
  build_balanced(chunks, 0, chunks.length())
}

///|
priv struct HistoryEntry {
  root : Rope
  change : @c.TextChange
}

///|
pub struct TextBuffer {
  priv mut root : Rope
  priv mut revision : Int64
  priv undo_stack : Array[HistoryEntry]
  priv redo_stack : Array[HistoryEntry]
  priv mut line_cache : Array[Int32]?
  priv mut last_stats : EditStats
}

///|
fn empty_stats() -> EditStats {
  { node_visits: 0, nodes_created: 0, chars_copied: 0, depth: 0 }
}

///|
pub fn TextBuffer::new(initial : String) -> TextBuffer {
  {
    root: build_rope(initial),
    revision: 1L,
    undo_stack: [],
    redo_stack: [],
    line_cache: None,
    last_stats: empty_stats(),
  }
}

///|
pub fn TextBuffer::revision(self : TextBuffer) -> Int64 {
  self.revision
}

///|
pub fn TextBuffer::text(self : TextBuffer) -> String {
  rope_to_string(self.root)
}

///|
pub fn TextBuffer::utf16_len(self : TextBuffer) -> Int32 {
  rope_len(self.root)
}

///|
pub fn TextBuffer::root_depth(self : TextBuffer) -> Int32 {
  rope_height(self.root)
}

///|
pub fn TextBuffer::leaf_count(self : TextBuffer) -> Int32 {
  rope_leaf_count(self.root)
}

///|
pub fn TextBuffer::last_edit_stats(self : TextBuffer) -> EditStats {
  self.last_stats
}

///|
pub fn TextBuffer::can_undo(self : TextBuffer) -> Bool {
  self.undo_stack.length() > 0
}

///|
pub fn TextBuffer::can_redo(self : TextBuffer) -> Bool {
  self.redo_stack.length() > 0
}

///|
pub fn TextBuffer::snapshot(self : TextBuffer) -> BufferSnapshot {
  let text = rope_to_string(self.root)
  {
    revision: self.revision,
    text,
    utf16_len: @c.r3_utf16_len(text),
    line_count: self.line_count(),
    root_depth: rope_height(self.root),
  }
}

///|
/// Replace [start, end) with `insert`. `start`/`end` are UTF-16 code units.
pub fn TextBuffer::replace(
  self : TextBuffer,
  start : Int32,
  end : Int32,
  insert : String,
) -> Result[@c.TextChange, @c.TextError] {
  let total = rope_len(self.root)
  if start < 0 || end < start || end > total {
    return Err(@c.TextError::OutOfRange)
  }
  if !rope_is_boundary(self.root, start, total) ||
    !rope_is_boundary(self.root, end, total) ||
    !@c.r3_is_utf16_boundary(insert, @c.r3_utf16_len(insert)) {
    return Err(@c.TextError::SurrogateBoundary)
  }
  // The inserted text itself must not split surrogates (a MoonBit String is
  // always well-formed, but length sanity is checked explicitly).
  let ctr : EditCounters = { visits: 0, created: 0, copied: 0 }
  let (left, rest) = rope_split(self.root, start, ctr)
  let (removed, right) = rope_split(rest, end - start, ctr)
  let removed_len = rope_len(removed)
  let inserted_len = @c.r3_utf16_len(insert)
  let mid = if insert.length() > 0 {
    ctr.created = ctr.created + 1
    Leaf(insert)
  } else {
    Empty
  }
  let joined = balance_rope(rope_join(rope_join(left, mid, ctr), right, ctr), ctr)
  let change : @c.TextChange = {
    revision: self.revision + 1L,
    start_utf16: start,
    end_utf16: end,
    removed_utf16: removed_len,
    inserted_utf16: inserted_len,
  }
  self.undo_stack.push({ root: self.root, change })
  self.redo_stack.clear()
  self.root = joined
  self.revision = self.revision + 1L
  self.line_cache = None
  self.last_stats = {
    node_visits: ctr.visits,
    nodes_created: ctr.created,
    chars_copied: ctr.copied,
    depth: rope_height(self.root),
  }
  Ok(change)
}

///|
pub fn TextBuffer::undo(self : TextBuffer) -> Result[@c.TextChange, @c.TextError] {
  match self.undo_stack.pop() {
    None => Err(@c.TextError::NothingToUndo)
    Some(entry) => {
      let current_root = self.root
      let inverse : @c.TextChange = {
        revision: self.revision + 1L,
        start_utf16: entry.change.start_utf16,
        end_utf16: entry.change.start_utf16 + entry.change.inserted_utf16,
        removed_utf16: entry.change.inserted_utf16,
        inserted_utf16: entry.change.removed_utf16,
      }
      self.redo_stack.push({ root: current_root, change: entry.change })
      self.root = entry.root
      self.revision = self.revision + 1L
      self.line_cache = None
      Ok(inverse)
    }
  }
}

///|
pub fn TextBuffer::redo(self : TextBuffer) -> Result[@c.TextChange, @c.TextError] {
  match self.redo_stack.pop() {
    None => Err(@c.TextError::NothingToRedo)
    Some(entry) => {
      let previous_root = self.root
      self.undo_stack.push({ root: previous_root, change: entry.change })
      self.root = entry.root
      self.revision = self.revision + 1L
      self.line_cache = None
      Ok({
        ..entry.change,
        revision: self.revision,
      })
    }
  }
}

///|
fn compute_line_starts(text : String) -> Array[Int32] {
  let starts : Array[Int32] = [0]
  let mut pos = 0
  let mut prev_cr = false
  for c in text {
    let cp = c.to_int()
    let units = if cp > 0xFFFF { 2 } else { 1 }
    if cp == 10 {
      if !prev_cr {
        starts.push(pos + units)
      }
      prev_cr = false
    } else if cp == 13 {
      starts.push(pos + units)
      prev_cr = true
    } else {
      prev_cr = false
    }
    pos = pos + units
  }
  // CRLF: the LF after CR must not add a second line start. Remove the start
  // that would have been added at CR+1 when it points inside CRLF.
  let fixed : Array[Int32] = []
  let mut i = 0
  while i < starts.length() {
    fixed.push(starts[i])
    i = i + 1
  }
  // Note: CRLF handling above pushes after CR; when LF arrives prev_cr is true
  // so no push happens, but the CR start is already correct (line after CRLF
  // begins at CR+2). Rebuild explicitly to avoid off-by-one.
  starts.clear()
  starts.push(0)
  let mut p = 0
  while p < text.length() {
    // Scan one code point at a time using slice-free iteration is not possible
    // by offset; use the char list collected below.
    p = text.length()
  }
  fixed
}

///|
fn scalar_scan(text : String) -> Array[(Int32, Int32)] {
  let out : Array[(Int32, Int32)] = []
  let mut pos = 0
  for c in text {
    let cp = c.to_int()
    let units = if cp > 0xFFFF { 2 } else { 1 }
    out.push((pos, cp))
    pos = pos + units
  }
  out
}

///|
fn line_starts_of(text : String) -> Array[Int32] {
  let scalars = scalar_scan(text)
  let starts : Array[Int32] = [0]
  let mut i = 0
  let n = scalars.length()
  while i < n {
    let (pos, cp) = scalars[i]
    if cp == 13 {
      if i + 1 < n && scalars[i + 1].0 == pos + 1 && scalars[i + 1].1 == 10 {
        let next_pos = pos + 2
        if next_pos <= text.length() {
          starts.push(next_pos)
        }
        i = i + 2
        continue
      } else {
        starts.push(pos + 1)
      }
    } else if cp == 10 {
      starts.push(pos + 1)
    }
    i = i + 1
  }
  starts
}

///|
fn TextBuffer::ensure_lines(self : TextBuffer) -> Array[Int32] {
  match self.line_cache {
    Some(v) => v
    None => {
      let v = line_starts_of(rope_to_string(self.root))
      self.line_cache = Some(v)
      v
    }
  }
}

///|
pub fn TextBuffer::line_count(self : TextBuffer) -> Int32 {
  self.ensure_lines().length()
}

///|
pub fn TextBuffer::line_start(self : TextBuffer, line : Int32) -> Int32? {
  let starts = self.ensure_lines()
  if line < 0 || line >= starts.length() {
    None
  } else {
    Some(starts[line])
  }
}

///|
pub fn TextBuffer::line_end(self : TextBuffer, line : Int32) -> Int32? {
  let starts = self.ensure_lines()
  if line < 0 || line >= starts.length() {
    return None
  }
  if line + 1 < starts.length() {
    Some(starts[line + 1] - 1)
  } else {
    Some(rope_len(self.root))
  }
}

///|
pub fn TextBuffer::line_of_offset(self : TextBuffer, offset : Int32) -> Int32 {
  let starts = self.ensure_lines()
  let clamped = offset.max(0).min(rope_len(self.root))
  let mut line = 0
  let mut i = 0
  while i < starts.length() {
    if starts[i] <= clamped {
      line = i
    }
    i = i + 1
  }
  line
}

///|
pub fn TextBuffer::line_text(self : TextBuffer, line : Int32) -> String? {
  let starts = self.ensure_lines()
  if line < 0 || line >= starts.length() {
    return None
  }
  let start = starts[line]
  let end = if line + 1 < starts.length() {
    starts[line + 1]
  } else {
    rope_len(self.root)
  }
  // Strip trailing CR/LF from the returned line text.
  let mut raw_end = end
  while raw_end > start {
    let slice = rope_to_string(self.root)
    let char_before = @c.r3_slice_utf16(slice, raw_end - 1, raw_end)
    match char_before {
      Some(s) =>
        if s == "\n" || s == "\r" {
          raw_end = raw_end - 1
        } else {
          break
        }
      None => break
    }
  }
  @c.r3_slice_utf16(rope_to_string(self.root), start, raw_end)
}

///|
pub impl @c.TextStore for TextBuffer with fn revision(self) {
  self.revision
}

///|
pub impl @c.TextStore for TextBuffer with fn text(self) {
  rope_to_string(self.root)
}

///|
pub impl @c.TextStore for TextBuffer with fn utf16_len(self) {
  rope_len(self.root)
}

///|
pub impl @c.TextStore for TextBuffer with fn replace(self, start, end, insert) {
  self.replace(start, end, insert)
}

///|
pub impl @c.TextStore for TextBuffer with fn undo(self) {
  self.undo()
}

///|
pub impl @c.TextStore for TextBuffer with fn redo(self) {
  self.redo()
}
