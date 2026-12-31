// R4.2 production-path regression: F06 document read/write validation, atomic
// save safety, active editor targeting, focus restore and encoding preservation.

///|
fn r4_doc_test_cleanup(paths : Array[String]) -> Unit {
  for p in paths {
    ignore(r4_test_delete_file(p))
  }
}

///|
test "r4.2 document file read/write validation and atomic save safety" {
  let p_utf8 = "_build/r4_test_doc_utf8.txt"
  let p_crlf = "_build/r4_test_doc_crlf_bom.txt"
  let p_round = "_build/r4_test_doc_round.txt"
  let p_empty = "_build/r4_test_doc_empty.txt"
  let p_missing = "_build/r4_test_doc_missing_987654.txt"
  let p_bad = "_build/r4_test_doc_invalid_utf8.txt"
  let p_big = "_build/r4_test_doc_big.txt"
  let p_keep = "_build/r4_test_doc_keep.txt"
  let all = [p_utf8, p_crlf, p_round, p_empty, p_missing, p_bad, p_big, p_keep]
  r4_doc_test_cleanup(all)
  let text = "第一行 with spaces\n第二行 😀\n"
  match r4_write_document_file(p_utf8, text, false, false) {
    Ok(_) => ()
    Err(e) => fail("write utf8 failed: " + e)
  }
  let f = match r4_read_document_file(p_utf8) {
    Ok(f) => f
    Err(e) => fail("read utf8 failed: " + e)
  }
  if f.text != text || f.has_bom || f.crlf {
    fail("utf8 document roundtrip wrong: text=\{f.text} bom=\{f.has_bom} crlf=\{f.crlf}")
  }
  match r4_write_document_file(p_crlf, "line1\nline2\n", true, true) {
    Ok(_) => ()
    Err(e) => fail("write crlf+bom failed: " + e)
  }
  let f2 = match r4_read_document_file(p_crlf) {
    Ok(f) => f
    Err(e) => fail("read crlf+bom failed: " + e)
  }
  if f2.text != "line1\nline2\n" || !f2.has_bom || !f2.crlf {
    fail("crlf/bom detection wrong: text=\{f2.text} bom=\{f2.has_bom} crlf=\{f2.crlf}")
  }
  match r4_write_document_file(p_round, f2.text, f2.has_bom, f2.crlf) {
    Ok(_) => ()
    Err(e) => fail("roundtrip write failed: " + e)
  }
  let f3 = match r4_read_document_file(p_round) {
    Ok(f) => f
    Err(e) => fail("roundtrip read failed: " + e)
  }
  if f3.text != f2.text || !f3.has_bom || !f3.crlf {
    fail("encoding did not survive roundtrip")
  }
  // Empty documents are legitimate, with no BOM and no CRLF.
  match r4_write_document_file(p_empty, "", false, false) {
    Ok(_) => ()
    Err(e) => fail("write empty failed: " + e)
  }
  let fe = match r4_read_document_file(p_empty) {
    Ok(f) => f
    Err(e) => fail("read empty failed: " + e)
  }
  if fe.text != "" || fe.has_bom || fe.crlf {
    fail("empty document metadata wrong")
  }
  // Missing file reports an explicit error, never an empty document.
  match r4_read_document_file(p_missing) {
    Ok(_) => fail("missing file read unexpectedly succeeded")
    Err(e) => if !e.contains("read failed") {
      fail("missing file error unclear: " + e)
    }
  }
  if !r4_test_write_raw_file(p_bad, b"\xff\xfeA") {
    fail("raw fixture write failed")
  }
  match r4_read_document_file(p_bad) {
    Ok(_) => fail("invalid UTF-8 file was accepted")
    Err(e) => if !e.contains("invalid UTF-8") {
      fail("invalid UTF-8 error unclear: " + e)
    }
  }
  // Oversize files are rejected before allocation with the explicit limit.
  let big = "a".repeat(8 * 1024 * 1024 + 5)
  if !r4_test_write_raw_file(p_big, @utf8.encode(big)) {
    fail("big fixture write failed")
  }
  match r4_read_document_file(p_big) {
    Ok(_) => fail("oversize file was accepted")
    Err(e) => if !e.contains("too large") || !e.contains("8388608") {
      fail("oversize error unclear: " + e)
    }
  }
  // Failed atomic write leaves the original file untouched.
  match r4_write_document_file(p_keep, "keep me", false, false) {
    Ok(_) => ()
    Err(e) => fail("keep write failed: " + e)
  }
  match r4_write_document_file("_build", "cannot replace a directory", false, false) {
    Ok(_) => fail("write to directory unexpectedly succeeded")
    Err(_) => ()
  }
  let fk = match r4_read_document_file(p_keep) {
    Ok(f) => f
    Err(e) => fail("original file lost after failed atomic write: " + e)
  }
  if fk.text != "keep me" {
    fail("failed atomic write corrupted original: " + fk.text)
  }
  r4_doc_test_cleanup(all)
}

