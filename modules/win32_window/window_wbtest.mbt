///|
fn kind_tag(kind : @c.EventKind) -> Int32 {
  match kind {
    @c.EventKind::Move => 0
    @c.EventKind::Down => 1
    @c.EventKind::Up => 2
    @c.EventKind::Wheel => 3
    @c.EventKind::KeyDown => 4
    @c.EventKind::KeyUp => 5
    @c.EventKind::Focus => 6
    @c.EventKind::Blur => 7
  }
}

///|
fn raw(
  kind : RawEventKind,
  code : Int32,
  x_px : Int32,
  y_px : Int32,
  delta_raw : Int32,
  dpi : Int32,
  time_us : Int64,
) -> RawEvent {
  { kind, code, x_px, y_px, delta_raw, dpi, time_us, }
}

///|
fn queued_event(code : Int32) -> @c.InputEvent {
  {
    target: { value: 0, },
    kind: @c.EventKind::Move,
    x: 0.0,
    y: 0.0,
    delta: 0.0,
    code,
    time_us: 1L,
  }
}

///|
test "empty queue returns none" {
  let queue = EventQueue::new(4)
  assert_true(queue.is_empty())
  assert_eq(queue.len(), 0)
  assert_eq(queue.capacity(), 4)
  assert_eq(queue.dropped(), 0)
  match queue.pop() {
    None => ()
    Some(_) => fail("empty queue must return None")
  }
  let model = WindowModel::new(96, 100, 50)
  assert_true(model.queue_is_empty())
  match model.pop_event() {
    None => ()
    Some(_) => fail("empty window model must return None")
  }
}

///|
test "event queue keeps fifo order and drops on overflow" {
  let queue = EventQueue::new(2)
  assert_true(queue.push(queued_event(10)))
  assert_true(queue.push(queued_event(20)))
  assert_eq(queue.len(), 2)
  assert_false(queue.push(queued_event(30)))
  assert_eq(queue.len(), 2)
  assert_eq(queue.dropped(), 1)
  let first = match queue.pop() {
    Some(ev) => ev
    None => fail("expected first event")
  }
  assert_eq(first.code, 10)
  let second = match queue.pop() {
    Some(ev) => ev
    None => fail("expected second event")
  }
  assert_eq(second.code, 20)
  match queue.pop() {
    None => ()
    Some(_) => fail("drained queue must be empty")
  }
  assert_true(queue.is_empty())
  assert_true(queue.push(queued_event(40)))
  let third = match queue.pop() {
    Some(ev) => ev
    None => fail("expected reused capacity")
  }
  assert_eq(third.code, 40)
  assert_true(queue.push(queued_event(50)))
  assert_true(queue.push(queued_event(60)))
  queue.clear()
  assert_true(queue.is_empty())
  assert_eq(queue.len(), 0)
  assert_eq(queue.dropped(), 1)
}

///|
test "resize updates pixel and dip sizes" {
  let state = WindowState::new(144, 96, 48)
  assert_eq(state.dpi(), 144)
  assert_eq(state.scale(), 1.5)
  assert_eq(state.width_px(), 96)
  assert_eq(state.height_px(), 48)
  assert_eq(state.width_dip(), 64.0)
  assert_eq(state.height_dip(), 32.0)
  state.apply_resize(300, 150)
  assert_eq(state.width_px(), 300)
  assert_eq(state.height_px(), 150)
  assert_eq(state.width_dip(), 200.0)
  assert_eq(state.height_dip(), 100.0)
  state.apply_resize(-5, -1)
  assert_eq(state.width_px(), 0)
  assert_eq(state.height_px(), 0)
  let model = WindowModel::new(192, 10, 20)
  model.apply_resize(400, 200)
  assert_eq(model.width_px(), 400)
  assert_eq(model.height_px(), 200)
  assert_eq(model.width_dip(), 200.0)
  assert_eq(model.height_dip(), 100.0)
}

///|
test "close window sets should_close" {
  let model = WindowModel::new(96, 100, 50)
  assert_false(model.should_close())
  assert_false(model.is_destroyed())
  model.request_close()
  assert_true(model.should_close())
  assert_false(model.is_destroyed())
  let other = WindowModel::new(96, 100, 50)
  other.mark_destroyed()
  assert_true(other.should_close())
  assert_true(other.is_destroyed())
}

///|
test "wheel sign and notch normalization" {
  let model = WindowModel::new(144, 300, 150)
  assert_true(
    model.enqueue_raw(raw(RawEventKind::Wheel, 0, 150, 75, 120, 144, 1234L)),
  )
  let positive = match model.pop_event() {
    Some(ev) => ev
    None => fail("expected positive wheel event")
  }
  assert_eq(kind_tag(positive.kind), 3)
  assert_eq(positive.delta, 1.0)
  assert_eq(positive.x, 100.0)
  assert_eq(positive.y, 50.0)
  assert_eq(positive.target.value, 0)
  assert_eq(positive.code, 0)
  assert_eq(positive.time_us, 1234L)
  assert_true(
    model.enqueue_raw(raw(RawEventKind::Wheel, 0, 0, 0, -120, 96, 2L)),
  )
  let negative = match model.pop_event() {
    Some(ev) => ev
    None => fail("expected negative wheel event")
  }
  assert_eq(negative.delta, -1.0)
  assert_true(model.enqueue_raw(raw(RawEventKind::Wheel, 0, 0, 0, 240, 96, 3L)))
  let two_notches = match model.pop_event() {
    Some(ev) => ev
    None => fail("expected two-notch wheel event")
  }
  assert_eq(two_notches.delta, 2.0)
  assert_true(
    model.enqueue_raw(raw(RawEventKind::Move, 0, 96, 48, 120, 96, 4L)),
  )
  let move_event = match model.pop_event() {
    Some(ev) => ev
    None => fail("expected move event")
  }
  assert_eq(kind_tag(move_event.kind), 0)
  assert_eq(move_event.delta, 0.0)
  assert_eq(move_event.x, 96.0)
  assert_eq(move_event.y, 48.0)
}

