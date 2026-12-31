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
    R4WorksheetRuntime::create_isolated(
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
  if rt.clipboard_is_native() {
    fail("isolated runtime unexpectedly uses the native clipboard")
  }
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
  let d_focus = rt.diagnostics_line()
  if d_focus.contains("ime_tsf_tried=true") {
    fail(
      "attached IME host probed/activated TSF on the application UI thread: " +
      d_focus,
    )
  }
  if d_focus.contains("ime_error=present") {
    fail("idle editor focus reported IME error without composition: " + d_focus)
  }
  if !d_focus.contains("ime_stage=") || !d_focus.contains("ime_setcontext=") ||
    !d_focus.contains("ime_himc=") || !d_focus.contains("ime_cand_ok=") ||
    !d_focus.contains("ime_fallback=true") {
    fail("IME diagnostics fields missing: " + d_focus)
  }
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
    if !dline.contains("ime_stage=") || !dline.contains("ime_comp_ok=") {
      fail("composition diagnostics fields missing: " + dline)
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
  // Chart zoom changes content and signature (reveal the chart block first:
  // content-derived text heights push it below the first screen).
  ws.reveal_block(7)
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
  ws.reveal_block(8)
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
  if !rt.clipboard_is_native() {
    fail("production runtime is not wired to the native clipboard provider")
  }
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
///|
test "r4 gpu canvas upload draw and incremental composition run on shared render device" {
  let live_hosts0 = @canvas.canvas_native_live_hosts()
  let comp_dev0 = @compositor.gpu_live_device_count()
  let comp_tex0 = @compositor.gpu_live_texture_count()
  let rt = match
    R4WorksheetRuntime::create(
      false,
      "Cairn R4 gpu wiring test",
      640.0,
      520.0,
      true,
      40,
      800,
    ) {
    Err(e) => fail("worksheet runtime create failed: " + e)
    Ok(r) => r
  }
  defer rt.close()
  if !rt.clipboard_is_native() {
    fail("production GPU runtime is not wired to the native clipboard provider")
  }
  // Chart geometry is only emitted when its block is visible; reveal it so the
  // GPU canvas path actually receives the chart command stream.
  match rt.reveal_block(7) {
    Ok(_) => ()
    Err(e) => fail("reveal chart block failed: " + e)
  }
  let now = @tracing.qpc_now_us()
  match rt.step(now, 0) {
    Err(e) => fail("initial step failed: " + e)
    Ok(_) => ()
  }
  let dbg0 = rt.gpu_wiring_debug()
  let cm0 = match rt.gpu_canvas_metrics() {
    Some(m) => m
    None => fail("gpu canvas wiring unavailable: " + rt.gpu_wiring_error())
  }
  if !cm0.attached || cm0.error != "" || cm0.uploads < 1 || cm0.draw_calls < 1 ||
    cm0.vertices <= 0 {
    fail(
      "gpu canvas did not upload/draw on shared device: attached=\{cm0.attached} uploads=\{cm0.uploads} draws=\{cm0.draw_calls} verts=\{cm0.vertices} err=\{cm0.error}",
    )
  }
  // Actual GPU readback: the offscreen chart target must contain drawn pixels
  // that differ from the clear colour (real rasterization, not a planner stat).
  let rb = match rt.gpu_canvas_readback() {
    Ok(r) => r
    Err(e) => fail("gpu canvas readback failed: " + e)
  }
  let mut non_clear = 0
  let mut sy = 0
  while sy < rb.height {
    let mut sx = 0
    while sx < rb.width {
      match rb.pixel_argb(sx, sy) {
        Ok(px) => if px != 0xFF101418U { non_clear = non_clear + 1 }
        Err(e) => fail("gpu canvas pixel read failed: " + e)
      }
      sx = sx + 4
    }
    sy = sy + 4
  }
  if non_clear == 0 {
    fail("gpu canvas readback has no drawn pixels beyond clear colour")
  }
  let m0 = match rt.gpu_composition_metrics() {
    Some(m) => m
    None => fail("gpu composition wiring unavailable: " + rt.gpu_wiring_error())
  }
  if !m0.attached || m0.error != "" || m0.full_redraws < 1 || m0.width <= 0 ||
    m0.height <= 0 || m0.layers < 1 || m0.peak_live_textures != 2 {
    fail(
      "gpu composition initial frame invalid: attached=\{m0.attached} full=\{m0.full_redraws} size=\{m0.width}x\{m0.height} layers=\{m0.layers} peak=\{m0.peak_live_textures} err=\{m0.error}",
    )
  }
  match rt.verify_gpu_composition_parity() {
    Ok(true) => ()
    Ok(false) => fail("gpu composition parity mismatch on initial frame")
    Err(e) => fail("gpu composition parity error: " + e)
  }
  // Unchanged re-render must hit the GPU canvas upload cache (no re-upload).
  rt.mark_dirty()
  match rt.step(now + 1L, 0) {
    Err(e) => fail("repeat step failed: " + e)
    Ok(_) => ()
  }
  let cm1 = match rt.gpu_canvas_metrics() {
    Some(m) => m
    None => fail("gpu canvas metrics missing after repeat")
  }
  if cm1.uploads != cm0.uploads || cm1.cache_hits < cm0.cache_hits + 1 {
    fail(
      "gpu canvas upload cache miss on unchanged content: uploads=\{cm1.uploads} hits=\{cm1.cache_hits} before[\{dbg0}] after[\{rt.gpu_wiring_debug()}]",
    )
  }
  // Attached GPU timestamp ring: every record declares attached render-device
  // measurement, and real render-device GPU work must complete as 'ready'.
  let mut k = 0
  while k < 8 {
    rt.mark_dirty()
    match rt.step(now + 2L + k.to_int64(), 0) {
      Err(e) => fail("gpu poll step failed: " + e)
      Ok(_) => ()
    }
    k = k + 1
  }
  let mut ready_frames = 0
  let mut gpu_sum = 0L
  for rec in rt.trace_records() {
    if !rec.gpu_attached {
      fail("production trace record is not marked gpu_attached")
    }
    if rec.gpu_status == "ready" {
      ready_frames = ready_frames + 1
      gpu_sum = gpu_sum + rec.phase_gpu_us
    }
  }
  if ready_frames == 0 || gpu_sum <= 0L {
    fail(
      "attached render-device gpu timestamps not ready/nonzero: ready=\{ready_frames} sum_us=\{gpu_sum}",
    )
  }
  // Real scrolling: composition must reuse GPU textures with region copy and
  // exposed-strip updates, without full redraws, and stay pixel-identical.
  let mut i = 0
  while i < 12 {
    match
      rt.test_send_wheel(
        -120,
        r4_ws_px(rt, 120.0),
        r4_ws_px(rt, 120.0),
        false,
        now + 10L + i.to_int64(),
      ) {
      Err(e) => fail("scroll wheel failed: " + e)
      Ok(_) => ()
    }
    match rt.step(now + 30L + i.to_int64(), 0) {
      Err(e) => fail("scroll step failed: " + e)
      Ok(_) => ()
    }
    i = i + 1
  }
  let m1 = match rt.gpu_composition_metrics() {
    Some(m) => m
    None => fail("gpu composition metrics missing after scroll")
  }
  if m1.error != "" || m1.incremental_redraws < 1 || m1.copy_calls < 1 ||
    m1.copy_pixels <= 0L || m1.update_calls < 1 || m1.update_pixels <= 0L {
    fail(
      "gpu composition scroll did not reuse textures: inc=\{m1.incremental_redraws} copy=\{m1.copy_calls}/\{m1.copy_pixels} update=\{m1.update_calls}/\{m1.update_pixels} err=\{m1.error}",
    )
  }
  if m1.full_redraws != m0.full_redraws {
    fail(
      "gpu composition full-redrew during scroll: full=\{m1.full_redraws} reason=\{m1.last_reason}",
    )
  }
  match rt.verify_gpu_composition_parity() {
    Ok(true) => ()
    Ok(false) =>
      fail(
        "gpu composition parity mismatch after scroll: mismatches=\{m1.parity_mismatches}",
      )
    Err(e) => fail("gpu composition parity error after scroll: " + e)
  }
  // Zoom invalidates the GPU canvas upload key and the composition cache.
  // The wheel steps above scrolled the chart off-screen; reveal it again so
  // its command stream is rebuilt with the new transform.
  match rt.reveal_block(7) {
    Ok(_) => ()
    Err(e) => fail("reveal chart before zoom failed: " + e)
  }
  match rt.zoom_chart(1.25) {
    Err(e) => fail("zoom failed: " + e)
    Ok(_) => ()
  }
  match rt.step(now + 60L, 0) {
    Err(e) => fail("zoom step failed: " + e)
    Ok(_) => ()
  }
  let cm2 = match rt.gpu_canvas_metrics() {
    Some(m) => m
    None => fail("gpu canvas metrics missing after zoom")
  }
  if cm2.uploads <= cm1.uploads {
    fail("zoom did not invalidate the gpu canvas upload")
  }
  let m2 = match rt.gpu_composition_metrics() {
    Some(m) => m
    None => fail("gpu composition metrics missing after zoom")
  }
  if m2.invalidations <= m1.invalidations || m2.full_redraws <= m1.full_redraws {
    fail(
      "zoom did not invalidate gpu composition: inv=\{m2.invalidations} full=\{m2.full_redraws}",
    )
  }
  // Theme change invalidates both GPU paths.
  match rt.reveal_block(7) {
    Ok(_) => ()
    Err(e) => fail("reveal chart before theme failed: " + e)
  }
  rt.toggle_theme()
  match rt.step(now + 70L, 0) {
    Err(e) => fail("theme step failed: " + e)
    Ok(_) => ()
  }
  let cm3 = match rt.gpu_canvas_metrics() {
    Some(m) => m
    None => fail("gpu canvas metrics missing after theme")
  }
  if cm3.uploads <= cm2.uploads {
    fail("theme change did not invalidate the gpu canvas upload")
  }
  let m3 = match rt.gpu_composition_metrics() {
    Some(m) => m
    None => fail("gpu composition metrics missing after theme")
  }
  if m3.invalidations <= m2.invalidations || m3.full_redraws <= m2.full_redraws {
    fail(
      "theme change did not invalidate gpu composition: inv=\{m3.invalidations} full=\{m3.full_redraws}",
    )
  }
  // Simulated device rebuild on the attached canvas bumps the resource
  // generation and forces a fresh upload; composition device-generation
  // invalidation forces a full redraw with the recorded reason.
  match rt.test_rebuild_gpu_canvas() {
    Err(e) => fail("gpu canvas rebuild failed: " + e)
    Ok(gen) => if gen < 2 { fail("gpu canvas generation did not advance: " + gen.to_string()) }
  }
  rt.test_invalidate_gpu_composition("device_generation")
  rt.mark_dirty()
  match rt.step(now + 80L, 0) {
    Err(e) => fail("generation step failed: " + e)
    Ok(_) => ()
  }
  let cm4 = match rt.gpu_canvas_metrics() {
    Some(m) => m
    None => fail("gpu canvas metrics missing after rebuild")
  }
  if cm4.resource_generation < 2 || cm4.rebuilds < 1 || cm4.uploads <= cm3.uploads {
    fail(
      "gpu canvas rebuild did not re-upload: gen=\{cm4.resource_generation} rebuilds=\{cm4.rebuilds} uploads=\{cm4.uploads}",
    )
  }
  let m4 = match rt.gpu_composition_metrics() {
    Some(m) => m
    None => fail("gpu composition metrics missing after generation invalidation")
  }
  if m4.full_redraws <= m3.full_redraws || m4.last_reason != "device_generation" {
    fail(
      "device generation invalidation not applied: full=\{m4.full_redraws} reason=\{m4.last_reason}",
    )
  }
  match rt.verify_gpu_composition_parity() {
    Ok(true) => ()
    Ok(false) => fail("gpu composition parity mismatch after invalidation")
    Err(e) => fail("gpu composition parity error after invalidation: " + e)
  }
  // Sustained scroll stability: bounded live textures, no errors, parity holds.
  let mut j = 0
  while j < 20 {
    match
      rt.test_send_wheel(
        120,
        r4_ws_px(rt, 120.0),
        r4_ws_px(rt, 120.0),
        false,
        now + 100L + j.to_int64(),
      ) {
      Err(e) => fail("stability wheel failed: " + e)
      Ok(_) => ()
    }
    match rt.step(now + 140L + j.to_int64(), 0) {
      Err(e) => fail("stability step failed: " + e)
      Ok(_) => ()
    }
    j = j + 1
  }
  let m5 = match rt.gpu_composition_metrics() {
    Some(m) => m
    None => fail("gpu composition metrics missing after stability scroll")
  }
  if m5.error != "" || m5.peak_live_textures != 2 || m5.texture_allocations != 2 {
    fail(
      "gpu composition resource stability violated: peak=\{m5.peak_live_textures} allocs=\{m5.texture_allocations} err=\{m5.error}",
    )
  }
  match rt.verify_gpu_composition_parity() {
    Ok(true) => ()
    Ok(false) => fail("gpu composition parity mismatch after sustained scroll")
    Err(e) => fail("gpu composition parity error after sustained scroll: " + e)
  }
  // Paired release: closing the runtime releases every canvas/compositor GPU
  // object it created (global live counters return to their pre-test values).
  rt.close()
  if @canvas.canvas_native_live_hosts() != live_hosts0 {
    fail("gpu canvas host leaked after close")
  }
  if @compositor.gpu_live_device_count() != comp_dev0 ||
    @compositor.gpu_live_texture_count() != comp_tex0 {
    fail("gpu composition device/texture leaked after close")
  }
}
