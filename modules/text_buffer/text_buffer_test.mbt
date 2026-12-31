// Independent tests for C05 balanced rope text buffer.

///|
fn tb_ref_replace(s : String, start : Int32, end : Int32, insert : String) -> String {
  let total = @c.r3_utf16_len(s)
  let prefix = match @c.r3_slice_utf16(s, 0, start) {
    Some(v) => v
    None => ""
  }
  let suffix = match @c.r3_slice_utf16(s, end, total) {
    Some(v) => v
    None => ""
  }
  prefix + insert + suffix
}

///|
test "rope edits match string reference with mixed text and CRLF" {
  let buf = TextBuffer::new("a😀中\r\nline2\n")
  let mut ref = "a😀中\r\nline2\n"
  // Replace the emoji by UTF-16 [1,3).
  match buf.replace(1, 3, "xy") {
    Ok(ch) =>
      if ch.removed_utf16 != 2 || ch.inserted_utf16 != 2 || ch.new_caret() != 3 {
        fail("emoji replace change wrong")
      }
    Err(_) => fail("emoji replace failed")
  }
  ref = tb_ref_replace(ref, 1, 3, "xy")
  if buf.text() != ref {
    fail("after emoji replace: \{buf.text()}")
  }
  // Cross-line replacement.
  match buf.replace(3, 7, "中😀") {
    Ok(_) => ()
    Err(_) => fail("cross-line replace failed")
  }
  ref = tb_ref_replace(ref, 3, 7, "中😀")
  if buf.text() != ref {
    fail("after cross-line replace mismatch")
  }
  // Combining mark + ASCII insertion at end and beginning.
  ignore(buf.replace(0, 0, "e\u{0301}"))
  ref = tb_ref_replace(ref, 0, 0, "e\u{0301}")
  ignore(buf.replace(buf.utf16_len(), buf.utf16_len(), "终"))
  ref = tb_ref_replace(ref, @c.r3_utf16_len(ref), @c.r3_utf16_len(ref), "终")
  if buf.text() != ref {
    fail("final rope text mismatch")
  }
  // Invalid ranges and surrogate splits rejected without changing text.
  match buf.replace(-1, 0, "x") {
    Err(@c.TextError::OutOfRange) => ()
    Err(_) => fail("wrong error for negative range")
    Ok(_) => fail("negative range accepted")
  }
  match buf.replace(0, buf.utf16_len() + 1, "x") {
    Err(@c.TextError::OutOfRange) => ()
    Err(_) => fail("wrong error for too-large range")
    Ok(_) => fail("too-large range accepted")
  }
  let before = buf.text()
  // Find the emoji offset and try splitting its surrogate pair.
  // String begins with "e\u0301xy中😀..." so first emoji is at offset 4.
  match buf.replace(7, 8, "z") {
    Err(@c.TextError::SurrogateBoundary) => ()
    Err(_) => fail("wrong error for surrogate split")
    Ok(_) => fail("surrogate-splitting edit accepted")
  }
  if buf.text() != before {
    fail("failed edit modified text")
  }
}

///|
test "undo redo and branch invalidation with monotonic revisions" {
  let buf = TextBuffer::new("abc")
  ignore(buf.replace(1, 2, "XYZ"))
  let rev2 = buf.revision()
  if buf.text() != "aXYZc" || rev2 != 2L {
    fail("edit before undo wrong")
  }
  match buf.undo() {
    Ok(ch) =>
      if buf.text() != "abc" || ch.revision != 3L || buf.revision() != 3L {
        fail("undo failed")
      }
    Err(_) => fail("undo error")
  }
  match buf.redo() {
    Ok(_) => ()
    Err(_) => fail("redo failed")
  }
  if buf.text() != "aXYZc" || buf.revision() != 4L {
    fail("redo mismatch")
  }
  // Undo then a new edit must invalidate redo branch.
  ignore(buf.undo())
  ignore(buf.replace(0, 1, "Q"))
  if buf.can_redo() {
    fail("new edit did not clear redo branch")
  }
  match buf.redo() {
    Err(@c.TextError::NothingToRedo) => ()
    Err(_) => fail("wrong error for redo after branch")
    Ok(_) => fail("stale redo succeeded")
  }
  // Undo all the way then extra undo errors cleanly.
  ignore(buf.undo())
  match buf.undo() {
    Err(@c.TextError::NothingToUndo) => ()
    Err(_) => fail("wrong error for empty undo")
    Ok(_) => fail("extra undo succeeded")
  }
}