///|
test "dpi scale conversion" {
  assert_eq(scale_for_dpi(96), 1.0)
  assert_eq(scale_for_dpi(144), 1.5)
  assert_eq(scale_for_dpi(192), 2.0)
  assert_eq(scale_for_dpi(0), 1.0)
  assert_eq(scale_for_dpi(-24), 1.0)
  assert_eq(dip_to_px(100.0, 144), 150)
  assert_eq(dip_to_px(100.0, 96), 100)
  assert_eq(dip_to_px(34.0, 144), 51)
  assert_eq(dip_to_px(-1.0, 96), 0)
  assert_eq(px_to_dip(150, 144), 100.0)
  assert_eq(px_to_dip(0, 144), 0.0)
}

///|
test "dpi change updates scale and fallback conversion" {
  let model = WindowModel::new(96, 96, 48)
  model.apply_dpi_change(192, 384, 192)
  assert_eq(model.dpi(), 192)
  assert_eq(model.scale(), 2.0)
  assert_eq(model.width_px(), 384)
  assert_eq(model.height_px(), 192)
  assert_eq(model.width_dip(), 192.0)
  assert_eq(model.height_dip(), 96.0)
  assert_true(model.enqueue_raw(raw(RawEventKind::Move, 0, 200, 100, 0, 0, 7L)))
  let fallback = match model.pop_event() {
    Some(ev) => ev
    None => fail("expected event using fallback dpi")
  }
  assert_eq(fallback.x, 100.0)
  assert_eq(fallback.y, 50.0)
  assert_true(
    model.enqueue_raw(raw(RawEventKind::Move, 0, 150, 75, 0, 144, 8L)),
  )
  let captured = match model.pop_event() {
    Some(ev) => ev
    None => fail("expected event using captured dpi")
  }
  assert_eq(captured.x, 100.0)
  assert_eq(captured.y, 50.0)
}

///|
test "invalidate accumulates non-empty damage and take clears" {
  let model = WindowModel::new(96, 100, 100)
  let sample_rect : @c.Rect = { x: 1.0, y: 2.0, w: 10.0, h: 20.0, }
  let empty_w : @c.Rect = { x: 0.0, y: 0.0, w: 0.0, h: 5.0, }
  let empty_h : @c.Rect = { x: 5.0, y: 5.0, w: 5.0, h: -1.0, }
  model.invalidate_region({ rects: [sample_rect, empty_w, empty_h], })
  assert_eq(model.pending_damage_count(), 1)
  let taken = model.take_damage()
  assert_eq(taken.rects.length(), 1)
  assert_eq(taken.rects[0].x, 1.0)
  assert_eq(taken.rects[0].y, 2.0)
  assert_eq(taken.rects[0].w, 10.0)
  assert_eq(taken.rects[0].h, 20.0)
  assert_eq(model.pending_damage_count(), 0)
  let empty_taken = model.take_damage()
  assert_eq(empty_taken.rects.length(), 0)
}

///|
test "raw event kind codes round trip" {
  assert_eq(RawEventKind::Move.to_code(), 0)
  assert_eq(RawEventKind::Down.to_code(), 1)
  assert_eq(RawEventKind::Up.to_code(), 2)
  assert_eq(RawEventKind::Wheel.to_code(), 3)
  assert_eq(RawEventKind::KeyDown.to_code(), 4)
  assert_eq(RawEventKind::KeyUp.to_code(), 5)
  assert_eq(RawEventKind::Focus.to_code(), 6)
  assert_eq(RawEventKind::Blur.to_code(), 7)
  match RawEventKind::from_code(3) {
    Some(kind) => assert_eq(kind.to_code(), 3)
    None => fail("code 3 must decode")
  }
  match RawEventKind::from_code(-1) {
    None => ()
    Some(_) => fail("invalid code must not decode")
  }
}

///|
test "error stage codes and message" {
  let error = WindowError::new(ErrorStage::CreateWindow, 5)
  assert_eq(error.stage.to_code(), 4)
  assert_eq(error.code, 5)
  assert_eq(error.message(), "CreateWindowExW failed (code 5)")
  assert_eq(ErrorStage::from_code(99).to_code(), 99)
  assert_eq(ErrorStage::RequestClose.to_code(), 12)
}

///|
test "window model implements contract Window trait" {
  let model = WindowModel::new(96, 100, 50)
  let w : &@c.Window = model
  match w.poll() {
    None => ()
    Some(_) => fail("new model must poll None")
  }
  let r : @c.Rect = { x: 0.0, y: 0.0, w: 10.0, h: 20.0, }
  w.invalidate({ rects: [r], })
  assert_eq(model.pending_damage_count(), 1)
  assert_true(model.enqueue_raw(raw(RawEventKind::Wheel, 0, 0, 0, 120, 96, 9L)))
  match w.poll() {
    Some(ev) => assert_eq(kind_tag(ev.kind), 3)
    None => fail("expected wheel through trait poll")
  }
  match w.poll() {
    None => ()
    Some(_) => fail("trait poll must drain to None")
  }
}
