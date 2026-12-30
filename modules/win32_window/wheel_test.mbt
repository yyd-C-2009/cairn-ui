// R2.1 wheel normalization and DPI tests for win32_window.

///|
test "wheel raw 120 units keep fractional notches without DPI scaling" {
  if wheel_delta_notches(120) != 1.0 || wheel_delta_notches(-120) != -1.0 ||
    (wheel_delta_notches(30) - 0.25).abs() > 1.0e-9 {
    fail("120-unit notch normalization wrong")
  }
  for dpi in [96, 192] {
    let raw : RawEvent = {
      kind: Wheel,
      code: 0,
      x_px: 192,
      y_px: 96,
      delta_raw: 30,
      dpi,
      time_us: 42L,
    }
    let ev = input_event_from_raw(raw, 96)
    if (ev.delta - 0.25).abs() > 1.0e-9 {
      fail("wheel delta was scaled by DPI: \{ev.delta}")
    }
    let scale = dpi.to_double() / 96.0
    if (ev.x - 192.0 / scale).abs() > 1.0e-9 ||
      (ev.y - 96.0 / scale).abs() > 1.0e-9 {
      fail("wheel position DPI conversion wrong at \{dpi}")
    }
  }
}
