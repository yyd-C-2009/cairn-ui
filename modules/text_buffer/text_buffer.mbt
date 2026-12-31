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
pub(all) struct ExportStats {
  chars_exported : Int32
  node_visits : Int32
  leaves_visited : Int32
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
priv struct LeafData {
  text : String
  len : Int32
  newlines : Int32
  starts_lf : Bool
  ends_cr : Bool
}

///|
priv struct BranchData {
  left : Rope
  right : Rope
  len : Int32
  newlines : Int32
  starts_lf : Bool
  ends_cr : Bool
  height : Int32
  leaves : Int32
}

///|
priv enum Rope {
  Empty
  Leaf(LeafData)
  Branch(BranchData)
}

///|
fn leaf_summary(s : String) -> LeafData {
  let mut len = 0
  let mut newlines = 0
  let mut prev_cr = false
  let mut first = true
  let mut starts_lf = false
  let mut ends_cr = false
  for c in s {
    let cp = c.to_int()
    let units = if cp > 0xFFFF {
      2
    } else {
      1
    }
    if first {
      starts_lf = cp == 10
      first = false
    }
    if cp == 10 {
      if !prev_cr {
        newlines = newlines + 1
      }
      prev_cr = false
      ends_cr = false
    } else if cp == 13 {
      newlines = newlines + 1
      prev_cr = true
      ends_cr = true
    } else {
      prev_cr = false
      ends_cr = false
    }
    len = len + units
  }
  { text: s, len, newlines, starts_lf, ends_cr }
}

///|
fn rope_height(r : Rope) -> Int32 {
  match r {
    Empty => 0
    Leaf(_) => 1
    Branch(b) => b.height
  }
}

///|
fn rope_len(r : Rope) -> Int32 {
  match r {
    Empty => 0
    Leaf(d) => d.len
    Branch(b) => b.len
  }
}

///|
fn rope_newlines(r : Rope) -> Int32 {
  match r {
    Empty => 0
    Leaf(d) => d.newlines
    Branch(b) => b.newlines
  }
}

///|
fn rope_starts_lf(r : Rope) -> Bool {
  match r {
    Empty => false
    Leaf(d) => d.starts_lf
    Branch(b) => b.starts_lf
  }
}

///|
fn rope_ends_cr(r : Rope) -> Bool {
  match r {
    Empty => false
    Leaf(d) => d.ends_cr
    Branch(b) => b.ends_cr
  }
}

///|
fn rope_leaf_count(r : Rope) -> Int32 {
  match r {
    Empty => 0
    Leaf(_) => 1
    Branch(b) => b.leaves
  }
}

///|
fn make_branch(l : Rope, r : Rope, ctr : EditCounters) -> Rope {
  match (l, r) {
    (Empty, _) => r
    (_, Empty) => l
    _ => {
      ctr.created = ctr.created + 1
      let llen = rope_len(l)
      let rlen = rope_len(r)
      let merge = rope_ends_cr(l) && rope_starts_lf(r)
      let lnew = rope_newlines(l)
      let rnew = rope_newlines(r)
      Branch({
        left: l,
        right: r,
        len: llen + rlen,
        newlines: lnew + rnew - (if merge {
          1
        } else {
          0
        }),
        starts_lf: if llen > 0 {
          rope_starts_lf(l)
        } else {
          rope_starts_lf(r)
        },
        ends_cr: if rlen > 0 {
          rope_ends_cr(r)
        } else {
          rope_ends_cr(l)
        },
        height: 1 + rope_height(l).max(rope_height(r)),
        leaves: rope_leaf_count(l) + rope_leaf_count(r),
      })
    }
  }
}

///|
fn balance_rope(r : Rope, ctr : EditCounters) -> Rope {
  match r {
    Branch(b) => {
      let hl = rope_height(b.left)
      let hr = rope_height(b.right)
      if hl > hr + 1 {
        match b.left {
          Branch(lb) =>
            if rope_height(lb.left) >= rope_height(lb.right) {
              ctr.visits = ctr.visits + 1
              make_branch(lb.left, make_branch(lb.right, b.right, ctr), ctr)
            } else {
              match lb.right {
                Branch(lrb) => {
                  ctr.visits = ctr.visits + 1
                  make_branch(
                    make_branch(lb.left, lrb.left, ctr),
                    make_branch(lrb.right, b.right, ctr),
                    ctr,
                  )
                }
                _ => r
              }
            }
          _ => r
        }
      } else if hr > hl + 1 {
        match b.right {
          Branch(rb) =>
            if rope_height(rb.right) >= rope_height(rb.left) {
              ctr.visits = ctr.visits + 1
              make_branch(make_branch(b.left, rb.left, ctr), rb.right, ctr)
            } else {
              match rb.left {
                Branch(rlb) => {
                  ctr.visits = ctr.visits + 1
                  make_branch(
                    make_branch(b.left, rlb.left, ctr),
                    make_branch(rlb.right, rb.right, ctr),
                    ctr,
                  )
                }
                _ => r
              }
            }
          _ => r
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
          Branch(b) =>
            balance_rope(make_branch(b.left, rope_join(b.right, r, ctr), ctr), ctr)
          _ => make_branch(l, r, ctr)
        }
      } else if hr > hl + 1 {
        match r {
          Branch(b) =>
            balance_rope(make_branch(rope_join(l, b.left, ctr), b.right, ctr), ctr)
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
fn make_leaf(s : String, ctr : EditCounters) -> Rope {
  if s.length() == 0 {
    Empty
  } else {
    ctr.created = ctr.created + 1
    Leaf(leaf_summary(s))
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
    Leaf(d) => {
      let left_s = rope_slice_leaf(d.text, 0, pos)
      let right_s = rope_slice_leaf(d.text, pos, d.len)
      ctr.copied = ctr.copied + @c.r3_utf16_len(left_s) + @c.r3_utf16_len(right_s)
      (make_leaf(left_s, ctr), make_leaf(right_s, ctr))
    }
    Branch(b) => {
      let llen = rope_len(b.left)
      if pos < llen {
        let (a, b2) = rope_split(b.left, pos, ctr)
        (a, rope_join(b2, b.right, ctr))
      } else if pos == llen {
        (b.left, b.right)
      } else {
        let (a, b2) = rope_split(b.right, pos - llen, ctr)
        (rope_join(b.left, a, ctr), b2)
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
    Leaf(d) => @c.r3_is_utf16_boundary(d.text, offset)
    Branch(b) => {
      let llen = rope_len(b.left)
      if offset < llen {
        rope_is_boundary(b.left, offset, llen)
      } else if offset == llen {
        true
      } else {
        rope_is_boundary(b.right, offset - llen, total - llen)
      }
    }
  }
}

///|
fn rope_char_code_at(r : Rope, offset : Int32) -> Int32 {
  match r {
    Empty => -1
    Leaf(d) => {
      let mut pos = 0
      for c in d.text {
        let cp = c.to_int()
        if pos == offset {
          return cp
        }
        pos = pos + (if cp > 0xFFFF {
          2
        } else {
          1
        })
      }
      -1
    }
    Branch(b) => {
      let llen = rope_len(b.left)
      if offset < llen {
        rope_char_code_at(b.left, offset)
      } else {
        rope_char_code_at(b.right, offset - llen)
      }
    }
  }
}

///|
fn rope_append_slice(
  r : Rope,
  start : Int32,
  end : Int32,
  out : Array[String],
) -> Unit {
  if end <= start || start < 0 {
    return
  }
  match r {
    Empty => ()
    Leaf(d) => {
      let s = match @c.r3_slice_utf16(d.text, start, end) {
        Some(v) => v
        None => ""
      }
      if s.length() > 0 {
        out.push(s)
      }
    }
    Branch(b) => {
      let llen = rope_len(b.left)
      if start < llen {
        rope_append_slice(b.left, start, end.min(llen), out)
      }
      if end > llen {
        rope_append_slice(b.right, (start - llen).max(0), end - llen, out)
      }
    }
  }
}

///|
fn rope_slice_to_string(r : Rope, start : Int32, end : Int32) -> String {
  let chunks : Array[String] = []
  rope_append_slice(r, start, end, chunks)
  let mut out = ""
  for s in chunks {
    out += s
  }
  out
}

///|
priv struct ExportCounters {
  mut chars : Int32
  mut visits : Int32
  mut leaves : Int32
}

///|
fn rope_export(r : Rope, ctr : ExportCounters) -> String {
  match r {
    Empty => ""
    Leaf(d) => {
      ctr.visits = ctr.visits + 1
      ctr.leaves = ctr.leaves + 1
      ctr.chars = ctr.chars + d.len
      d.text
    }
    Branch(b) => {
      ctr.visits = ctr.visits + 1
      let left = rope_export(b.left, ctr)
      let right = rope_export(b.right, ctr)
      left + right
    }
  }
}

///|
fn split_chunks(text : String) -> Array[String] {
  let chunks : Array[String] = []
  let mut current = ""
  let mut count = 0
  for c in text {
    current += c.to_string()
    count = count + (if c.to_int() > 0xFFFF {
      2
    } else {
      1
    })
    if count >= 1024 {
      chunks.push(current)
      current = ""
      count = 0
    }
  }
  if current.length() > 0 {
    chunks.push(current)
  }
  chunks
}

///|
fn build_balanced(
  chunks : Array[String],
  start : Int32,
  end : Int32,
  ctr : EditCounters,
) -> Rope {
  if start >= end {
    return Empty
  }
  if end - start == 1 {
    let s = chunks[start]
    if s.length() == 0 {
      return Empty
    }
    ctr.created = ctr.created + 1
    return Leaf(leaf_summary(s))
  }
  let mid = (start + end) / 2
  let l = build_balanced(chunks, start, mid, ctr)
  let r = build_balanced(chunks, mid, end, ctr)
  make_branch(l, r, ctr)
}

///|
fn build_rope(text : String) -> Rope {
  if text.length() == 0 {
    return Empty
  }
  let chunks = split_chunks(text)
  let ctr : EditCounters = { visits: 0, created: 0, copied: 0 }
  build_balanced(chunks, 0, chunks.length(), ctr)
}

///|
fn build_insert(text : String, ctr : EditCounters) -> Rope {
  if text.length() == 0 {
    return Empty
  }
  let chunks = split_chunks(text)
  ctr.copied = ctr.copied + @c.r3_utf16_len(text)
  build_balanced(chunks, 0, chunks.length(), ctr)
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
  priv mut last_stats : EditStats
  priv mut last_export : ExportStats
}

///|
fn empty_stats() -> EditStats {
  { node_visits: 0, nodes_created: 0, chars_copied: 0, depth: 0 }
}

///|
fn empty_export() -> ExportStats {
  { chars_exported: 0, node_visits: 0, leaves_visited: 0 }
}

///|
pub fn TextBuffer::new(initial : String) -> TextBuffer {
  {
    root: build_rope(initial),
    revision: 1L,
    undo_stack: [],
    redo_stack: [],
    last_stats: empty_stats(),
    last_export: empty_export(),
  }
}

///|
pub fn TextBuffer::revision(self : TextBuffer) -> Int64 {
  self.revision
}

///|
pub fn TextBuffer::text(self : TextBuffer) -> String {
  let ctr : ExportCounters = { chars: 0, visits: 0, leaves: 0 }
  let out = rope_export(self.root, ctr)
  self.last_export = {
    chars_exported: ctr.chars,
    node_visits: ctr.visits,
    leaves_visited: ctr.leaves,
  }
  out
}

///|
pub fn TextBuffer::last_export_stats(self : TextBuffer) -> ExportStats {
  self.last_export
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
  let text = self.text()
  {
    revision: self.revision,
    text,
    utf16_len: rope_len(self.root),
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
  let mid = build_insert(insert, ctr)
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
      Ok({
        ..entry.change,
        revision: self.revision,
      })
    }
  }
}

///|
fn scalar_scan(text : String) -> Array[(Int32, Int32)] {
  let out : Array[(Int32, Int32)] = []
  let mut pos = 0
  for c in text {
    let cp = c.to_int()
    let units = if cp > 0xFFFF {
      2
    } else {
      1
    }
    out.push((pos, cp))
    pos = pos + units
  }
  out
}

///|
fn leaf_line_start_after_k(
  d : LeafData,
  k : Int32,
  next_starts_lf : Bool,
) -> Int32 {
  let scalars = scalar_scan(d.text)
  let mut i = 0
  let mut count = 0
  while i < scalars.length() {
    let (pos, cp) = scalars[i]
    let mut term_end = -1
    let mut next_i = i + 1
    if cp == 13 {
      if i + 1 < scalars.length() && scalars[i + 1].1 == 10 {
        term_end = pos + 2
        next_i = i + 2
      } else if i + 1 == scalars.length() {
        term_end = pos + 1 + (if next_starts_lf {
          1
        } else {
          0
        })
      } else {
        term_end = pos + 1
      }
    } else if cp == 10 {
      term_end = pos + 1
    }
    if term_end >= 0 {
      count = count + 1
      if count == k {
        return term_end
      }
    }
    i = next_i
  }
  d.len
}

///|
fn leaf_count_completed(
  d : LeafData,
  offset : Int32,
  next_starts_lf : Bool,
) -> Int32 {
  if offset <= 0 {
    return 0
  }
  let scalars = scalar_scan(d.text)
  let mut i = 0
  let mut count = 0
  while i < scalars.length() {
    let (pos, cp) = scalars[i]
    let mut term_end = -1
    let mut next_i = i + 1
    if cp == 13 {
      if i + 1 < scalars.length() && scalars[i + 1].1 == 10 {
        term_end = pos + 2
        next_i = i + 2
      } else if i + 1 == scalars.length() {
        term_end = pos + 1 + (if next_starts_lf {
          1
        } else {
          0
        })
      } else {
        term_end = pos + 1
      }
    } else if cp == 10 {
      term_end = pos + 1
    }
    if term_end >= 0 && term_end <= offset {
      count = count + 1
    }
    i = next_i
  }
  count
}

///|
fn rope_line_start_after_k(r : Rope, k : Int32, next_starts_lf : Bool) -> Int32 {
  match r {
    Empty => 0
    Leaf(d) => leaf_line_start_after_k(d, k, next_starts_lf)
    Branch(b) => {
      let lnew = rope_newlines(b.left)
      let merge = rope_ends_cr(b.left) && rope_starts_lf(b.right)
      if k <= lnew {
        rope_line_start_after_k(b.left, k, rope_starts_lf(b.right))
      } else {
        let k2 = k - lnew + (if merge {
          1
        } else {
          0
        })
        rope_len(b.left) + rope_line_start_after_k(b.right, k2, next_starts_lf)
      }
    }
  }
}

///|
fn rope_count_newlines_completed(
  r : Rope,
  offset : Int32,
  next_starts_lf : Bool,
) -> Int32 {
  if offset <= 0 {
    return 0
  }
  match r {
    Empty => 0
    Leaf(d) => leaf_count_completed(d, offset, next_starts_lf)
    Branch(b) => {
      let llen = rope_len(b.left)
      let merge = rope_ends_cr(b.left) && rope_starts_lf(b.right)
      let left_count = if offset <= llen {
        rope_count_newlines_completed(b.left, offset, rope_starts_lf(b.right))
      } else if merge {
        if offset >= llen + 1 {
          rope_newlines(b.left)
        } else {
          rope_newlines(b.left) - 1
        }
      } else {
        rope_newlines(b.left)
      }
      let right_count = if offset <= llen {
        0
      } else {
        let roff = offset - llen
        let rc = rope_count_newlines_completed(b.right, roff, next_starts_lf)
        if merge {
          (rc - 1).max(0)
        } else {
          rc
        }
      }
      left_count + right_count
    }
  }
}

///|
pub fn TextBuffer::line_count(self : TextBuffer) -> Int32 {
  rope_newlines(self.root) + 1
}

///|
pub fn TextBuffer::line_start(self : TextBuffer, line : Int32) -> Int32? {
  if line < 0 || line >= self.line_count() {
    None
  } else if line == 0 {
    Some(0)
  } else {
    Some(rope_line_start_after_k(self.root, line, false))
  }
}

///|
pub fn TextBuffer::line_end(self : TextBuffer, line : Int32) -> Int32? {
  let count = self.line_count()
  if line < 0 || line >= count {
    return None
  }
  let start = match self.line_start(line) {
    Some(v) => v
    None => return None
  }
  if line + 1 < count {
    let next_start = match self.line_start(line + 1) {
      Some(v) => v
      None => return None
    }
    let c1 = rope_char_code_at(self.root, next_start - 1)
    if c1 == 10 {
      if next_start - 2 >= start && rope_char_code_at(self.root, next_start - 2) == 13 {
        Some(next_start - 2)
      } else {
        Some(next_start - 1)
      }
    } else if c1 == 13 {
      Some(next_start - 1)
    } else {
      Some(next_start)
    }
  } else {
    Some(rope_len(self.root))
  }
}

///|
pub fn TextBuffer::line_of_offset(self : TextBuffer, offset : Int32) -> Int32 {
  let clamped = offset.max(0).min(rope_len(self.root))
  let n = rope_count_newlines_completed(self.root, clamped, false)
  n.max(0).min(self.line_count() - 1)
}

///|
pub fn TextBuffer::line_text(self : TextBuffer, line : Int32) -> String? {
  let count = self.line_count()
  if line < 0 || line >= count {
    return None
  }
  let start = match self.line_start(line) {
    Some(v) => v
    None => return None
  }
  let end = match self.line_end(line) {
    Some(v) => v
    None => return None
  }
  Some(rope_slice_to_string(self.root, start, end))
}

///|
/// Read [start, end) without exporting the full document. Validates range and
/// UTF-16 boundaries exactly like replace. Does not update export stats.
pub fn TextBuffer::read_range(
  self : TextBuffer,
  start : Int32,
  end : Int32,
) -> Result[String, @c.TextError] {
  let total = rope_len(self.root)
  if start < 0 || end < start || end > total {
    return Err(@c.TextError::OutOfRange)
  }
  if !rope_is_boundary(self.root, start, total) ||
    !rope_is_boundary(self.root, end, total) {
    return Err(@c.TextError::SurrogateBoundary)
  }
  Ok(rope_slice_to_string(self.root, start, end))
}

///|
/// Read one line's content (excluding CR/LF/CRLF) without full export.
pub fn TextBuffer::read_line(self : TextBuffer, line : Int32) -> Result[String, @c.TextError] {
  let count = self.line_count()
  if line < 0 || line >= count {
    return Err(@c.TextError::OutOfRange)
  }
  let start = match self.line_start(line) {
    Some(v) => v
    None => return Err(@c.TextError::OutOfRange)
  }
  let end = match self.line_end(line) {
    Some(v) => v
    None => return Err(@c.TextError::OutOfRange)
  }
  Ok(rope_slice_to_string(self.root, start, end))
}

///|
pub impl @c.TextStore for TextBuffer with fn revision(self) {
  self.revision
}

///|
pub impl @c.TextStore for TextBuffer with fn text(self) {
  self.text()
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

///|
pub impl @c.TextStore for TextBuffer with fn line_count(self) {
  self.line_count()
}

///|
pub impl @c.TextStore for TextBuffer with fn line_start(self, line) {
  self.line_start(line)
}

///|
pub impl @c.TextStore for TextBuffer with fn line_end(self, line) {
  self.line_end(line)
}

///|
pub impl @c.TextStore for TextBuffer with fn line_of_offset(self, offset) {
  self.line_of_offset(offset)
}

///|
pub impl @c.TextStore for TextBuffer with fn read_range(self, start, end) {
  self.read_range(start, end)
}

///|
pub impl @c.TextStore for TextBuffer with fn read_line(self, line) {
  self.read_line(line)
}
