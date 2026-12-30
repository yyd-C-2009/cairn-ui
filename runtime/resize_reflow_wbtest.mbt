// R2.1 resize coalescer + runtime reflow sequencing tests.

///|
test "coalescer 16ms merge, reverse resize, minimize/restore, DPI, close" {
  let c = match ResizeCoalescer::new(16_000L) {
    Ok(v) => v
    Err(e) => fail("coalescer create failed: " + e)
  }
  c.begin(0L, 100, 80)
  match c.tick(0L) {
    Some((w, h)) =>
      if w != 100 || h != 80 {
        fail("initial emission wrong")
      }
    None => fail("initial emission missing")
  }
  if c.tick(5_000L) is Some(_) {
    fail("unchanged idle tick emitted")
  }
  if !c.on_size(220, 160) || !c.on_size(260, 180) || !c.on_size(300, 200) {
    fail("valid size sequence not merged")
  }
  if c.tick(10_000L) is Some(_) {
    fail("emitted before 16ms interval")
  }
  match c.tick(16_000L) {
    Some((w, h)) =>
      if w != 300 || h != 200 {
        fail("merged latest size wrong: \{w}x\{h}")
      }
    None => fail("coalesced tick did not emit")
  }
  if c.on_size(300, 200) {
    fail("unchanged size not skipped")
  }
  ignore(c.on_size(260, 180))
  ignore(c.on_size(180, 120))
  match c.tick(40_000L) {
    Some((w, h)) =>
      if w != 180 || h != 120 {
        fail("reverse resize final size wrong")
      }
    None => fail("reverse resize emit missing")
  }
  if c.tick(60_000L) is Some(_) {
    fail("idle coalescer emitted a frame")
  }
  ignore(c.on_size(0, 0))
  if !c.is_minimized() || c.tick(80_000L) is Some(_) {
    fail("minimized coalescer emitted or not marked minimized")
  }
  if !c.on_restore(320, 240) {
    fail("restore size not queued")
  }
  match c.tick(96_000L) {
    Some((w, h)) =>
      if w != 320 || h != 240 {
        fail("restored size wrong")
      }
    None => fail("restored size not emitted")
  }
  if !c.on_dpi_change(320, 240) {
    fail("DPI change did not queue emission")
  }
  match c.tick(112_000L) {
    Some(_) => ()
    None => fail("DPI change emission missing")
  }
  ignore(c.on_size(360, 280))
  match c.end(120_000L) {
    Some((w, h)) =>
      if w != 360 || h != 280 {
        fail("final end size wrong")
      }
    None => fail("final end size missing")
  }
  if c.is_active() || c.timer_running() {
    fail("end did not stop timer")
  }
  c.begin(200_000L, 100, 100)
  ignore(c.on_size(150, 120))
  c.close()
  if c.is_active() || c.timer_running() || c.tick(220_000L) is Some(_) {
    fail("closed coalescer still active/emitting")
  }
  match ResizeCoalescer::new(0L) {
    Err(_) => ()
    Ok(_) => fail("zero coalesce interval accepted")
  }
}

///|
test "runtime coalesced size sequence aligns final frame, margins and stays idle" {
  let rt = match DesktopRuntime::create(false, "Cairn reflow sequence", 300.0, 260.0, true) {
    Ok(r) => r
    Err(e) => fail("runtime create failed: " + e)
  }
  let mut now = 1_000_000L
  match rt.render_if_needed(now, 1) {
    Ok(true) => ()
    Err(e) => fail("initial render failed: " + e)
    Ok(false) => fail("initial render skipped")
  }
  let frames0 = rt.frames_rendered()
  let seq0 = rt.last_snapshot_seq()
  let dpi = rt.window_dpi()
  let c = match ResizeCoalescer::new(16_000L) {
    Ok(v) => v
    Err(_) => fail("coalescer failed")
  }
  let cur_px_w = rt.window_width_px()
  let cur_px_h = rt.window_height_px()
  c.begin(0L, cur_px_w, cur_px_h)
  ignore(c.tick(0L))
  let mut emitted = 0
  let sizes = [(360, 300), (420, 340), (460, 360), (400, 320), (340, 280)]
  let mut last_btn_x = 0.0
  let mut last_btn_h = 0.0
  for i in 0..<sizes.length() {
    let (w, h) = sizes[i]
    ignore(c.on_size(w, h))
    let t = ((i + 1).to_int64()) * 16_000L
    let out = c.tick(t)
    match out {
      Some((ew, eh)) => {
        emitted = emitted + 1
        let dip_w = @c.r3_px_to_dip(ew.to_double(), dpi)
        let dip_h = @c.r3_px_to_dip(eh.to_double(), dpi)
        match rt.resize_window(dip_w, dip_h) {
          Ok(_) => ()
          Err(e) => fail("coalesced resize failed: " + e)
        }
        now = now + 20_000L
        match rt.render_if_needed(now, 1) {
          Ok(true) => ()
          Err(e) => fail("reflow render failed: " + e)
          Ok(false) => fail("reflow did not render after size change")
        }
        let b = match rt.button_bounds() {
          Some(v) => v
          None => fail("button bounds missing during reflow")
        }
        // Root padding margin stays constant DIP; button DIP height stays constant.
        if (b.x - 18.0).abs() > 0.5 {
          fail("button margin drifted during reflow: x=\{b.x}")
        }
        if last_btn_h == 0.0 {
          last_btn_h = b.h
        } else if (b.h - last_btn_h).abs() > 0.001 {
          fail("button DIP height changed during reflow: \{b.h}")
        }
        last_btn_x = b.x
      }
      None => ()
    }
  }
  if emitted < 2 || c.emissions() != emitted + 1 {
    fail("coalescer did not emit expected size sequence: \{emitted} emissions=\{c.emissions()}")
  }
  if last_btn_x < 0.0 {
    fail("no layout recorded")
  }
  // WM_EXITSIZEMOVE final size commit and final frame alignment.
  ignore(c.on_size(380, 300))
  match c.end(200_000L) {
    Some((fw, fh)) => {
      let dip_w = @c.r3_px_to_dip(fw.to_double(), dpi)
      let dip_h = @c.r3_px_to_dip(fh.to_double(), dpi)
      match rt.resize_window(dip_w, dip_h) {
        Ok(_) => ()
        Err(e) => fail("final resize failed: " + e)
      }
      now = now + 20_000L
      match rt.render_if_needed(now, 1) {
        Ok(true) => ()
        Err(e) => fail("final render failed: " + e)
        Ok(false) => fail("final size did not render")
      }
      if rt.window_width_px() != fw || rt.window_height_px() != fh {
        fail("final frame size not aligned with window client size")
      }
      if rt.last_snapshot_seq() <= seq0 {
        fail("frame sequence did not advance")
      }
    }
    None => fail("final size missing")
  }
  // No device rebuilds occurred for ordinary resizes.
  if rt.recovery_count() != 0 {
    fail("resize unexpectedly rebuilt device: \{rt.recovery_count()}")
  }
  if rt.frames_rendered() <= frames0 || c.timer_running() {
    fail("frame accounting/timer stop wrong")
  }
  // Idle: no further frames or coalescer emissions.
  let frames_end = rt.frames_rendered()
  match rt.render_if_needed(now + 20_000L, 1) {
    Ok(false) => ()
    Err(_) => fail("idle render errored")
    Ok(true) => fail("idle render produced a frame")
  }
  if c.tick(400_000L) is Some(_) || rt.frames_rendered() != frames_end {
    fail("idle state emitted frames")
  }
  rt.close()
  rt.close()
}
