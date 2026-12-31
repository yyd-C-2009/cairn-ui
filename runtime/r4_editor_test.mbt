// R4.4 editor + DirectWrite hit tester + clipboard + IME host tests.

///|
test "r4 editor directwrite hit test, clipboard, undo/redo and export count" {
  let engine = match @directwrite.TextEngine::new() {
    Err(e) => fail("text engine create failed: " + e)
    Ok(e) => e
  }
  let mock = @system_services.MockSystemProvider::new()
  let clip = R4ClipboardAdapter::new(mock)
  let clip_iface : &@c.Clipboard = clip
  let session = match
    R4EditorSession::new("e\u{301}x\nsecond", engine, clip_iface, 16.0, 120.0, 300.0, 96) {
    Err(e) => fail("session create failed: " + e)
    Ok(s) => s
  }
  defer session.dispose()
  // Text input edits in place without exporting full text.
  let out = session.text_input("Z", 100L)
  if !out.changed || out.error is Some(_) {
    fail("text input failed")
  }
  if session.full_export_count() != 0 {
    fail("text input exported full text")
  }
  // Undo / redo through Ctrl+Z / Ctrl+Y.
  ignore(session.key(90, true, false, 200L))
  ignore(session.key(89, true, false, 300L))
  // Pointer hit test through DirectWrite shapes grapheme prefixes and snaps to
  // grapheme boundaries: clicking in the middle of e+combining must not place
  // the caret at UTF-16 offset 1.
  ignore(session.key(36, true, false, 400L))
  let w_e = match engine.try_measure("e", 16.0, 0.0) {
    Ok(m) => m.width
    Err(_) => 8.0
  }
  session.pointer_down(w_e * 0.5, 6.0)
  if session.caret() == 1 {
    fail("hit test split a grapheme cluster at offset 1")
  }
  // Clipboard via Ctrl+A / Ctrl+C copy and Ctrl+V paste.
  ignore(session.key(65, true, false, 500L))
  ignore(session.key(67, true, false, 600L))
  if mock.clip_text.length() == 0 {
    fail("ctrl+c did not copy selection to clipboard")
  }
  let selected = session.selection_text()
  // The Windows clipboard uses CRLF line endings; the adapter converts LF
  // document text to CRLF on write and back to LF on read.
  let mut expected_win = ""
  let mut win_first = true
  for part in selected.split("\n") {
    if !win_first {
      expected_win = expected_win + "\r\n"
    }
    win_first = false
    expected_win = expected_win + part.to_string()
  }
  if mock.clip_text != expected_win {
    fail("clipboard text differs from selection: \{mock.clip_text}")
  }
  ignore(session.key(35, true, false, 700L))
  ignore(session.key(86, true, false, 800L))
  if session.full_export_count() != 0 {
    fail("editing path exported full text")
  }
  // Viewport / DPI changes invalidate line geometry cache.
  match session.set_viewport(420.0, 144, 200.0) {
    Ok(_) => ()
    Err(e) => fail("set viewport failed: " + e)
  }
  if session.geometry_invalidations() != 1 {
    fail("viewport/dpi change did not record invalidation")
  }
  session.pointer_down(w_e * 0.5, 6.0)
  let text = session.text()
  if session.full_export_count() != 1 {
    fail("explicit full text call was not counted")
  }
  if session.last_export_chars() <= 0 || session.last_export_nodes() <= 0 {
    fail("export stats not recorded")
  }
  if !text.has_prefix("Ze\u{301}x") {
    fail("unexpected edited text: " + text)
  }
  if session.line_count() < 2 {
    fail("line count shrank unexpectedly")
  }
  // IME Unicode paste path with non-ASCII clipboard content.
  ignore(session.key(65, true, false, 900L))
  ignore(session.key(67, true, false, 1000L))
  if mock.clip_text.length() == 0 {
    fail("second copy failed")
  }
}

