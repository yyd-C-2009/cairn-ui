// R4.5 mixed worksheet: blocks share virtualization, DisplayList and the real
// WARP window/present/tracing path.

///|
fn r4_ws_snapshot(ws : R4Worksheet, engine : @directwrite.TextEngine, seq : Int64) -> @c.FrameSnapshot raise {
  let measure : &@c.Measure = engine
  match ws.layout_pass() {
    Err(e) => fail("layout pass failed: " + e)
    Ok(_) => ()
  }
  match ws.build_snapshot(seq, 1.0, measure, 1_000L) {
    Err(e) => fail("build snapshot failed: " + e)
    Ok(s) => s
  }
}

///|
fn r4_ws_px(rt : R4WorksheetRuntime, dip : Double) -> Int32 {
  (dip * rt.scale() + 0.5).to_int()
}

///|
test "r4 worksheet production wiring routes real Win32 input and controls" {
  let rt = match
    R4WorksheetRuntime::create(
      false,
      "Cairn R4 wiring test",
      640.0,
      520.0,
      true,
      120,
      1000,
    ) {
    Err(e) => fail("worksheet runtime create failed: " + e)
    Ok(r) => r
  }
  defer rt.close()
  rt.set_suppress_dialogs(true)
  let now0 = @tracing.qpc_now_us()
  // Click inside the editor block after revealing it: real WM_LBUTTONDOWN/UP.
  match rt.reveal_editor_block(8) {
    Ok(_) => ()
    Err(e) => fail("reveal failed: " + e)
  }
  match rt.set_editor_text_block(8, "abcdef") {
    Ok(_) => ()
    Err(e) => fail("set editor text failed: " + e)
  }
  let ex = r4_ws_px(rt, 30.0)
  let ey = r4_ws_px(rt, 50.0)
  match rt.test_send_pointer_down(ex, ey, now0) {
    Ok(_) => ()
    Err(e) => fail("pointer down failed: " + e)
  }
  match rt.test_send_pointer_up(ex, ey, now0) {
    Ok(_) => ()
    Err(e) => fail("pointer up failed: " + e)
  }
  if !rt.diagnostics_line().contains("focus=editor8") {
    fail("click did not focus editor block 8: " + rt.diagnostics_line())
  }
  // Keyboard message chain: Home, chars (ASCII/CJK/surrogate pair), Backspace.
  match rt.test_send_key(36, true, now0 + 1L) {
    Ok(_) => ()
    Err(e) => fail("home key failed: " + e)
  }
  match rt.test_send_char(0x41, now0 + 2L) {
    Ok(_) => ()
    Err(e) => fail("char A failed: " + e)
  }
  match rt.test_send_char(0x4E2D, now0 + 3L) {
    Ok(_) => ()
    Err(e) => fail("char CJK failed: " + e)
  }
  match rt.test_send_char(0xD83D, now0 + 4L) {
    Ok(_) => ()
    Err(e) => fail("high surrogate failed: " + e)
  }
  match rt.test_send_char(0xDE00, now0 + 5L) {
    Ok(_) => ()
    Err(e) => fail("low surrogate failed: " + e)
  }
  if rt.focused_editor_text() != "A中😀abcdef" {
    fail("real char routing mismatch: " + rt.focused_editor_text())
  }
  match rt.test_send_key(8, true, now0 + 6L) {
    Ok(_) => ()
    Err(e) => fail("backspace failed: " + e)
  }
  if rt.focused_editor_text() != "A中abcdef" {
    fail("backspace did not delete emoji pair: " + rt.focused_editor_text())
  }
  // Ctrl+A / Ctrl+C / Ctrl+V / Ctrl+Z / Ctrl+Y through real key messages with
  // modifier state carried by the window input message.
  match rt.test_send_key_mods(65, true, false, false, now0 + 7L) {
    Ok(_) => ()
    Err(e) => fail("ctrl+a failed: " + e)
  }
  let sel = rt.focused_editor_selection()
  if sel.start_utf16 != 0 || sel.end_utf16 != 8 {
    fail(
      "ctrl+a selection wrong: \{sel.start_utf16}..\{sel.end_utf16}",
    )
  }
  match rt.test_send_key_mods(67, true, false, false, now0 + 8L) {
    Ok(_) => ()
    Err(e) => fail("ctrl+c failed: " + e)
  }
  // Collapse the selection to the line end before pasting so insertion is
  // observable (pasting over the identical selection keeps the same bytes).
  match rt.test_send_key(35, true, now0 + 9L) {
    Ok(_) => ()
    Err(e) => fail("end key failed: " + e)
  }
  match rt.test_send_key_mods(86, true, false, false, now0 + 9L) {
    Ok(_) => ()
    Err(e) => fail("ctrl+v failed: " + e)
  }
  if rt.focused_editor_text() != "A中abcdefA中abcdef" {
    fail("paste failed: " + rt.focused_editor_text())
  }
  match rt.test_send_key_mods(90, true, false, false, now0 + 10L) {
    Ok(_) => ()
    Err(e) => fail("ctrl+z failed: " + e)
  }
  if rt.focused_editor_text() != "A中abcdef" {
    fail("undo failed: " + rt.focused_editor_text())
  }
  match rt.test_send_key_mods(89, true, false, false, now0 + 11L) {
    Ok(_) => ()
    Err(e) => fail("ctrl+y failed: " + e)
  }
  if rt.focused_editor_text() != "A中abcdefA中abcdef" {
    fail("redo failed: " + rt.focused_editor_text())
  }
  // Pointer drag selection through WM_MOUSEMOVE while captured.
  match rt.set_editor_text_block(8, "selectable text line") {
    Ok(_) => ()
    Err(e) => fail("reset editor text failed: " + e)
  }
  let x0 = r4_ws_px(rt, 23.0)
  let x1 = r4_ws_px(rt, 95.0)
  match rt.test_send_pointer_down(x0, ey, now0 + 12L) {
    Ok(_) => ()
    Err(e) => fail("drag down failed: " + e)
  }
  match rt.test_send_pointer_move(x1, ey, now0 + 13L) {
    Ok(_) => ()
    Err(e) => fail("drag move failed: " + e)
  }
  match rt.test_send_pointer_up(x1, ey, now0 + 14L) {
    Ok(_) => ()
    Err(e) => fail("drag up failed: " + e)
  }
  if rt.focused_editor_selection().is_empty() {
    fail("mouse drag did not select text")
  }
  // Multiple editor blocks keep independent state.
  if rt.set_editor_text_block(18, "block eighteen") is Err(e) {
    fail("set block 18 failed: " + e)
  }
  rt.focus_editor_block(18)
  match rt.test_send_char(0x58, now0 + 15L) {
    Ok(_) => ()
    Err(e) => fail("block18 char failed: " + e)
  }
  if rt.editor_text_block(8) != "selectable text line" {
    fail("editing block 18 changed block 8: " + rt.editor_text_block(8))
  }
  if !rt.editor_text_block(18).contains("X") {
    fail("block 18 edit missing: " + rt.editor_text_block(18))
  }
  // Wheel default scrolls page even over a chart; Ctrl+wheel over chart zooms.
  match rt.reveal_editor_block(7) {
    Ok(_) => ()
    Err(e) => fail("reveal chart failed: " + e)
  }
  let before_scroll = rt.scroll_offset()
  let cx = r4_ws_px(rt, 120.0)
  let cy = r4_ws_px(rt, 90.0)
  match rt.test_send_wheel(-120, cx, cy, false, now0 + 16L) {
    Ok(_) => ()
    Err(e) => fail("page wheel failed: " + e)
  }
  if rt.last_wheel_target() != "page" || rt.scroll_offset() <= before_scroll {
    fail(
      "wheel over chart did not scroll page: target=\{rt.last_wheel_target()} offset=\{rt.scroll_offset()}",
    )
  }
  let offset_before_zoom = rt.scroll_offset()
  let zoom_before = rt.info().zoom
  match rt.test_send_wheel(120, cx, cy, true, now0 + 17L) {
    Ok(_) => ()
    Err(e) => fail("chart ctrl wheel failed: " + e)
  }
  if rt.last_wheel_target() != "chart" ||
    rt.info().zoom == zoom_before ||
    (rt.scroll_offset() - offset_before_zoom).abs() > 0.001 {
    fail(
      "ctrl+wheel chart consumption wrong: target=\{rt.last_wheel_target()} zoom=\{rt.info().zoom} scroll=\{rt.scroll_offset()}",
    )
  }
  // Toolbar controls are real clickable entries.
  let was_dark = rt.is_dark()
  ignore(rt.test_send_pointer_down(r4_ws_px(rt, 20.0), r4_ws_px(rt, 15.0), now0 + 18L))
  ignore(rt.test_send_pointer_up(r4_ws_px(rt, 20.0), r4_ws_px(rt, 15.0), now0 + 18L))
  if rt.is_dark() == was_dark {
    fail("theme toolbar button did not toggle theme")
  }
  let checked0 = rt.toolbar_checked()
  ignore(rt.test_send_pointer_down(r4_ws_px(rt, 110.0), r4_ws_px(rt, 15.0), now0 + 19L))
  ignore(rt.test_send_pointer_up(r4_ws_px(rt, 110.0), r4_ws_px(rt, 15.0), now0 + 19L))
  if rt.toolbar_checked() == checked0 {
    fail("checkbox toolbar control did not toggle")
  }
  let slider0 = rt.toolbar_slider()
  ignore(rt.test_send_pointer_down(r4_ws_px(rt, 310.0), r4_ws_px(rt, 15.0), now0 + 20L))
  ignore(rt.test_send_pointer_up(r4_ws_px(rt, 310.0), r4_ws_px(rt, 15.0), now0 + 20L))
  if (rt.toolbar_slider() - slider0).abs() < 0.01 {
    fail("slider toolbar control did not change value")
  }
  ignore(rt.test_send_pointer_down(r4_ws_px(rt, 410.0), r4_ws_px(rt, 15.0), now0 + 21L))
  ignore(rt.test_send_pointer_up(r4_ws_px(rt, 410.0), r4_ws_px(rt, 15.0), now0 + 21L))
  if !rt.status().contains("open dialog requested") {
    fail("Open button did not request dialog: " + rt.status())
  }
  ignore(rt.test_send_pointer_down(r4_ws_px(rt, 480.0), r4_ws_px(rt, 15.0), now0 + 22L))
  ignore(rt.test_send_pointer_up(r4_ws_px(rt, 480.0), r4_ws_px(rt, 15.0), now0 + 22L))
  if !rt.status().contains("save dialog requested") {
    fail("Save button did not request dialog: " + rt.status())
  }
  // UIA action nodes describe the default worksheet controls and invoking a
  // named node changes real worksheet state.
  let dark_before_uia = rt.is_dark()
  match rt.uia_invoke_by_name("Theme") {
    Ok(actions) =>
      if actions.length() != 1 || actions[0] != 1 {
        fail("uia Theme action mismatch: \{actions}")
      }
    Err(e) => fail("uia invoke Theme failed: " + e)
  }
  if rt.is_dark() == dark_before_uia || rt.uia_action_count() < 1 {
    fail("uia Theme action did not toggle worksheet state")
  }
  match rt.uia_invoke_by_name("NoSuchControl") {
    Err(_) => ()
    Ok(_) => fail("uia invoke unknown control unexpectedly succeeded")
  }
  // Capture lost cancels drag state safely.
  ignore(rt.test_send_pointer_down(ex, ey, now0 + 23L))
  ignore(rt.test_send_capture_lost(now0 + 24L))
  ignore(rt.test_send_pointer_move(x1, ey, now0 + 25L))
  // IME composition through the attached native host (window-subclass path).
  rt.focus_editor_block(8)
  ignore(rt.set_editor_text_block(8, ""))
  let backend = rt.ime_backend_name()
  if backend == "none" {
    fail("attached IME host reported no backend: " + rt.ime_error())
  }
  let cap_ok = @ime.ime_environment_capability().himc_supported()
  if cap_ok {
    match rt.test_ime_start(now0 + 30L) {
      Ok(_) => ()
      Err(e) => fail("ime start failed: " + e)
    }
    match rt.test_ime_update("zhong", 5, now0 + 31L) {
      Ok(_) => ()
      Err(e) => fail("ime update failed: " + e)
    }
    if rt.focused_editor_preedit() != "zhong" {
      fail("preedit not routed to editor: '\{rt.focused_editor_preedit()}'")
    }
    let dline = rt.diagnostics_line()
    if !dline.contains("composing=true") || dline.contains("zhong") {
      fail("diagnostics composing/content leak wrong: " + dline)
    }
    if rt.last_candidate_dip() is None {
      fail("candidate missing during composition")
    }
    let cand_before = rt.last_candidate_dip()
    // Scroll the page: candidate follows the editor block's new position.
    ignore(rt.jump_to_offset(rt.scroll_offset() + 20.0))
    ignore(rt.render_frame(now0 + 32L, 0))
    let cand_after = rt.last_candidate_dip()
    if cand_before is Some(a) && cand_after is Some(b) &&
      (a.y - b.y).abs() < 0.5 && (a.x - b.x).abs() < 0.5 {
      fail("candidate did not follow page scroll")
    }
    match rt.test_ime_commit("中", now0 + 33L) {
      Ok(_) => ()
      Err(e) => fail("ime commit failed: " + e)
    }
    if rt.focused_editor_text() != "中" {
      fail("ime commit text wrong: " + rt.focused_editor_text())
    }
    // Duplicate commit for the same composition is suppressed.
    match rt.test_ime_commit("中", now0 + 34L) {
      Ok(_) => ()
      Err(e) => fail("ime duplicate commit failed: " + e)
    }
    if rt.focused_editor_text() != "中" {
      fail("duplicate ime commit inserted text: " + rt.focused_editor_text())
    }
    // WM_CHAR / WM_IME_CHAR echo of the committed text is suppressed once.
    ignore(rt.test_send_char(0x4E2D, now0 + 34L))
    if rt.focused_editor_text() != "中" {
      fail("wm_char echo duplicated commit: " + rt.focused_editor_text())
    }
    ignore(rt.test_send_ime_char(0x4E2D, now0 + 34L))
    if rt.focused_editor_text() != "中" {
      fail("wm_ime_char echo duplicated commit: " + rt.focused_editor_text())
    }
    // Cancel clears composition without editing.
    ignore(rt.test_ime_start(now0 + 35L))
    ignore(rt.test_ime_update("ni", 2, now0 + 36L))
    ignore(rt.test_ime_cancel(now0 + 37L))
    if rt.focused_editor_preedit() != "" || rt.focused_editor_text() != "中" {
      fail("ime cancel state wrong")
    }
  } else {
    println("R4_IME_BLOCKED attached composition capability unavailable")
  }
  // Diagnostics line never prints raw text or clipboard content.
  let final_diag = rt.diagnostics_line()
  if final_diag.contains("selectable") || final_diag.contains("中") {
    fail("diagnostics leaked user content: " + final_diag)
  }
}

