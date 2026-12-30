// R2.1 WM_ENTERSIZEMOVE/WM_SIZE/WM_TIMER/WM_EXITSIZEMOVE tracking tests.

///|
test "size move wndproc coalesces latest valid size and stops timer" {
  ignore(@win32_window.init_dpi_awareness())
  let win = match create_hidden_window("Cairn size move test", 160.0, 120.0) {
    Ok(w) => w
    Err(e) => fail("window create failed: " + e.message())
  }
  let s0 = win.size_move_stats()
  if s0.active || s0.enters != 0 || s0.exits != 0 || s0.timer_running {
    fail("initial size move stats not zero")
  }
  win.test_size_move_message(0, 0, 0)
  let s1 = win.size_move_stats()
  if !s1.active || s1.enters != 1 || !s1.timer_running {
    fail("WM_ENTERSIZEMOVE did not start timer/active")
  }
  // Several WM_SIZE updates merge to the latest valid client area; zero size
  // during minimize is not queued as a valid size.
  win.test_size_move_message(1, 200, 140)
  win.test_size_move_message(1, 240, 160)
  win.test_size_move_message(1, 0, 0)
  let s2 = win.size_move_stats()
  if s2.wm_size_count != 3 || s2.coalesced_width_px != 240 ||
    s2.coalesced_height_px != 160 || !s2.pending_resize {
    fail(
      "WM_SIZE coalescing wrong: count=\{s2.wm_size_count} size=\{s2.coalesced_width_px}x\{s2.coalesced_height_px} pending=\{s2.pending_resize}",
    )
  }
  win.test_size_move_message(2, 0, 0)
  let s3 = win.size_move_stats()
  if s3.timer_ticks != 1 || s3.pending_resize {
    fail("timer tick did not consume pending size")
  }
  win.test_size_move_message(2, 0, 0)
  if win.size_move_stats().timer_ticks != 1 {
    fail("timer tick counted with no pending size")
  }
  win.test_size_move_message(1, 220, 150)
  win.test_size_move_message(3, 0, 0)
  let s4 = win.size_move_stats()
  if s4.active || s4.exits != 1 || s4.timer_running || s4.pending_resize ||
    s4.coalesced_width_px != 220 || s4.coalesced_height_px != 150 {
    fail("WM_EXITSIZEMOVE did not stop timer/commit final size")
  }
  win.close()
  win.close()
}