///|
test "line index handles CRLF, lone CR, trailing newline and offsets" {
  let buf = TextBuffer::new("a\r\nb\nc\rd")
  if buf.line_count() != 4 {
    fail("line_count wrong: \{buf.line_count()}")
  }
  let expected_starts = [0, 3, 5, 7]
  for i in 0..<4 {
    match buf.line_start(i) {
      Some(v) =>
        if v != expected_starts[i] {
          fail("line \{i} start \{v} != \{expected_starts[i]}")
        }
      None => fail("line start missing")
    }
  }
  if buf.line_of_offset(4) != 1 || buf.line_of_offset(7) != 3 {
    fail("line_of_offset wrong")
  }
  match buf.line_text(0) {
    Some(t) =>
      if t != "a" {
        fail("line text wrong: \{t}")
      }
    None => fail("line_text 0 missing")
  }
  // Trailing newline creates a final empty line.
  let trailing = TextBuffer::new("x\n")
  if trailing.line_count() != 2 {
    fail("trailing newline line count wrong")
  }
  match trailing.line_text(1) {
    Some(t) =>
      if t != "" {
        fail("trailing empty line wrong")
      }
    None => fail("trailing line missing")
  }
}

///|
test "hundred thousand lines: end/middle edits are logarithmic and cheap" {
  // Build 100k lines via doubling to avoid O(n^2) string concatenation.
  let mut chunk = ""
  for i in 0..<1000 {
    chunk += "line " + i.to_string() + "\n"
  }
  let mut big = ""
  for _ in 0..<100 {
    big += chunk
  }
  let buf = TextBuffer::new(big)
  if buf.line_count() != 100_000 + 1 {
    fail("100k line count wrong: \{buf.line_count()}")
  }
  let total = buf.utf16_len()
  // Insert at start, middle and end; check selected content and costs.
  match buf.replace(0, 0, "HEAD-") {
    Ok(_) => ()
    Err(_) => fail("head insert failed")
  }
  if buf.last_edit_stats().chars_copied > 4096 ||
    buf.last_edit_stats().node_visits > 500 {
    fail(
      "head insert copied too much: copied=\{buf.last_edit_stats().chars_copied} visits=\{buf.last_edit_stats().node_visits}",
    )
  }
  match buf.replace(total / 2, total / 2, "MID-") {
    Ok(_) => ()
    Err(_) => fail("middle insert failed")
  }
  if buf.last_edit_stats().chars_copied > 4096 {
    fail("middle insert copied whole rope")
  }
  match buf.replace(buf.utf16_len(), buf.utf16_len(), "TAIL") {
    Ok(_) => ()
    Err(_) => fail("tail insert failed")
  }
  if buf.last_edit_stats().chars_copied > 4096 {
    fail("tail insert copied whole rope")
  }
  match buf.replace(0, 5, "") {
    Ok(_) => ()
    Err(_) => fail("head delete failed")
  }
  if buf.root_depth() > 40 {
    fail("rope became unbalanced: depth=\{buf.root_depth()}")
  }
  if buf.line_count() != 100_000 + 1 {
    fail("line count changed unexpectedly: \{buf.line_count()}")
  }
  match buf.line_text(0) {
    Some(t) =>
      if t != "line 0" {
        fail("first line wrong after edits: \{t}")
      }
    None => fail("first line missing")
  }
  let snap = buf.snapshot()
  if snap.utf16_len != buf.utf16_len() || snap.revision != buf.revision() {
    fail("snapshot metadata mismatch")
  }
}

