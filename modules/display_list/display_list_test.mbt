///|
fn rect(x : Double, y : Double, w : Double, h : Double) -> @c.Rect {
  { x, y, w, h, }
}

///|
fn expect_ok(r : Result[Unit, @display_list.DrawError]) -> Unit raise {
  match r {
    Ok(_) => ()
    Err(_) => fail("expected Ok result")
  }
}

///|
fn expect_err(r : Result[Unit, @display_list.DrawError]) -> @display_list.DrawError raise {
  match r {
    Ok(_) => fail("expected Err result")
    Err(e) => e
  }
}

///|
fn expect_list(
  r : Result[@c.DisplayList, @display_list.DrawError],
) -> @c.DisplayList raise {
  match r {
    Ok(dl) => dl
    Err(_) => fail("expected Ok DisplayList")
  }
}

///|
fn expect_snapshot(
  r : Result[@c.FrameSnapshot, @display_list.DrawError],
) -> @c.FrameSnapshot raise {
  match r {
    Ok(snap) => snap
    Err(_) => fail("expected Ok FrameSnapshot")
  }
}

///|
fn expect_summary(
  r : Result[@display_list.ValidationSummary, @display_list.DrawError],
) -> @display_list.ValidationSummary raise {
  match r {
    Ok(summary) => summary
    Err(_) => fail("expected Ok ValidationSummary")
  }
}

///|
fn expect_batches(
  r : Result[Array[@display_list.Batch], @display_list.DrawError],
) -> Array[@display_list.Batch] raise {
  match r {
    Ok(batches) => batches
    Err(_) => fail("expected Ok batches")
  }
}

