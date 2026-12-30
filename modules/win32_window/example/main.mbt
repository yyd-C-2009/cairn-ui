///|
extern "C" fn exit(code : Int32) = "exit"

///|
fn kind_name(kind : @c.EventKind) -> String {
  match kind {
    @c.EventKind::Move => "move"
    @c.EventKind::Down => "down"
    @c.EventKind::Up => "up"
    @c.EventKind::Wheel => "wheel"
    @c.EventKind::KeyDown => "keydown"
    @c.EventKind::KeyUp => "keyup"
    @c.EventKind::Focus => "focus"
    @c.EventKind::Blur => "blur"
  }
}

///|
fn print_event(ev : @c.InputEvent) -> Unit {
  println(
    kind_name(ev.kind) +
    " x=" +
    ev.x.to_string() +
    " y=" +
    ev.y.to_string() +
    " delta=" +
    ev.delta.to_string() +
    " code=" +
    ev.code.to_string() +
    " time_us=" +
    ev.time_us.to_string(),
  )
}

///|
/// Headless smoke test for the real Win32 lifecycle: creates a hidden window,
/// resizes it, posts WM_CLOSE and verifies destroy/close cleanup.
fn run_hidden_selftest() -> Unit {
  match @win32_window.init_dpi_awareness() {
    Ok(_) => ()
    Err(e) => {
      println("hidden-selftest FAIL init_dpi_awareness: " + e.message())
      exit(1)
    }
  }
  match @win32_window.create_hidden_window("Cairn Win32Window hidden selftest", 320.0, 200.0) {
    Err(e) => {
      println("hidden-selftest FAIL create_hidden_window: " + e.message())
      exit(1)
    }
    Ok(win) => {
      defer win.close()
      let hwnd = win.hwnd()
      if hwnd == 0UL {
        println("hidden-selftest FAIL hwnd is null")
        exit(1)
      }
      println("hwnd=" + hwnd.to_string())
      println("dpi=" + win.dpi().to_string())
      println("scale=" + win.scale().to_string())
      println(
        "client_px=" +
        win.width_px().to_string() +
        "x" +
        win.height_px().to_string(),
      )
      if win.dpi() <= 0 || win.width_px() <= 0 || win.height_px() <= 0 {
        println("hidden-selftest FAIL invalid initial state")
        exit(1)
      }
      match win.resize(400.0, 300.0) {
        Ok(_) => ()
        Err(e) => {
          println("hidden-selftest FAIL resize: " + e.message())
          exit(1)
        }
      }
      ignore(win.pump())
      let expected_w = @win32_window.dip_to_px(400.0, win.dpi())
      let expected_h = @win32_window.dip_to_px(300.0, win.dpi())
      let dx = (win.width_px() - expected_w).abs()
      let dy = (win.height_px() - expected_h).abs()
      println(
        "after_resize_px=" +
        win.width_px().to_string() +
        "x" +
        win.height_px().to_string(),
      )
      if dx > 1 || dy > 1 {
        println(
          "hidden-selftest FAIL resize expected " +
          expected_w.to_string() +
          "x" +
          expected_h.to_string(),
        )
        exit(1)
      }
      win.request_close()
      ignore(win.pump())
      if !win.should_close() {
        println("hidden-selftest FAIL WM_CLOSE was not observed")
        exit(1)
      }
      win.close()
      if win.hwnd() != 0UL || win.is_open() || !win.should_close() {
        println("hidden-selftest FAIL state after close")
        exit(1)
      }
      match win.poll_event() {
        None => ()
        Some(_) => {
          println("hidden-selftest FAIL poll after close")
          exit(1)
        }
      }
      println("hidden-selftest PASS")
    }
  }
}

///|
/// Manual example: creates a visible window and pumps events until closed.
fn run_visible_example() -> Unit {
  match @win32_window.init_dpi_awareness() {
    Ok(_) => ()
    Err(e) => println("init_dpi_awareness warning: " + e.message())
  }
  match
    @win32_window.create_visible_window("Cairn UI Win32Window manual example", 800.0, 600.0) {
    Err(e) => {
      println("create_visible_window failed: " + e.message())
      exit(1)
    }
    Ok(win) => {
      defer win.close()
      println(
        "Manual window open; close it to exit. hwnd=" + win.hwnd().to_string(),
      )
      while !win.should_close() {
        ignore(win.pump())
        let mut next : @c.InputEvent? = win.poll_event()
        while next is Some(ev) {
          print_event(ev)
          next = win.poll_event()
        }
        if !win.should_close() {
          win.wait_for_message()
        }
      }
      println("Manual window close requested; exiting.")
    }
  }
}

///|
fn main {
  let args = @env.args()
  let mut hidden = false
  for arg in args {
    if arg == "--hidden-selftest" {
      hidden = true
    }
  }
  if hidden {
    run_hidden_selftest()
  } else {
    run_visible_example()
  }
}
