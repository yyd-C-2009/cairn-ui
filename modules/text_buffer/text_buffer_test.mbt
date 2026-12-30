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
