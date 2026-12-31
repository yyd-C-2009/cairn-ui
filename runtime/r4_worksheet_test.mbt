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
  let mut phase_layout = 0L
  let mut phase_draw = 0L
  for r in records {
    if !r.present_returned || r.presented_seq != r.frame_seq {
      all_presented = false
    }
    phase_input = phase_input + r.phase_input_us
    phase_layout = phase_layout + r.phase_layout_us
    phase_draw = phase_draw + r.phase_draw_us
  }
  if !all_presented {
    fail("worksheet frame trace missing present feedback ids")
  }
  if phase_layout <= 0L || phase_draw <= 0L || phase_input <= 0L {
    fail(
      "worksheet phase timings missing: input=\{phase_input} layout=\{phase_layout} draw=\{phase_draw}",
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