///|
fn assert_rect(
  r : @c.Rect,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit raise {
  assert_eq(r.x, x)
  assert_eq(r.y, y)
  assert_eq(r.w, w)
  assert_eq(r.h, h)
}

///|
fn assert_clip(
  clip : @c.Rect?,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit raise {
  match clip {
    Some(r) => assert_rect(r, x, y, w, h)
    None => fail("expected Some clip rect")
  }
}

///|
fn assert_no_clip(clip : @c.Rect?) -> Unit raise {
  match clip {
    None => ()
    Some(_) => fail("expected None clip")
  }
}

///|
test "empty and stack-only lists" {
  let empty : @c.DisplayList = { items: [], }
  let summary = expect_summary(@display_list.validate(empty))
  assert_eq(summary.op_count, 0)
  assert_eq(summary.draw_op_count, 0)
  assert_eq(summary.stack_op_count, 0)
  assert_eq(summary.max_stack_depth, 0)
  assert_eq(summary.final_offset_x, 0.0)
  assert_eq(summary.final_offset_y, 0.0)
  assert_eq(summary.batch_count(), 0)
  assert_eq(expect_batches(@display_list.partition_batches(empty)).length(), 0)

  let b = @display_list.DisplayListBuilder::new()
  expect_ok(b.push_clip(rect(0.0, 0.0, 80.0, 60.0)))
  expect_ok(b.push_offset(2.0, 3.0))
  expect_ok(b.pop_offset())
  expect_ok(b.pop_clip())
  assert_eq(b.op_count(), 4)
  assert_eq(b.stack_depth(), 0)
  let dl = expect_list(b.finish())
  assert_eq(dl.items.length(), 4)
  let summary2 = expect_summary(@display_list.validate(dl))
  assert_eq(summary2.op_count, 4)
  assert_eq(summary2.draw_op_count, 0)
  assert_eq(summary2.stack_op_count, 4)
  assert_eq(summary2.max_stack_depth, 2)
  assert_eq(summary2.final_offset_x, 0.0)
  assert_eq(summary2.final_offset_y, 0.0)
  assert_eq(summary2.batches.length(), 0)
  assert_eq(expect_batches(@display_list.partition_batches(dl)).length(), 0)
}

///|
test "unbalanced and mismatched stacks report explicit errors" {
  let b = @display_list.DisplayListBuilder::new()
  assert_eq(expect_err(b.pop_clip()), PopClipUnderflow)
  assert_eq(expect_err(b.pop_offset()), PopOffsetUnderflow)
  assert_eq(b.op_count(), 0)
  assert_eq(b.stack_depth(), 0)

  expect_ok(b.push_clip(rect(0.0, 0.0, 10.0, 10.0)))
  assert_eq(expect_err(b.pop_offset()), PopOffsetTypeMismatch)
  // The failed pop must not have changed the stack or appended an item.
  assert_eq(b.stack_depth(), 1)
  assert_eq(b.op_count(), 1)
  expect_ok(b.pop_clip())
  assert_eq(b.stack_depth(), 0)
  assert_eq(b.op_count(), 2)

  expect_ok(b.push_offset(1.0, 2.0))
  assert_eq(expect_err(b.pop_clip()), PopClipTypeMismatch)
  assert_eq(b.stack_depth(), 1)
  assert_eq(b.offset(), (1.0, 2.0))
  expect_ok(b.pop_offset())
  assert_eq(b.offset(), (0.0, 0.0))

  // Unclosed stacks at finish/publish.
  let open1 = @display_list.DisplayListBuilder::new()
  expect_ok(open1.push_clip(rect(0.0, 0.0, 10.0, 10.0)))
  assert_eq(
    match open1.finish() {
      Ok(_) => fail("expected UnclosedStacks")
      Err(e) => e
    },
    UnclosedStacks(1),
  )
  assert_eq(
    match open1.publish(1L, 1.0, { rects: [], }) {
      Ok(_) => fail("expected UnclosedStacks")
      Err(e) => e
    },
    UnclosedStacks(1),
  )

  let open2 = @display_list.DisplayListBuilder::new()
  expect_ok(open2.push_clip(rect(0.0, 0.0, 10.0, 10.0)))
  expect_ok(open2.push_offset(1.0, 1.0))
  assert_eq(
    match open2.finish() {
      Ok(_) => fail("expected UnclosedStacks")
      Err(e) => e
    },
    UnclosedStacks(2),
  )

  // Standalone validator must report the same stack errors.
  let bad_pop_clip : @c.DisplayList = { items: [PopClip], }
  assert_eq(
    match @display_list.validate(bad_pop_clip) {
      Ok(_) => fail("expected PopClipUnderflow")
      Err(e) => e
    },
    PopClipUnderflow,
  )
  let bad_mismatch : @c.DisplayList = {
    items: [PushOffset(1.0, 1.0), PopClip],
  }
  assert_eq(
    match @display_list.validate(bad_mismatch) {
      Ok(_) => fail("expected PopClipTypeMismatch")
      Err(e) => e
    },
    PopClipTypeMismatch,
  )
  let bad_mismatch2 : @c.DisplayList = {
    items: [PushClip(rect(0.0, 0.0, 1.0, 1.0)), PopOffset],
  }
  assert_eq(
    match @display_list.validate(bad_mismatch2) {
      Ok(_) => fail("expected PopOffsetTypeMismatch")
      Err(e) => e
    },
    PopOffsetTypeMismatch,
  )
  let unclosed : @c.DisplayList = {
    items: [PushClip(rect(0.0, 0.0, 1.0, 1.0))],
  }
  assert_eq(
    match @display_list.validate(unclosed) {
      Ok(_) => fail("expected UnclosedStacks")
      Err(e) => e
    },
    UnclosedStacks(1),
  )
}

///|
test "geometry validation errors and empty rectangles" {
  let b = @display_list.DisplayListBuilder::new()
  assert_eq(
    expect_err(b.fill(rect(0.0, 0.0, -1.0, 10.0), 0xFF112233U)),
    InvalidRect("Fill", 0.0, 0.0, -1.0, 10.0),
  )
  assert_eq(
    expect_err(b.fill(rect(0.0, 0.0, 10.0, -2.0), 0xFF112233U)),
    InvalidRect("Fill", 0.0, 0.0, 10.0, -2.0),
  )
  let inf = 1.0 / 0.0
  let non_finite = expect_err(b.fill(rect(inf, 0.0, 10.0, 10.0), 0U))
  assert_true(
    match non_finite {
      InvalidRect("Fill", _, _, _, _) => true
      _ => false
    },
  )
  // Zero-sized rectangles are valid empty rectangles.
  expect_ok(b.fill(rect(1.0, 2.0, 0.0, 0.0), 0x00000000U))
  assert_eq(b.op_count(), 1)
  assert_true(@display_list.rect_is_empty(rect(1.0, 2.0, 0.0, 5.0)))
  assert_true(@display_list.rect_is_empty(rect(1.0, 2.0, 5.0, 0.0)))
  assert_true(!@display_list.rect_is_empty(rect(1.0, 2.0, 1.0, 1.0)))

  assert_eq(
    expect_err(b.line(0.0, 0.0, 1.0, 1.0, -2.0, 0xFFFFFFFFU)),
    InvalidLine(0.0, 0.0, 1.0, 1.0, -2.0),
  )
  let bad_line = expect_err(b.line(inf, 0.0, 1.0, 1.0, 1.0, 0xFFFFFFFFU))
  assert_true(
    match bad_line {
      InvalidLine(_, _, _, _, _) => true
      _ => false
    },
  )
  expect_ok(b.line(0.0, 0.0, 1.0, 1.0, 0.0, 0xFFFFFFFFU))

  assert_eq(
    expect_err(b.text("hi", rect(0.0, 0.0, 10.0, 10.0), 0.0, 0xFFFFFFFFU)),
    InvalidTextSize(0.0),
  )
  assert_eq(
    expect_err(b.text("hi", rect(0.0, 0.0, 10.0, 10.0), -3.0, 0xFFFFFFFFU)),
    InvalidTextSize(-3.0),
  )
  let bad_text = expect_err(
    b.text("hi", rect(0.0, 0.0, 10.0, 10.0), inf, 0xFFFFFFFFU),
  )
  assert_true(
    match bad_text {
      InvalidTextSize(_) => true
      _ => false
    },
  )
  assert_eq(
    expect_err(b.text("hi", rect(0.0, 0.0, -1.0, 10.0), 12.0, 0xFFFFFFFFU)),
    InvalidRect("Text", 0.0, 0.0, -1.0, 10.0),
  )
  expect_ok(b.text("hi", rect(0.0, 0.0, 10.0, 10.0), 12.0, 0xFFFFFFFFU))

  let resource : @c.ResourceId = { slot: 1, generation: 2, }
  assert_eq(
    expect_err(b.image(resource, rect(0.0, 0.0, -5.0, 5.0))),
    InvalidRect("Image", 0.0, 0.0, -5.0, 5.0),
  )
  expect_ok(b.image(resource, rect(0.0, 0.0, 5.0, 5.0)))

  assert_eq(
    expect_err(b.push_clip(rect(0.0, 0.0, -1.0, 1.0))),
    InvalidRect("PushClip", 0.0, 0.0, -1.0, 1.0),
  )
  let bad_offset = expect_err(b.push_offset(inf, 0.0))
  assert_true(
    match bad_offset {
      InvalidOffset(_, _) => true
      _ => false
    },
  )
  // Finite deltas that overflow accumulated offset are rejected atomically.
  let huge = 1.0e308
  expect_ok(b.push_offset(huge, 0.0))
  let overflow = expect_err(b.push_offset(huge, 0.0))
  assert_true(
    match overflow {
      InvalidOffset(_, _) => true
      _ => false
    },
  )
  assert_eq(b.offset(), (huge, 0.0))
  assert_eq(b.stack_depth(), 1)
  expect_ok(b.pop_offset())
  assert_eq(b.offset(), (0.0, 0.0))
}

///|
test "nested clip intersection and offset accumulation" {
  let b = @display_list.DisplayListBuilder::new()
  assert_no_clip(b.clip())
  assert_eq(b.offset(), (0.0, 0.0))
  assert_eq(b.stack_depth(), 0)
  assert_rect(
    b.effective_clip_within(rect(0.0, 0.0, 200.0, 150.0)),
    0.0,
    0.0,
    200.0,
    150.0,
  )

  expect_ok(b.push_clip(rect(0.0, 0.0, 100.0, 100.0)))
  assert_clip(b.clip(), 0.0, 0.0, 100.0, 100.0)
  assert_eq(b.stack_depth(), 1)

  expect_ok(b.push_offset(10.0, 20.0))
  assert_eq(b.offset(), (10.0, 20.0))
  // Pushing an offset does not change the effective clip; clip rects are
  // display-space rects.
  assert_clip(b.clip(), 0.0, 0.0, 100.0, 100.0)

  expect_ok(b.push_clip(rect(50.0, 50.0, 100.0, 100.0)))
  assert_clip(b.clip(), 50.0, 50.0, 50.0, 50.0)
  assert_rect(
    b.effective_clip_within(rect(0.0, 0.0, 80.0, 80.0)),
    50.0,
    50.0,
    30.0,
    30.0,
  )
  assert_eq(b.stack_depth(), 3)

  expect_ok(b.push_offset(5.0, 5.0))
  assert_eq(b.offset(), (15.0, 25.0))
  assert_clip(b.clip(), 50.0, 50.0, 50.0, 50.0)
  let state = b.state()
  assert_clip(state.clip, 50.0, 50.0, 50.0, 50.0)
  assert_eq(state.offset_x, 15.0)
  assert_eq(state.offset_y, 25.0)
  assert_eq(state.stack_depth, 4)
  assert_eq(b.stack_depth(), 4)

  expect_ok(b.pop_offset())
  assert_eq(b.offset(), (10.0, 20.0))
  assert_clip(b.clip(), 50.0, 50.0, 50.0, 50.0)
  expect_ok(b.pop_clip())
  assert_clip(b.clip(), 0.0, 0.0, 100.0, 100.0)
  expect_ok(b.pop_offset())
  assert_eq(b.offset(), (0.0, 0.0))
  expect_ok(b.pop_clip())
  assert_no_clip(b.clip())
  assert_eq(b.stack_depth(), 0)
  assert_rect(
    b.effective_clip_within(rect(0.0, 0.0, 200.0, 150.0)),
    0.0,
    0.0,
    200.0,
    150.0,
  )
  let _ = expect_list(b.finish())

  assert_rect(
    @display_list.intersect_rect(rect(0.0, 0.0, 10.0, 10.0), rect(5.0, 5.0, 10.0, 10.0)),
    5.0,
    5.0,
    5.0,
    5.0,
  )
  let disjoint = @display_list.intersect_rect(
    rect(0.0, 0.0, 10.0, 10.0),
    rect(20.0, 20.0, 10.0, 10.0),
  )
  assert_rect(disjoint, 20.0, 20.0, 0.0, 0.0)
  assert_true(@display_list.rect_is_empty(disjoint))

  // Disjoint nested clips keep a zero-area effective clip.
  let c = @display_list.DisplayListBuilder::new()
  expect_ok(c.push_clip(rect(0.0, 0.0, 10.0, 10.0)))
  expect_ok(c.push_clip(rect(20.0, 20.0, 10.0, 10.0)))
  let clip = c.clip()
  assert_clip(clip, 20.0, 20.0, 0.0, 0.0)
  expect_ok(c.pop_clip())
  expect_ok(c.pop_clip())
  let _ = expect_list(c.finish())
}

///|
test "transparent draws preserve array order" {
  let b = @display_list.DisplayListBuilder::new()
  expect_ok(b.fill(rect(0.0, 0.0, 20.0, 20.0), 0xFF112233U))
  // Semi-transparent and fully transparent draws must not be reordered or
  // dropped relative to opaque draws.
  expect_ok(b.fill(rect(5.0, 5.0, 20.0, 20.0), 0x80FF0000U))
  expect_ok(b.line(0.0, 0.0, 10.0, 10.0, 1.0, 0x4000FF00U))
  expect_ok(b.text("透明", rect(0.0, 0.0, 30.0, 12.0), 12.0, 0x800000FFU))
  let resource : @c.ResourceId = { slot: 3, generation: 4, }
  expect_ok(b.image(resource, rect(1.0, 2.0, 3.0, 4.0)))
  expect_ok(b.fill(rect(8.0, 8.0, 4.0, 4.0), 0x00FFFFFFU))

  let dl = expect_list(b.finish())
  assert_eq(dl.items.length(), 6)
  match dl.items[0] {
    Fill(r, color) => {
      assert_rect(r, 0.0, 0.0, 20.0, 20.0)
      assert_eq(color, 0xFF112233U)
    }
    _ => fail("index 0 must be Fill")
  }
  match dl.items[1] {
    Fill(r, color) => {
      assert_rect(r, 5.0, 5.0, 20.0, 20.0)
      assert_eq(color, 0x80FF0000U)
    }
    _ => fail("index 1 must be semi-transparent Fill")
  }
  match dl.items[2] {
    Line(x1, y1, x2, y2, width, color) => {
      assert_eq(x1, 0.0)
      assert_eq(y1, 0.0)
      assert_eq(x2, 10.0)
      assert_eq(y2, 10.0)
      assert_eq(width, 1.0)
      assert_eq(color, 0x4000FF00U)
    }
    _ => fail("index 2 must be Line")
  }
  match dl.items[3] {
    Text(content, r, size, color) => {
      assert_eq(content, "透明")
      assert_rect(r, 0.0, 0.0, 30.0, 12.0)
      assert_eq(size, 12.0)
      assert_eq(color, 0x800000FFU)
    }
    _ => fail("index 3 must be Text")
  }
  match dl.items[4] {
    Image(id, r) => {
      assert_eq(id.slot, 3)
      assert_eq(id.generation, 4)
      assert_rect(r, 1.0, 2.0, 3.0, 4.0)
    }
    _ => fail("index 4 must be Image")
  }
  match dl.items[5] {
    Fill(_, color) => assert_eq(color, 0x00FFFFFFU)
    _ => fail("index 5 must be fully transparent Fill")
  }

  // Two adjacent semi-transparent fills with the same color batch together in
  // their original order; a color change starts a new batch.
  let c = @display_list.DisplayListBuilder::new()
  expect_ok(c.fill(rect(0.0, 0.0, 4.0, 4.0), 0x80FF0000U))
  expect_ok(c.fill(rect(4.0, 0.0, 4.0, 4.0), 0x80FF0000U))
  expect_ok(c.fill(rect(8.0, 0.0, 4.0, 4.0), 0x4000FF00U))
  let ordered = expect_list(c.finish())
  let batches = expect_batches(@display_list.partition_batches(ordered))
  assert_eq(batches.length(), 2)
  assert_eq(batches[0].start, 0)
  assert_eq(batches[0].end, 2)
  assert_eq(batches[0].key, SolidFill(0x80FF0000U))
  assert_eq(batches[1].start, 2)
  assert_eq(batches[1].end, 3)
  assert_eq(batches[1].key, SolidFill(0x4000FF00U))
  match ordered.items[0] {
    Fill(r, color) => {
      assert_eq(r.x, 0.0)
      assert_eq(color, 0x80FF0000U)
    }
    _ => fail("ordered index 0")
  }
  match ordered.items[1] {
    Fill(r, color) => {
      assert_eq(r.x, 4.0)
      assert_eq(color, 0x80FF0000U)
    }
    _ => fail("ordered index 1")
  }
  match ordered.items[2] {
    Fill(r, color) => {
      assert_eq(r.x, 8.0)
      assert_eq(color, 0x4000FF00U)
    }
    _ => fail("ordered index 2")
  }
}

///|
test "snapshot deep copy isolates source arrays" {
  let b = @display_list.DisplayListBuilder::new()
  expect_ok(b.fill(rect(0.0, 0.0, 10.0, 10.0), 0xFF010203U))
  expect_ok(b.line(1.0, 2.0, 3.0, 4.0, 1.0, 0xFF040506U))
  let source = expect_list(b.finish())
  let damage : @c.DamageRegion = {
    rects: [rect(0.0, 0.0, 5.0, 5.0), rect(5.0, 5.0, 5.0, 5.0)],
  }
  let snap = @display_list.publish_snapshot(7L, 1.5, source, damage)
  assert_eq(snap.seq, 7L)
  assert_eq(snap.scale, 1.5)
  assert_eq(snap.commands.items.length(), 2)
  assert_eq(snap.damage.rects.length(), 2)
  assert_false(physical_equal(snap.commands.items, source.items))
  assert_false(physical_equal(snap.damage.rects, damage.rects))

  // Mutating the source arrays after publication must not change the snapshot.
  source.items.push(Fill(rect(9.0, 9.0, 1.0, 1.0), 0xFFFFFFFFU))
  damage.rects.push(rect(9.0, 9.0, 1.0, 1.0))
  assert_eq(source.items.length(), 3)
  assert_eq(damage.rects.length(), 3)
  assert_eq(snap.commands.items.length(), 2)
  assert_eq(snap.damage.rects.length(), 2)
  assert_rect(snap.damage.rects[0], 0.0, 0.0, 5.0, 5.0)
  assert_rect(snap.damage.rects[1], 5.0, 5.0, 5.0, 5.0)
  match snap.commands.items[0] {
    Fill(r, color) => {
      assert_rect(r, 0.0, 0.0, 10.0, 10.0)
      assert_eq(color, 0xFF010203U)
    }
    _ => fail("snapshot index 0")
  }
  match snap.commands.items[1] {
    Line(_, _, _, _, _, color) => assert_eq(color, 0xFF040506U)
    _ => fail("snapshot index 1")
  }

  // Cloning helper arrays must also produce independent arrays.
  let cloned = @display_list.clone_display_list(source)
  assert_eq(cloned.items.length(), 3)
  assert_false(physical_equal(cloned.items, source.items))
  let cloned_damage = @display_list.clone_damage_region(damage)
  assert_eq(cloned_damage.rects.length(), 3)
  assert_false(physical_equal(cloned_damage.rects, damage.rects))

  // finish() copies items, so continued building does not mutate earlier lists.
  let c = @display_list.DisplayListBuilder::new()
  expect_ok(c.fill(rect(0.0, 0.0, 2.0, 2.0), 0xFF000000U))
  let first = expect_list(c.finish())
  expect_ok(c.fill(rect(2.0, 2.0, 2.0, 2.0), 0xFF000000U))
  let second = expect_list(c.finish())
  assert_eq(first.items.length(), 1)
  assert_eq(second.items.length(), 2)
  assert_false(physical_equal(first.items, second.items))

  // Builder.publish deep-copies and is unaffected by later builder mutations.
  let d = @display_list.DisplayListBuilder::new()
  expect_ok(d.fill(rect(0.0, 0.0, 3.0, 3.0), 0xFFABCDEFU))
  let dmg : @c.DamageRegion = { rects: [rect(0.0, 0.0, 3.0, 3.0)], }
  let published = expect_snapshot(d.publish(9L, 2.0, dmg))
  expect_ok(d.fill(rect(1.0, 1.0, 1.0, 1.0), 0xFF000000U))
  dmg.rects.clear()
  assert_eq(published.seq, 9L)
  assert_eq(published.scale, 2.0)
  assert_eq(published.commands.items.length(), 1)
  assert_eq(published.damage.rects.length(), 1)
  assert_rect(published.damage.rects[0], 0.0, 0.0, 3.0, 3.0)
  match published.commands.items[0] {
    Fill(_, color) => assert_eq(color, 0xFFABCDEFU)
    _ => fail("published index 0")
  }
}

///|
test "adjacent batch boundaries by clip, offset and material" {
  let b = @display_list.DisplayListBuilder::new()
  let r = rect(0.0, 0.0, 10.0, 10.0)
  let red = 0xFFFF0000U
  let blue = 0xFF0000FFU
  let res1 : @c.ResourceId = { slot: 1, generation: 1, }
  let res2 : @c.ResourceId = { slot: 2, generation: 1, }

  expect_ok(b.fill(r, red)) // 0
  expect_ok(b.fill(r, red)) // 1
  expect_ok(b.push_clip(rect(0.0, 0.0, 100.0, 100.0))) // 2
  expect_ok(b.fill(r, red)) // 3
  expect_ok(b.fill(r, blue)) // 4
  expect_ok(b.push_offset(5.0, 7.0)) // 5
  expect_ok(b.fill(r, blue)) // 6
  expect_ok(b.line(0.0, 0.0, 10.0, 10.0, 1.0, red)) // 7
  expect_ok(b.text("hi", r, 12.0, red)) // 8
  expect_ok(b.text("hi", r, 14.0, red)) // 9
  expect_ok(b.image(res1, r)) // 10
  expect_ok(b.image(res1, r)) // 11
  expect_ok(b.image(res2, r)) // 12
  expect_ok(b.pop_offset()) // 13
  expect_ok(b.fill(r, red)) // 14
  expect_ok(b.pop_clip()) // 15
  expect_ok(b.fill(r, red)) // 16
  expect_ok(b.line(0.0, 0.0, 1.0, 1.0, 1.0, red)) // 17

  let dl = expect_list(b.finish())
  assert_eq(dl.items.length(), 18)
  let summary = expect_summary(@display_list.validate(dl))
  assert_eq(summary.op_count, 18)
  assert_eq(summary.draw_op_count, 14)
  assert_eq(summary.stack_op_count, 4)
  assert_eq(summary.max_stack_depth, 2)
  assert_eq(summary.final_offset_x, 0.0)
  assert_eq(summary.final_offset_y, 0.0)

  let batches = summary.batches
  assert_eq(batches.length(), 12)
  // 0: two opaque red fills, unclipped.
  assert_eq(batches[0].start, 0)
  assert_eq(batches[0].end, 2)
  assert_eq(batches[0].op_count(), 2)
  assert_eq(batches[0].key, SolidFill(red))
  assert_no_clip(batches[0].clip)
  assert_eq(batches[0].offset_x, 0.0)
  assert_eq(batches[0].offset_y, 0.0)
  // 1: clipped red fill.
  assert_eq(batches[1].start, 3)
  assert_eq(batches[1].end, 4)
  assert_eq(batches[1].key, SolidFill(red))
  assert_clip(batches[1].clip, 0.0, 0.0, 100.0, 100.0)
  // 2: color change starts a new batch.
  assert_eq(batches[2].start, 4)
  assert_eq(batches[2].end, 5)
  assert_eq(batches[2].key, SolidFill(blue))
  // 3: offset change starts a new batch.
  assert_eq(batches[3].start, 6)
  assert_eq(batches[3].end, 7)
  assert_eq(batches[3].key, SolidFill(blue))
  assert_eq(batches[3].offset_x, 5.0)
  assert_eq(batches[3].offset_y, 7.0)
  // 4: primitive/type change Fill -> Line with same color.
  assert_eq(batches[4].start, 7)
  assert_eq(batches[4].end, 8)
  assert_eq(batches[4].key, StrokeLine(red))
  // 5/6: text batches by color and font size.
  assert_eq(batches[5].start, 8)
  assert_eq(batches[5].end, 9)
  assert_eq(batches[5].key, GlyphRun(red, 12.0))
  assert_eq(batches[6].start, 9)
  assert_eq(batches[6].end, 10)
  assert_eq(batches[6].key, GlyphRun(red, 14.0))
  // 7: two adjacent images with the same resource merge.
  assert_eq(batches[7].start, 10)
  assert_eq(batches[7].end, 12)
  assert_eq(batches[7].key, ImageResource(1, 1))
  // 8: resource change starts a new batch.
  assert_eq(batches[8].start, 12)
  assert_eq(batches[8].end, 13)
  assert_eq(batches[8].key, ImageResource(2, 1))
  // 9: after PopOffset returns offset to (0,0), clip still active.
  assert_eq(batches[9].start, 14)
  assert_eq(batches[9].end, 15)
  assert_eq(batches[9].key, SolidFill(red))
  assert_eq(batches[9].offset_x, 0.0)
  assert_eq(batches[9].offset_y, 0.0)
  assert_clip(batches[9].clip, 0.0, 0.0, 100.0, 100.0)
  // 10: after PopClip returns to unclipped.
  assert_eq(batches[10].start, 16)
  assert_eq(batches[10].end, 17)
  assert_no_clip(batches[10].clip)
  assert_eq(batches[10].offset_x, 0.0)
  // 11: primitive change to Line.
  assert_eq(batches[11].start, 17)
  assert_eq(batches[11].end, 18)
  assert_eq(batches[11].key, StrokeLine(red))
  assert_true(batches[7].contains(10))
  assert_true(batches[7].contains(11))
  assert_true(!batches[7].contains(12))

  // partition_batches returns the same boundaries as validate().
  let direct = expect_batches(@display_list.partition_batches(dl))
  assert_eq(direct.length(), batches.length())
  let mut i = 0
  for batch in direct {
    assert_eq(batch.start, batches[i].start)
    assert_eq(batch.end, batches[i].end)
    assert_eq(batch.key, batches[i].key)
    i += 1
  }
}

///|
test "stack operations terminate adjacent batches" {
  let b = @display_list.DisplayListBuilder::new()
  let red = 0x80FF0000U
  let r = rect(0.0, 0.0, 4.0, 4.0)
  expect_ok(b.fill(r, red)) // 0
  expect_ok(b.push_offset(0.0, 0.0)) // 1 (state identical, but stack op)
  expect_ok(b.fill(r, red)) // 2
  expect_ok(b.pop_offset()) // 3
  expect_ok(b.fill(r, red)) // 4
  let dl = expect_list(b.finish())
  let batches = expect_batches(@display_list.partition_batches(dl))
  assert_eq(batches.length(), 3)
  assert_eq(batches[0].start, 0)
  assert_eq(batches[0].end, 1)
  assert_eq(batches[1].start, 2)
  assert_eq(batches[1].end, 3)
  assert_eq(batches[2].start, 4)
  assert_eq(batches[2].end, 5)
  // Even a zero-delta offset stack push leaves batch state visually equal but
  // separates contiguous item ranges.
  assert_eq(batches[1].offset_x, 0.0)
  assert_eq(batches[1].offset_y, 0.0)
  assert_eq(batches[1].key, SolidFill(red))
}