///|
test "r4 worksheet mixed blocks build valid snapshots and change with input" {
  let engine = match @directwrite.TextEngine::new() {
    Err(e) => fail("engine failed: " + e)
    Ok(e) => e
  }
  let measure : &@c.Measure = engine
  let ws = match R4Worksheet::new(engine, 640.0, 480.0, 60, 2000) {
    Err(e) => fail("worksheet create failed: " + e)
    Ok(w) => w
  }
  defer ws.dispose()
  match ws.set_viewport(640.0, 480.0, 96) {
    Ok(_) => ()
    Err(e) => fail("set viewport failed: " + e)
  }
  let snap0 = r4_ws_snapshot(ws, engine, 1L)
  match @display_list.validate(snap0.commands) {
    Ok(_) => ()
    Err(_) => fail("worksheet snapshot display list invalid")
  }
  let info0 = ws.info()
  if info0.blocks != 60 || info0.visible_blocks <= 0 || info0.command_count <= 0 {
    fail(
      "worksheet info wrong: blocks=\{info0.blocks} visible=\{info0.visible_blocks} cmds=\{info0.command_count}",
    )
  }
  let sig0 = info0.signature
  // Scrolling changes visible content and the generated command signature.
  match ws.wheel(-2.0, 2_000L) {
    Ok(_) => ()
    Err(e) => fail("wheel failed: " + e)
  }
  let snap1 = r4_ws_snapshot(ws, engine, 2L)
  let sig1 = ws.last_signature()
  if sig1 == sig0 || snap1.seq != 2L {
    fail("scroll did not change worksheet content signature")
  }
  // Theme switch changes colors and signature.
  ws.toggle_theme()
  let snap2 = r4_ws_snapshot(ws, engine, 3L)
  let sig2 = ws.last_signature()
  if !ws.is_dark() || sig2 == sig1 || snap2.commands.items.is_empty() {
    fail("theme switch did not change worksheet")
  }
  // Chart zoom changes content and signature.
  match ws.zoom_chart(1.5) {
    Ok(_) => ()
    Err(e) => fail("zoom failed: " + e)
  }
  let _snap3 = r4_ws_snapshot(ws, engine, 4L)
  let sig3 = ws.last_signature()
  if sig3 == sig2 || ws.info().zoom == 1.0 {
    fail("chart zoom did not change worksheet")
  }
  // Editor focus (Tab) and text input update the editor block content.
  match ws.jump_to_offset(560.0) {
    Ok(_) => ()
    Err(e) => fail("jump to editor block failed: " + e)
  }
  ws.key_event(9, false, false, 5_000L)
  ws.text_input("Q", 5_100L)
  let _snap4 = r4_ws_snapshot(ws, engine, 5L)
  let sig4 = ws.last_signature()
  if sig4 == sig3 || ws.content_updates() < 2 {
    fail("editor input did not change worksheet")
  }
  // Resize relayouts and yields a valid snapshot at the new size.
  match ws.set_viewport(800.0, 600.0, 144) {
    Ok(_) => ()
    Err(e) => fail("worksheet resize failed: " + e)
  }
  let _snap5 = r4_ws_snapshot(ws, engine, 6L)
  if ws.info().visible_blocks <= 0 {
    fail("no visible blocks after resize")
  }
  let _ = measure
}