///|
fn tb_ref_line_data(s : String) -> (Array[Int32], Array[Int32]) {
  let scalars : Array[(Int32, Int32)] = []
  let mut pos = 0
  for c in s {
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
fn tb_ref_line_of_offset(starts : Array[Int32], offset : Int32) -> Int32 {
  let mut line = 0
  let mut i = 0
  while i < starts.length() {
    if starts[i] <= offset {
      line = i
    }
    i = i + 1
  }
  line
}

///|
fn tb_compare_with_ref(buf : TextBuffer, ref : String) -> String? {
  if buf.text() != ref {
    return Some("exported text mismatch")
  }
  let total = @c.r3_utf16_len(ref)
  if buf.utf16_len() != total {
    return Some("utf16_len mismatch: \{buf.utf16_len()} vs \{total}")
  }
  let (starts, ends) = tb_ref_line_data(ref)
  if buf.line_count() != starts.length() {
    return Some("line_count mismatch: \{buf.line_count()} vs \{starts.length()}")
  }
  let mut i = 0
  while i < starts.length() {
    match buf.line_start(i) {
      Some(v) =>
        if v != starts[i] {
          return Some("line_start(\{i}) \{v} != \{starts[i]}")
        }
      None => return Some("line_start(\{i}) missing")
    }
    match buf.line_end(i) {
      Some(v) =>
        if v != ends[i] {
          return Some("line_end(\{i}) \{v} != \{ends[i]}")
        }
      None => return Some("line_end(\{i}) missing")
    }
    match buf.line_text(i) {
      Some(t) => {
        let expected = match @c.r3_slice_utf16(ref, starts[i], ends[i]) {
          Some(v) => v
          None => return Some("reference slice failed")
        }
        if t != expected {
          return Some("line_text(\{i}) mismatch")
        }
      }
      None => return Some("line_text(\{i}) missing")
    }
    i = i + 1
  }
  let mut off = 0
  while off <= total {
    let got = buf.line_of_offset(off)
    let want = tb_ref_line_of_offset(starts, off)
    if got != want {
      return Some("line_of_offset(\{off}) \{got} != \{want}")
    }
    off = off + 1
  }
  None
}

///|
test "cached node summaries: cross-leaf CRLF split/merge and offsets" {
  let prefix = "a".repeat(1023)
  let buf = TextBuffer::new(prefix + "\r\nb")
  match tb_compare_with_ref(buf, prefix + "\r\nb") {
    Some(e) => fail(e)
    None => ()
  }
  // The CR finishes leaf 1 and the LF starts leaf 2; offset between them stays
  // on line 0 in the string reference.
  if buf.line_of_offset(1023) != 0 || buf.line_of_offset(1024) != 0 ||
    buf.line_of_offset(1025) != 1 {
    fail("CR/LF offset semantics wrong across leaf boundary")
  }
  // Deleting the CR merges the summary back to a single LF terminator.
  ignore(buf.replace(1023, 1024, ""))
  match tb_compare_with_ref(buf, prefix + "\nb") {
    Some(e) => fail("after delete CR: " + e)
    None => ()
  }
  // Undo restores the cross-leaf CRLF root and its cached summary.
  ignore(buf.undo())
  match tb_compare_with_ref(buf, prefix + "\r\nb") {
    Some(e) => fail("after undo: " + e)
    None => ()
  }
  // Insert another CR before the LF to form CRCRLF and then remove it.
  ignore(buf.replace(1024, 1024, "\r"))
  match tb_compare_with_ref(buf, prefix + "\r\r\nb") {
    Some(e) => fail("after insert CR: " + e)
    None => ()
  }
  ignore(buf.redo())
  // Redo branch was invalidated by the new edit, so nothing to redo.
  if buf.can_redo() {
    fail("redo branch not cleared after cross-leaf edit")
  }
  // Cross-leaf CRLF insertion: build CR and LF in separate leaves.
  let b2 = TextBuffer::new(prefix + "xy")
  ignore(b2.replace(1023, 1025, ""))
  ignore(b2.replace(1023, 1023, "\r"))
  ignore(b2.replace(1024, 1024, "\n"))
  match tb_compare_with_ref(b2, prefix + "\r\n") {
    Some(e) => fail("after join CR/LF: " + e)
    None => ()
  }
}

///|
test "fixed-seed random edits match string reference and branches" {
  let seed = 0x12345678U
  let mut state = seed.to_int()
  let alphabet : Array[String] = [
    "a", "b", "中", "😀", "e\u{0301}", "\r", "\n", "\r\n", "Z", "  ",
  ]
  let mut ref = "head\r\nline😀中\u{0301}\nend\r"
  let buf = TextBuffer::new(ref)
  let mut op = 0
  while op < 250 {
    state = (state * 1664525 + 1013904223).to_int()
    let kind = ((state >> 8) & 0x7FFFFFFF) % 100
    let total = @c.r3_utf16_len(ref)
    // Choose a valid UTF-16 boundary from the reference string.
    let boundaries : Array[Int32] = []
    let mut p = 0
    boundaries.push(0)
    for c in ref {
      p = p + (if c.to_int() > 0xFFFF { 2 } else { 1 })
      boundaries.push(p)
    }
    let bcount = boundaries.length()
    let bi = ((state >> 3) & 0x7FFFFFFF) % bcount
    let start = boundaries[bi]
    let end = boundaries[((state >> 5) & 0x7FFFFFFF) % bcount]
    let hi = start.max(end)
    let lo = start.min(end)
    if kind < 55 {
      // Insert.
      let pick = ((state >> 11) & 0x7FFFFFFF) % alphabet.length()
      let ins = if ((state >> 13) & 3) == 0 {
        alphabet[pick] + alphabet[(pick + 3) % alphabet.length()]
      } else {
        alphabet[pick]
      }
      match buf.replace(lo, lo, ins) {
        Ok(_) => ref = tb_ref_replace(ref, lo, lo, ins)
        Err(_) => fail("random insert rejected")
      }
    } else if kind < 85 {
      // Delete a range.
      match buf.replace(lo, hi, "") {
        Ok(_) => ref = tb_ref_replace(ref, lo, hi, "")
        Err(_) => fail("random delete rejected")
      }
    } else {
      // Replace a range.
      let pick = ((state >> 17) & 0x7FFFFFFF) % alphabet.length()
      match buf.replace(lo, hi, alphabet[pick]) {
        Ok(_) => ref = tb_ref_replace(ref, lo, hi, alphabet[pick])
        Err(_) => fail("random replace rejected")
      }
    }
    match tb_compare_with_ref(buf, ref) {
      Some(e) => fail("op \{op}: \{e}")
      None => ()
    }
    if buf.root_depth() > 48 {
      fail("random edits unbalanced depth: \{buf.root_depth()}")
    }
    // Occasionally undo and redo, verifying the whole reference state.
    if op % 23 == 22 && buf.can_undo() {
      // Rebuild the previous reference by replacing current with undo result.
      match buf.undo() {
        Ok(_) => {
          // Derive the reference by replaying from the exported text.
          let prev = buf.text()
          ref = prev
          match tb_compare_with_ref(buf, ref) {
            Some(e) => fail("undo op \{op}: \{e}")
            None => ()
          }
          match buf.redo() {
            Ok(_) => {
              // Redo returns to the state before undo; check internal equality
              // by round-tripping text through the reference helper.
              ref = buf.text()
              match tb_compare_with_ref(buf, ref) {
                Some(e) => fail("redo op \{op}: \{e}")
                None => ()
              }
            }
            Err(_) => fail("redo after undo failed")
          }
        }
        Err(_) => fail("undo failed")
      }
    }
    op = op + 1
  }
  // Surrogate splits still rejected on the live rope and leave it untouched.
  let before = buf.text()
  let emoji_pos = match before.find("😀") {
    Some(i) => i
    None => -1
  }
  if emoji_pos >= 0 {
    match buf.replace(emoji_pos + 1, emoji_pos + 1, "x") {
      Err(@c.TextError::SurrogateBoundary) => ()
      Err(_) => fail("wrong error splitting surrogate")
      Ok(_) => fail("surrogate split accepted")
    }
  }
  if buf.text() != before {
    fail("failed surrogate edit changed text")
  }
}

///|
test "edit stats stay logarithmic, export separately metered, P95 bounded" {
  let mut chunk = ""
  for i in 0..<1000 {
    chunk += "line " + i.to_string() + "\n"
  }
  let mut big = ""
  for _ in 0..<100 {
    big += chunk
  }
  let buf = TextBuffer::new(big)
  if buf.line_count() != 100_001 {
    fail("100k line count wrong: \{buf.line_count()}")
  }
  let visits_hist : Array[Int32] = []
  let mut copied_max = 0
  let mut i = 0
  while i < 60 {
    let total = buf.utf16_len()
    let pos = match i % 3 {
      0 => 0
      1 => total / 2
      _ => total
    }
    let ch = if i % 2 == 0 { "x" } else { "中" }
    match buf.replace(pos, pos, ch) {
      Ok(_) => ()
      Err(_) => fail("single-char insert failed")
    }
    let st = buf.last_edit_stats()
    visits_hist.push(st.node_visits)
    if st.chars_copied > copied_max {
      copied_max = st.chars_copied
    }
    if st.node_visits > 200 || st.chars_copied > 4096 {
      fail(
        "single-char edit too expensive: visits=\{st.node_visits} copied=\{st.chars_copied}",
      )
    }
    if buf.root_depth() > 40 {
      fail("rope depth grew: \{buf.root_depth()}")
    }
    // Query operations must not alter edit stats or trigger full export.
    let before_edit = buf.last_edit_stats()
    let before_export = buf.last_export_stats()
    ignore(buf.line_count())
    ignore(buf.line_start(50_000))
    ignore(buf.line_of_offset(12_345))
    ignore(buf.line_text(70_000))
    let after_edit = buf.last_edit_stats()
    let after_export = buf.last_export_stats()
    if after_edit.node_visits != before_edit.node_visits ||
      after_edit.chars_copied != before_edit.chars_copied ||
      after_edit.depth != before_edit.depth {
      fail("line query mutated edit stats")
    }
    if after_export.node_visits != before_export.node_visits ||
      after_export.chars_exported != before_export.chars_exported {
      fail("line query performed full export")
    }
    // Undo/redo single-char edits restore roots without recomputation.
    ignore(buf.undo())
    ignore(buf.redo())
    i = i + 1
  }
  // P95 node visits across 60 single-character edits.
  let sorted = visits_hist.copy()
  let n = sorted.length()
  let mut a = 1
  while a < n {
    let v = sorted[a]
    let mut j = a - 1
    while j >= 0 && sorted[j] > v {
      sorted[j + 1] = sorted[j]
      j = j - 1
    }
    sorted[j + 1] = v
    a = a + 1
  }
  let p95 = sorted[((n * 95 + 99) / 100) - 1]
  if p95 > 120 {
    fail("P95 node visits too high: \{p95}")
  }
  // Deletes at head/middle/tail also remain cheap.
  let total2 = buf.utf16_len()
  for pos in [total2 - 1, total2 / 2, 0] {
    match buf.replace(pos, pos + 1, "") {
      Ok(_) => ()
      Err(_) => fail("single-char delete failed")
    }
    let st = buf.last_edit_stats()
    if st.node_visits > 200 || st.chars_copied > 4096 {
      fail("delete stats too large: visits=\{st.node_visits} copied=\{st.chars_copied}")
    }
  }
  // Explicit full export is metered separately and does not change edit stats.
  let edit_before = buf.last_edit_stats()
  let exported = buf.text()
  let ex = buf.last_export_stats()
  if ex.chars_exported != buf.utf16_len() || ex.chars_exported != @c.r3_utf16_len(exported) ||
    ex.leaves_visited != buf.leaf_count() || ex.node_visits == 0 {
    fail("export stats wrong")
  }
  let edit_after = buf.last_edit_stats()
  if edit_after.node_visits != edit_before.node_visits ||
    edit_after.chars_copied != edit_before.chars_copied {
    fail("export changed edit stats")
  }
  println("C05_METRICS copied_max=\{copied_max} p95_visits=\{p95} export_nodes=\{ex.node_visits} leaves=\{ex.leaves_visited}")
}

///|
test "read_range/read_line interface, export separation and cross-leaf flag grapheme" {
  let buf = TextBuffer::new("first\r\nsecond\nthird")
  let before_export = buf.last_export_stats()
  if buf.line_count() != 3 {
    fail("line count wrong: \{buf.line_count()}")
  }
  match buf.read_line(0) {
    Ok(t) =>
      if t != "first" {
        fail("read_line 0 wrong: \{t}")
      }
    Err(_) => fail("read_line 0 failed")
  }
  match buf.read_line(1) {
    Ok(t) =>
      if t != "second" {
        fail("read_line 1 wrong: \{t}")
      }
    Err(_) => fail("read_line 1 failed")
  }
  match buf.read_line(2) {
    Ok(t) =>
      if t != "third" {
        fail("read_line 2 wrong: \{t}")
      }
    Err(_) => fail("read_line 2 failed")
  }
  match buf.read_range(0, 5) {
    Ok(t) =>
      if t != "first" {
        fail("read_range prefix wrong")
      }
    Err(_) => fail("read_range failed")
  }
  match buf.read_range(5, 7) {
    Ok(t) =>
      if t != "\r\n" {
        fail("read_range CRLF wrong")
      }
    Err(_) => fail("read_range CRLF failed")
  }
  match buf.read_range(0, 999) {
    Err(@c.TextError::OutOfRange) => ()
    _ => fail("read_range out of range accepted")
  }
  match buf.read_line(9) {
    Err(@c.TextError::OutOfRange) => ()
    _ => fail("read_line out of range accepted")
  }
  let after_export = buf.last_export_stats()
  if after_export.node_visits != before_export.node_visits ||
    after_export.chars_exported != before_export.chars_exported {
    fail("range/line reads performed full export")
  }
  let emoji = TextBuffer::new("😀")
  match emoji.read_range(1, 2) {
    Err(@c.TextError::SurrogateBoundary) => ()
    _ => fail("read_range surrogate split accepted")
  }
  // Flag pair straddling a rope leaf boundary stays one grapheme and deletes
  // only at legal cluster boundaries.
  let prefix = "a".repeat(1023)
  let buf2 = TextBuffer::new(prefix + "🇨🇳b")
  match buf2.line_text(0) {
    Some(t) =>
      if @c.r3_next_grapheme_boundary(t, 1023) != 1027 ||
        @c.r3_prev_grapheme_boundary(t, 1027) != 1023 {
        fail("cross-leaf flag grapheme boundary wrong")
      }
    None => fail("cross-leaf line text missing")
  }
  match buf2.replace(1023, 1027, "") {
    Ok(_) => ()
    Err(_) => fail("cross-leaf flag delete failed")
  }
  if buf2.text() != prefix + "b" {
    fail("cross-leaf flag delete result wrong")
  }
  // Trait interface exposes the same line/range reads without full export.
  let store : &@c.TextStore = buf
  if store.line_count() != 3 || store.line_of_offset(7) != 1 {
    fail("trait line index wrong")
  }
  match store.read_line(1) {
    Ok(t) =>
      if t != "second" {
        fail("trait read_line wrong")
      }
    Err(_) => fail("trait read_line failed")
  }
}