///|
test "r4 editor ime host composition, dedupe, candidate px and lifecycle" {
  let before = @ime.ime_live_counters()
  let engine = match @directwrite.TextEngine::new() {
    Err(e) => fail("text engine create failed: " + e)
    Ok(e) => e
  }
  let mock = @system_services.MockSystemProvider::new()
  let clip = R4ClipboardAdapter::new(mock)
  let clip_iface : &@c.Clipboard = clip
  let session = match R4EditorSession::new("", engine, clip_iface, 16.0, 120.0, 320.0, 144) {
    Err(e) => fail("session create failed: " + e)
    Ok(s) => s
  }
  match session.open_ime_host("Cairn R4 IME editor", 320.0, 200.0, true) {
    Err(e) => fail("ime host open failed: " + e)
    Ok(_) => ()
  }
  let backend = session.ime_backend_name()
  if backend == "none" {
    fail("ime host reported no backend")
  }
  let cap = @ime.ime_environment_capability()
  let imm32_usable = cap.himc_supported()
  println("R4_EDITOR_IME_CAPABILITY " + cap.to_string())
  if !imm32_usable {
    println(
      "R4_EDITOR_IME_BLOCKED candidate placement reason=session_has_no_imm32_context probe=" +
      cap.to_string(),
    )
  }
  match session.ime_test_focus() {
    Ok(_) => ()
    Err(e) => fail("ime focus failed: " + e)
  }
  match session.ime_test_start() {
    Ok(_) => ()
    Err(e) => fail("ime start failed: " + e)
  }
  match session.ime_test_update("zhong", 5) {
    Ok(_) => ()
    Err(e) => fail("ime update failed: " + e)
  }
  if session.preedit() != "zhong" || !session.is_composing() {
    fail("preedit not applied to editor: '\{session.preedit()}'")
  }
  if imm32_usable {
    let cand_dip = match session.ime_candidate_dip() {
      Some(r) => r
      None => fail("candidate dip missing")
    }
    let cand_px = match session.ime_candidate_px() {
      Some(r) => r
      None => fail("candidate px missing")
    }
    let dpi = 144
    if (cand_px.x - @c.r3_dip_to_px(cand_dip.x, dpi)).abs() > 0.001 ||
      (cand_px.y - @c.r3_dip_to_px(cand_dip.y, dpi)).abs() > 0.001 ||
      (cand_px.w - @c.r3_dip_to_px(cand_dip.w, dpi)).abs() > 0.001 ||
      (cand_px.h - @c.r3_dip_to_px(cand_dip.h, dpi)).abs() > 0.001 {
      fail(
        "candidate px is not a single DIP->px conversion: dip=(\{cand_dip.x},\{cand_dip.y},\{cand_dip.w},\{cand_dip.h}) px=(\{cand_px.x},\{cand_px.y},\{cand_px.w},\{cand_px.h})",
      )
    }
  }
  match session.ime_test_commit("中") {
    Ok(_) => ()
    Err(e) => fail("ime commit failed: " + e)
  }
  if session.is_composing() || session.preedit() != "" {
    fail("commit did not clear composition")
  }
  if session.utf16_len() != 1 {
    fail("first commit not inserted: len=\{session.utf16_len()}")
  }
  if session.full_export_count() != 0 {
    fail("ime path exported full text")
  }
  // Duplicate provider commit is suppressed by the host dedupe; editor text
  // must not gain a second copy.
  match session.ime_test_commit("中") {
    Ok(_) => ()
    Err(e) => fail("duplicate ime commit failed: " + e)
  }
  if session.utf16_len() != 1 {
    fail("duplicate commit inserted extra text: len=\{session.utf16_len()}")
  }
  match session.ime_test_char(0x4E2D, false) {
    Ok(_) => ()
    Err(e) => fail("echo char failed: " + e)
  }
  if session.utf16_len() != 1 {
    fail("echo char after commit was inserted")
  }
  match session.ime_test_char(0x4E2D, true) {
    Ok(_) => ()
    Err(e) => fail("repeated char failed: " + e)
  }
  if session.utf16_len() != 2 {
    fail("repeated character was dropped: len=\{session.utf16_len()}")
  }
  // A second independent composition producing the same word must be kept
  // (space vs enter confirmation path).
  match session.ime_test_start() {
    Ok(_) => ()
    Err(e) => fail("second ime start failed: " + e)
  }
  match session.ime_test_update("zhong", 5) {
    Ok(_) => ()
    Err(e) => fail("second ime update failed: " + e)
  }
  match session.ime_test_commit("中") {
    Ok(_) => ()
    Err(e) => fail("second ime commit failed: " + e)
  }
  if session.utf16_len() != 3 {
    fail("repeated independent composition lost: len=\{session.utf16_len()}")
  }
  match session.ime_test_char(0x4E2D, false) {
    Ok(_) => ()
    Err(e) => fail("second echo char failed: " + e)
  }
  if session.utf16_len() != 3 {
    fail("second echo char was inserted")
  }
  // Cancel clears composition without editing.
  match session.ime_test_start() {
    Ok(_) => ()
    Err(e) => fail("cancel start failed: " + e)
  }
  match session.ime_test_update("ni", 2) {
    Ok(_) => ()
    Err(e) => fail("cancel update failed: " + e)
  }
  match session.ime_test_cancel() {
    Ok(_) => ()
    Err(e) => fail("cancel failed: " + e)
  }
  if session.is_composing() || session.utf16_len() != 3 {
    fail("cancel did not clear composition")
  }
  // Blur while composing cancels composition.
  match session.ime_test_start() {
    Ok(_) => ()
    Err(e) => fail("blur start failed: " + e)
  }
  match session.ime_test_update("hao", 3) {
    Ok(_) => ()
    Err(e) => fail("blur update failed: " + e)
  }
  match session.ime_test_blur() {
    Ok(_) => ()
    Err(e) => fail("blur failed: " + e)
  }
  if session.is_composing() || session.utf16_len() != 3 {
    fail("blur did not cancel composition")
  }
  match session.ime_test_focus() {
    Ok(_) => ()
    Err(e) => fail("refocus after blur failed: " + e)
  }
  match session.ime_test_start() {
    Ok(_) => ()
    Err(e) => fail("char start failed: " + e)
  }
  match session.ime_test_update("hao", 3) {
    Ok(_) => ()
    Err(e) => fail("char update failed: " + e)
  }
  match session.ime_test_commit("好") {
    Ok(_) => ()
    Err(e) => fail("char commit failed: " + e)
  }
  if session.utf16_len() != 4 {
    fail("third commit missing: len=\{session.utf16_len()}")
  }
  // DPI change updates candidate conversion.
  match session.ime_test_dpi_change(192) {
    Ok(_) => ()
    Err(e) => fail("dpi change failed: " + e)
  }
  if imm32_usable {
    let cand_px2 = match session.ime_candidate_px() {
      Some(r) => r
      None => fail("candidate px missing after dpi change")
    }
    let cand_dip2 = match session.ime_candidate_dip() {
      Some(r) => r
      None => fail("candidate dip missing after dpi change")
    }
    if (cand_px2.y - @c.r3_dip_to_px(cand_dip2.y, 192)).abs() > 0.001 {
      fail("candidate px not updated for new dpi")
    }
    if session.ime_candidate_updates() < 5 {
      fail("candidate was not followed on each pump: \{session.ime_candidate_updates()}")
    }
  }
  session.close_ime_host()
  let after = @ime.ime_live_counters()
  if after.to_string() != before.to_string() {
    fail(
      "IME resources leaked after close: before=\{before.to_string()} after=\{after.to_string()}",
    )
  }
  let text = session.text()
  if session.full_export_count() != 1 {
    fail("ime path exported text unexpectedly")
  }
  if !text.has_prefix("中中中好") {
    fail("ime committed text mismatch: " + text)
  }
}
///|
fn r4_dw_layout_width(
  engine : @directwrite.TextEngine,
  text : String,
  font_size : Double,
  max_width : Double,
) -> Double raise {
  let layout = R4DwriteLayoutEngine::new(engine)
  defer layout.close()
  let lref : &@c.TextLayoutEngine = layout
  match lref.layout_metrics(text, font_size, max_width) {
    Ok(m) => m.width_including_trailing
    Err(e) => fail("layout metrics failed: " + e)
  }
}