///|
test "r4.2 runtime document open/save targets active editor and preserves focus" {
  let p_open = "_build/r4_test_doc_runtime_open.txt"
  let p_save = "_build/r4_test_doc_runtime_save.txt"
  let p_none = "_build/r4_test_doc_runtime_none.txt"
  let p_crlf = "_build/r4_test_doc_runtime_crlf.txt"
  let p_enc_out = "_build/r4_test_doc_runtime_enc_out.txt"
  let p_empty = "_build/r4_test_doc_runtime_empty.txt"
  let p_bad = "_build/r4_test_doc_runtime_bad.txt"
  let all = [p_open, p_save, p_none, p_crlf, p_enc_out, p_empty, p_bad]
  r4_doc_test_cleanup(all)
  let opened_text = "Opened file\n第二行 😀\n"
  match r4_write_document_file(p_open, opened_text, false, false) {
    Ok(_) => ()
    Err(e) => fail("fixture write failed: " + e)
  }
  let rt = match
    R4WorksheetRuntime::create_isolated(
      false, "Cairn R4.2 doc test", 640.0, 520.0, true, 30, 400,
    ) {
    Err(e) => fail("runtime create failed: " + e)
    Ok(r) => r
  }
  defer rt.close()
  rt.set_suppress_dialogs(true)
  // Save with no active/focused editor is refused and writes no file.
  rt.test_set_save_path(Some(p_none))
  ignore(rt.test_send_key_mods(83, true, false, false, 1_000L))
  if !rt.status().contains("save failed") {
    fail("save without active document did not fail: " + rt.status())
  }
  match r4_read_document_file(p_none) {
    Ok(_) => fail("save without active document created a file")
    Err(_) => ()
  }
  // Focus a non-first editor and open a file through the real Ctrl+O path.
  rt.focus_editor_block(19)
  ignore(rt.reveal_block(19))
  rt.test_set_open_path(Some(p_open))
  ignore(rt.test_send_key_mods(79, true, false, false, 2_000L))
  if !rt.status().contains("opened") {
    fail("open status wrong: " + rt.status())
  }
  if rt.active_editor_index() != Some(19) {
    fail("open did not target active editor 19: \{rt.active_editor_index()}")
  }
  if rt.document_path() != p_open || rt.document_dirty() {
    fail("open did not set path/dirty state")
  }
  if rt.focused_editor_text() != opened_text {
    fail("opened text mismatch: '\{rt.focused_editor_text()}'")
  }
  if rt.editor_text_block(0) != "" || rt.editor_text_block(8) != "" {
    fail("open leaked into a different editor block")
  }
  if !rt.diagnostics_line().contains("focus=editor19") {
    fail("open did not preserve editor focus: " + rt.diagnostics_line())
  }
  // Edit through real char input: dirty flag and version must advance.
  ignore(rt.test_send_key(35, true, 3_000L)) // End
  ignore(rt.test_send_char(88, 3_100L)) // 'X'
  let modified = rt.focused_editor_text()
  if modified == opened_text || !rt.document_dirty() {
    fail("edit did not mark the document dirty")
  }
  let version_after_edit = rt.document_version()
  // Dirty open with confirm=false keeps the edits and reports cancellation.
  rt.test_set_confirm_discard(false)
  rt.test_set_open_path(Some(p_open))
  ignore(rt.test_send_key_mods(79, true, false, false, 4_000L))
  if rt.focused_editor_text() != modified || !rt.document_dirty() {
    fail("cancelled open lost unsaved edits")
  }
  if !rt.status().contains("cancelled") {
    fail("cancelled open status wrong: " + rt.status())
  }
  // Failed open never overwrites the dirty document.
  rt.test_set_confirm_discard(true)
  if !r4_test_write_raw_file(p_bad, b"\xff\xfe") {
    fail("bad fixture write failed")
  }
  rt.test_set_open_path(Some(p_bad))
  ignore(rt.test_send_key_mods(79, true, false, false, 5_000L))
  if !rt.status().contains("open failed") {
    fail("bad open status wrong: " + rt.status())
  }
  if rt.focused_editor_text() != modified || !rt.document_dirty() {
    fail("failed open modified the current document")
  }
  // Save the edited document to a new path.
  rt.test_set_save_path(Some(p_save))
  ignore(rt.test_send_key_mods(83, true, false, false, 6_000L))
  if !rt.status().contains("saved") {
    fail("save status wrong: " + rt.status())
  }
  if rt.document_path() != p_save || rt.document_dirty() {
    fail("save did not update path/dirty state")
  }
  if rt.document_version() <= version_after_edit {
    fail("save did not advance document version")
  }
  if !rt.diagnostics_line().contains("focus=editor19") {
    fail("save did not restore editor focus")
  }
  let saved = match r4_read_document_file(p_save) {
    Ok(f) => f
    Err(e) => fail("saved file unreadable: " + e)
  }
  if saved.text != modified {
    fail("saved file content mismatch")
  }
  // Open a CRLF+BOM file and save it back: encoding must be preserved.
  match r4_write_document_file(p_crlf, "crlf1\ncrlf2\n", true, true) {
    Ok(_) => ()
    Err(e) => fail("crlf fixture failed: " + e)
  }
  rt.test_set_open_path(Some(p_crlf))
  ignore(rt.test_send_key_mods(79, true, false, false, 7_000L))
  if rt.focused_editor_text() != "crlf1\ncrlf2\n" {
    fail("crlf document was not normalized on open: '\{rt.focused_editor_text()}'")
  }
  rt.test_set_save_path(Some(p_enc_out))
  ignore(rt.test_send_key_mods(83, true, false, false, 8_000L))
  let enc = match r4_read_document_file(p_enc_out) {
    Ok(f) => f
    Err(e) => fail("encoding output unreadable: " + e)
  }
  if enc.text != "crlf1\ncrlf2\n" || !enc.has_bom || !enc.crlf {
    fail("save did not preserve BOM/CRLF: bom=\{enc.has_bom} crlf=\{enc.crlf}")
  }
  // Suppressed open dialog with no supplied path reports the request instead of
  // loading anything; the current document stays untouched.
  rt.test_set_open_path(None)
  ignore(rt.test_send_key_mods(79, true, false, false, 9_000L))
  if !rt.status().contains("open dialog requested") {
    fail("suppressed open status wrong: " + rt.status())
  }
  if rt.document_path() != p_enc_out {
    fail("suppressed open dialog changed the active path")
  }
  // Saving an explicitly emptied document writes a zero-byte file.
  ignore(rt.set_editor_text_block(19, ""))
  rt.test_set_save_path(Some(p_empty))
  ignore(rt.test_send_key_mods(83, true, false, false, 10_000L))
  let fe = match r4_read_document_file(p_empty) {
    Ok(f) => f
    Err(e) => fail("empty saved file unreadable: " + e)
  }
  if fe.text != "" {
    fail("empty document save wrote content")
  }
  r4_doc_test_cleanup(all)
}
