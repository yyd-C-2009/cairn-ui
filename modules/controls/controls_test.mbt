// Independent tests for C01 controls using shared mock theme/measure.

///|
fn control_style() -> ControlStyle {
  let fm = @mocks.FixedMeasure::default()
  let m : &@c.Measure = fm
  { theme: @mocks.mock_theme(false), measure: m }
}

///|
fn rect(x : Double, y : Double, w : Double, h : Double) -> @c.Rect {
  { x, y, w, h }
}

///|
test "button activation emits exactly one action per click and keyboard press" {
  let c = match Control::new_button(7, "OK", rect(10.0, 10.0, 80.0, 30.0), control_style()) {
    Ok(v) => v
    Err(e) => fail("button create failed: " + e)
  }
  let hover = c.handle_event(Hover(true))
  if !c.is_hovered() || hover.action != ControlAction::None {
    fail("hover state/action mismatch")
  }
  let down = c.handle_event(PointerDown(20.0, 20.0))
  if !c.is_pressed() || down.action != ControlAction::None {
    fail("pointer down should press without activating")
  }
  let up = c.handle_event(PointerUp(20.0, 20.0))
  if up.action != ControlAction::Activate(7) || c.is_pressed() {
    fail("pointer up did not activate once")
  }
  let second = c.handle_event(PointerUp(20.0, 20.0))
  if second.action != ControlAction::None {
    fail("repeated pointer up emitted duplicate action")
  }
  ignore(c.handle_event(Focus(true)))
  let key = c.handle_event(KeyDown(32))
  if key.action != ControlAction::Activate(7) {
    fail("focused Space did not activate")
  }
  let key2 = c.handle_event(KeyDown(13))
  if key2.action != ControlAction::Activate(7) {
    fail("focused Enter did not activate")
  }
  if c.draw().length() < 2 {
    fail("button draw commands missing")
  }
}

///|
test "disabled control ignores input and checkbox toggles once" {
  let c = match Control::new_checkbox(3, "Check", rect(0.0, 0.0, 120.0, 24.0), false, control_style()) {
    Ok(v) => v
    Err(e) => fail("checkbox create failed: " + e)
  }
  ignore(c.handle_event(PointerDown(10.0, 10.0)))
  let up = c.handle_event(PointerUp(10.0, 10.0))
  if up.action != ControlAction::Toggle(true) || !c.checked() {
    fail("checkbox toggle failed")
  }
  ignore(c.handle_event(Focus(true)))
  let key = c.handle_event(KeyDown(32))
  if key.action != ControlAction::Toggle(false) || c.checked() {
    fail("checkbox keyboard toggle failed")
  }
  c.set_disabled(true)
  ignore(c.handle_event(Focus(true)))
  let ignored = c.handle_event(KeyDown(32))
  if ignored.action != ControlAction::None || c.checked() {
    fail("disabled checkbox reacted to input")
  }
  let ignored_click = c.handle_event(PointerDown(10.0, 10.0))
  if ignored_click.action != ControlAction::None {
    fail("disabled checkbox pointer produced action")
  }
}

///|
test "slider drag captures, clamps, snaps and cancel releases capture" {
  let c = match Control::new_slider(9, rect(0.0, 0.0, 100.0, 20.0), 0.0, 10.0, 1.0, 5.0, control_style()) {
    Ok(v) => v
    Err(e) => fail("slider create failed: " + e)
  }
  let down = c.handle_event(PointerDown(95.0, 10.0))
  if !down.capture_active || down.capture_released || c.value() != 10.0 {
    fail("slider pointer down did not capture/clamp")
  }
  let move = c.handle_event(PointerMove(-50.0, 10.0))
  if move.capture_active != true || c.value() != 0.0 {
    fail("slider move clamp failed")
  }
  let up = c.handle_event(PointerUp(-50.0, 10.0))
  if up.action != ControlAction::ValueChanged(0.0) || up.capture_active ||
    !up.capture_released {
    fail("slider release action/capture wrong")
  }
  // Cancelled drag restores the starting value and releases capture.
  ignore(c.handle_event(PointerDown(50.0, 10.0)))
  ignore(c.handle_event(PointerMove(80.0, 10.0)))
  let cancel = c.handle_event(PointerCancel)
  if !cancel.capture_released || cancel.capture_active ||
    cancel.action != ControlAction::None || c.value() != 0.0 {
    fail("slider cancel did not restore/release")
  }
  // Fractional positions snap to step 1.0.
  ignore(c.handle_event(PointerDown(46.0, 10.0)))
  let snapped = c.handle_event(PointerUp(46.0, 10.0))
  if snapped.action != ControlAction::ValueChanged(5.0) {
    fail("slider snap failed: value=\{c.value()}")
  }
}

///|
test "label has no action, invalid configuration is rejected" {
  let l = match Control::new({
    id: 4,
    kind: Label,
    label: "Caption",
    bounds: rect(0.0, 0.0, 50.0, 20.0),
    min: 0.0,
    max: 0.0,
    step: 1.0,
    value: 0.0,
    checked: false,
    disabled: false,
  }, control_style()) {
    Ok(v) => v
    Err(e) => fail("label create failed: " + e)
  }
  let out = l.handle_event(PointerDown(1.0, 1.0))
  if out.action != ControlAction::None {
    fail("label produced an action")
  }
  match Control::new_slider(1, rect(0.0, 0.0, 10.0, 10.0), 5.0, 5.0, 1.0, 5.0, control_style()) {
    Err(_) => ()
    Ok(_) => fail("invalid slider range accepted")
  }
  match Control::new_button(0, "bad", rect(0.0, 0.0, 1.0, 1.0), control_style()) {
    Err(_) => ()
    Ok(_) => fail("non-positive control id accepted")
  }
}