///|
test "r4 editor layout whitespace caret hit test and dpi consistency" {
  let engine = match @directwrite.TextEngine::new() {
    Err(e) => fail("text engine create failed: " + e)
    Ok(e) => e
  }
  let mock = @system_services.MockSystemProvider::new()
  let clip = R4ClipboardAdapter::new(mock)
  let clip_iface : &@c.Clipboard = clip
  let cases = [
    "", " ", "     ", "a ", "a    ", "    a", "a    b", "a\tb",
    "中文  English", "中文    ", "😀  abc", "e\u{301}  a",
  ]
  let session = match R4EditorSession::new("", engine, clip_iface, 15.0, 120.0, 900.0, 96) {
    Err(e) => fail("session create failed: " + e)
    Ok(s) => s
  }
  defer session.dispose()
  for text in cases {
    // Replace content: Ctrl+A then Backspace for empty, or type the case.
    ignore(session.key(65, true, false, 0L))
    ignore(session.key(8, false, false, 0L))
    if text.length() > 0 {
      ignore(session.text_input(text, 0L))
    }
    if session.text() != text {
      fail("set text mismatch for '\{text}': '\{session.text()}'")
    }
    ignore(session.key(36, false, false, 0L))
    let full_w = r4_dw_layout_width(engine, text, 15.0, 900.0)
    let mut prev_x = -1.0
    let mut steps = 0
    while steps < @c.r3_grapheme_boundaries(text).length() {
      let caret = session.caret()
      let rect = session.cursor_rect()
      if rect.h <= 0.0 {
        fail("empty caret height for '\{text}' at \{caret}")
      }
      if caret > 0 && text.length() > 0 {
        if rect.x < prev_x - 0.01 {
          fail(
            "caret x moved backwards for '\{text}' at \{caret}: \{rect.x} < \{prev_x}",
          )
        }
        if text == " " || text == "     " || text == "a    " ||
          text == "中文    " || text == "😀  abc" {
          if caret > 1 && rect.x <= prev_x + 0.01 {
            fail(
              "space caret did not advance for '\{text}' at \{caret}: \{rect.x} prev=\{prev_x}",
            )
          }
        }
      }
      prev_x = rect.x
      // position -> caret rect -> hit test must return the same logical offset.
      let hit_x = rect.x + 0.25
      let hit_y = rect.y + rect.h * 0.5
      session.pointer_down(hit_x, hit_y)
      let hit = session.caret()
      if hit != caret {
        fail(
          "hit test roundtrip failed for '\{text}' caret=\{caret} rect.x=\{rect.x} y=\{rect.y} h=\{rect.h} hit=\{hit}",
        )
      }
      ignore(session.key(39, false, false, 0L))
      steps = steps + 1
    }
    // End-of-line caret must include trailing whitespace in the layout width.
    let end_rect = session.cursor_rect()
    if (end_rect.x - full_w).abs() > 1.0 {
      fail(
        "end caret x=\{end_rect.x} differs from layout width including trailing whitespace=\{full_w} for '\{text}'",
      )
    }
  }
  // DPI changes (96/120/144/168/192) keep DIP caret geometry identical and
  // invalidate the geometry cache.
  ignore(session.key(65, true, false, 0L))
  ignore(session.key(8, false, false, 0L))
  ignore(session.text_input("a    b", 0L))
  ignore(session.key(36, false, false, 0L))
  for _ in 0..<3 {
    ignore(session.key(39, false, false, 0L))
  }
  let base_rect = session.cursor_rect()
  let base_inv = session.geometry_invalidations()
  for dpi in [120, 144, 168, 192, 96] {
    match session.set_viewport(900.0, dpi, 120.0) {
      Err(e) => fail("set viewport dpi failed: " + e)
      Ok(_) => ()
    }
    let rect = session.cursor_rect()
    if (rect.x - base_rect.x).abs() > 0.01 || (rect.y - base_rect.y).abs() > 0.01 ||
      (rect.h - base_rect.h).abs() > 0.01 {
      fail(
        "DPI \{dpi} changed DIP caret geometry: x=\{rect.x} y=\{rect.y} h=\{rect.h} base=\{base_rect.x}",
      )
    }
  }
  if session.geometry_invalidations() <= base_inv {
    fail("DPI/viewport changes did not invalidate geometry")
  }
  // Layout handles are cached and released on dispose.
  if session.cached_layout_count() <= 0 {
    fail("expected cached DirectWrite layouts for current lines")
  }
}
///|
test "r4 editor fixed-seed 1000 random text positioning roundtrip" {
  let engine = match @directwrite.TextEngine::new() {
    Err(e) => fail("text engine create failed: " + e)
    Ok(e) => e
  }
  let mock = @system_services.MockSystemProvider::new()
  let clip = R4ClipboardAdapter::new(mock)
  let clip_iface : &@c.Clipboard = clip
  let session = match R4EditorSession::new("a", engine, clip_iface, 15.0, 120.0, 900.0, 96) {
    Err(e) => fail("session create failed: " + e)
    Ok(s) => s
  }
  defer session.dispose()
  let alphabet = ["a", "b", " ", "中", "😀", "e\u{301}", "\t"]
  let dpis = [96, 120, 144, 168, 192]
  let mut state = 12345
  for case_idx in 0..<1000 {
    state = (state * 103 + 12345) % 1000003
    let len = 1 + (state / 7) % 10
    let sb = StringBuilder::new()
    for k in 0..<len {
      state = (state * 103 + 12345) % 1000003
      let pick = (state / 13) % alphabet.length()
      sb.write_string(alphabet[pick])
      let _ = k
    }
    let text = sb.to_string()
    if case_idx % 50 == 0 {
      let dpi = dpis[(case_idx / 50) % 5]
      match session.set_viewport(900.0, dpi, 120.0) {
        Err(e) => fail("random set viewport failed: " + e)
        Ok(_) => ()
      }
    }
    ignore(session.key(65, true, false, 0L))
    ignore(session.text_input(text, 0L))
    if session.text() != text {
      fail(
        "random case \{case_idx} set text mismatch expected_len=\{text.length()} actual_len=\{session.text().length()} expected='\{text}' actual='\{session.text()}'",
      )
    }
    ignore(session.key(36, false, false, 0L))
    let bounds = @c.r3_grapheme_boundaries(text)
    let target_idx = (state / 17) % bounds.length()
    for _ in 0..<target_idx {
      ignore(session.key(39, false, false, 0L))
    }
    let caret = session.caret()
    let rect = session.cursor_rect()
    if rect.h <= 0.0 {
      fail("random case \{case_idx} caret height non-positive for '\{text}'")
    }
    // Hit test at the caret's leading edge (+0.25 DIP) must return the same
    // logical position after grapheme snapping.
    session.pointer_down(rect.x + 0.25, rect.y + rect.h * 0.5)
    if session.caret() != caret {
      fail(
        "random case \{case_idx} hit roundtrip failed for '\{text}' caret=\{caret} hit=\{session.caret()} text_len=\{text.length()}",
      )
    }
    if target_idx == bounds.length() - 1 {
      let full_w = r4_dw_layout_width(engine, text, 15.0, 900.0)
      if (rect.x - full_w).abs() > 1.0 {
        fail(
          "random case \{case_idx} end caret x=\{rect.x} vs layout width=\{full_w} text='\{text}'",
        )
      }
    }
  }
}
///|
test "r4 editor replace_range moves caret and undo restores" {
  let engine = match @directwrite.TextEngine::new() {
    Err(e) => fail("text engine create failed: " + e)
    Ok(e) => e
  }
  let mock = @system_services.MockSystemProvider::new()
  let clip = R4ClipboardAdapter::new(mock)
  let clip_iface : &@c.Clipboard = clip
  let session = match
    R4EditorSession::new("abcdef", engine, clip_iface, 16.0, 120.0, 320.0, 96) {
    Err(e) => fail("session create failed: " + e)
    Ok(s) => s
  }
  defer session.dispose()
  // Completion/help-style insertion at the caret updates Editor anchor/focus.
  let caret = match session.replace_range(6, 6, "()") {
    Ok(c) => c
    Err(e) => fail("replace_range at end failed: " + e)
  }
  if caret != 8 || session.caret() != 8 {
    fail("replace_range caret wrong: result=\{caret} editor=\{session.caret()}")
  }
  let sel = session.selection()
  if sel.start_utf16 != 8 || sel.end_utf16 != 8 {
    fail("replace_range left stale selection: \{sel.start_utf16}..\{sel.end_utf16}")
  }
  if session.text() != "abcdef()" {
    fail("replace_range text wrong: '\{session.text()}'")
  }
  // Ctrl+Z restores text and clamps the caret to the restored document end.
  ignore(session.key(90, true, false, 100L))
  if session.text() != "abcdef" || session.caret() != 6 {
    fail(
      "undo after replace_range wrong: text='\{session.text()}' caret=\{session.caret()}",
    )
  }
  // Mid-line replacement places the caret at the end of inserted text.
  let mid_caret = match session.replace_range(2, 4, "XYZ") {
    Ok(c) => c
    Err(e) => fail("replace_range in middle failed: " + e)
  }
  if mid_caret != 5 || session.caret() != 5 {
    fail("middle replace_range caret wrong: result=\{mid_caret} editor=\{session.caret()}")
  }
  if session.text() != "abXYZef" {
    fail("middle replace_range text wrong: '\{session.text()}'")
  }
  ignore(session.key(90, true, false, 200L))
  if session.text() != "abcdef" {
    fail("undo after middle replace_range wrong: '\{session.text()}'")
  }
}