///|
test "r4 worksheet runtime scrolls, presents and traces real frames" {
  let rt = match
    R4WorksheetRuntime::create(
      false,
      "Cairn R4 worksheet test",
      720.0,
      520.0,
      true,
      80,
      4000,
    ) {
    Err(e) => fail("worksheet runtime create failed: " + e)
    Ok(r) => r
  }
  defer rt.close()
  let mut frame = 0
  let sigs : Array[Int64] = []
  for i in 0..<6 {
    let now = @task_queue.monotonic_time_us()
    match rt.inject_wheel(-0.5, now) {
      Ok(_) => ()
      Err(e) => fail("inject wheel failed: " + e)
    }
    match rt.render_frame(now, 1) {
      Err(e) => fail("render frame failed: " + e)
      Ok(rendered) => if rendered {
        frame = frame + 1
        sigs.push(rt.last_signature())
      }
    }
    let _ = i
  }
  if frame != 6 || rt.frames_rendered() != 6 {
    fail("worksheet frames wrong: \{frame} / \{rt.frames_rendered()}")
  }
  let mut distinct = 0
  let mut prev = 0L
  for s in sigs {
    if s != prev {
      distinct = distinct + 1
      prev = s
    }
  }
  if distinct < 2 {
    fail("worksheet content signature never changed while scrolling")
  }
  rt.toggle_theme()
  let now = @task_queue.monotonic_time_us()
  match rt.render_frame(now, 1) {
    Ok(true) => ()
    Err(e) => fail("theme render failed: " + e)
    Ok(false) => fail("theme switch did not render")
  }
  match rt.zoom_chart(1.25) {
    Ok(_) => ()
    Err(e) => fail("worksheet zoom failed: " + e)
  }
  let now2 = @task_queue.monotonic_time_us()
  match rt.render_frame(now2, 1) {
    Ok(true) => ()
    Err(e) => fail("zoom render failed: " + e)
    Ok(false) => fail("zoom did not render")
  }
  let records = rt.trace_records()
  if records.length() != 8 {
    fail("trace record count wrong: \{records.length()}")
  }
  let mut all_presented = true
  let mut phase_input = 0L
  let mut phase_state = 0L
  let mut phase_layout = 0L
  let mut phase_draw = 0L
  for r in records {
    if !r.present_returned || r.submission_seq != r.frame_seq ||
      r.displayed_present_id != -1L || r.display_event_valid {
      all_presented = false
    }
    if r.queue_mode != "synchronous_not_applicable" {
      all_presented = false
    }
    phase_input = phase_input + r.phase_input_us
    phase_state = phase_state + r.phase_state_us
    phase_layout = phase_layout + r.phase_layout_us
    phase_draw = phase_draw + r.phase_draw_us
  }
  if !all_presented {
    fail("worksheet frame trace submission/display/queue separation wrong")
  }
  if phase_layout <= 0L || phase_draw <= 0L || phase_input + phase_state <= 0L {
    fail(
      "worksheet phase timings missing: input=\{phase_input} state=\{phase_state} layout=\{phase_layout} draw=\{phase_draw}",
    )
  }
  let line = rt.worksheet_info_line()
  if !line.contains("blocks=80") || !line.contains("theme=dark") || !line.contains("zoom=1.25") {
    fail("worksheet info line wrong: " + line)
  }
  let jsonl = rt.trace_jsonl()
  if !jsonl.contains("\"presented_seq\":") {
    fail("worksheet trace jsonl missing presented ids")
  }
}
