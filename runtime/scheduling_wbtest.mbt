// Scheduling layer tests: frame byte codec round trips/bounds, TaskQueue
// owned-byte flow with latest frame replacement/cancel/shutdown, and
// controlled DXGI device rebuild with stale ResourceId rejection.

///|
fn sample_frame() -> @c.FrameSnapshot {
  {
    seq: 42L,
    scale: 1.5,
    commands: {
      items: [
        @c.DrawOp::Fill({ x: 1.0, y: 2.0, w: 30.0, h: 40.0 }, 0xFF112233U),
        @c.DrawOp::Line(0.0, 0.0, 10.0, 5.0, 2.0, 0x80445566U),
        @c.DrawOp::Text(
          "Hello 世界 😀",
          { x: 3.0, y: 4.0, w: 80.0, h: 24.0 },
          16.0,
          0xFFFFFFFFU,
        ),
        @c.DrawOp::PushClip({ x: 0.0, y: 0.0, w: 50.0, h: 50.0 }),
        @c.DrawOp::PushOffset(4.0, -6.0),
        @c.DrawOp::Image({ slot: 2, generation: 7, }, { x: 5.0, y: 6.0, w: 12.0, h: 12.0 }),
        @c.DrawOp::PopOffset,
        @c.DrawOp::PopClip,
      ],
    },
    damage: {
      rects: [
        { x: 0.0, y: 0.0, w: 10.0, h: 10.0 },
        { x: 5.0, y: 5.0, w: 20.0, h: 15.0 },
      ],
    },
  }
}

///|
fn rect_equal(a : @c.Rect, b : @c.Rect) -> Bool {
  a.x == b.x && a.y == b.y && a.w == b.w && a.h == b.h
}

///|
fn frames_equal(a : @c.FrameSnapshot, b : @c.FrameSnapshot) -> Bool {
  if a.seq != b.seq || a.scale != b.scale {
    return false
  }
  if a.commands.items.length() != b.commands.items.length() ||
    a.damage.rects.length() != b.damage.rects.length() {
    return false
  }
  for i in 0..<a.commands.items.length() {
    let ok = match (a.commands.items[i], b.commands.items[i]) {
      (@c.DrawOp::Fill(a_rect, c1), @c.DrawOp::Fill(b_rect, c2)) =>
        rect_equal(a_rect, b_rect) && c1 == c2
      (@c.DrawOp::Line(x1, y1, x2, y2, w1, c1), @c.DrawOp::Line(
        x3, y3, x4, y4, w2, c2,
      )) => x1 == x3 && y1 == y3 && x2 == x4 && y2 == y4 && w1 == w2 && c1 == c2
      (@c.DrawOp::Text(t1, a_rect, s1, c1), @c.DrawOp::Text(t2, b_rect, s2, c2)) =>
        t1 == t2 && rect_equal(a_rect, b_rect) && s1 == s2 && c1 == c2
      (@c.DrawOp::Image(id1, a_rect), @c.DrawOp::Image(id2, b_rect)) =>
        id1.slot == id2.slot && id1.generation == id2.generation &&
        rect_equal(a_rect, b_rect)
      (@c.DrawOp::PushClip(a_rect), @c.DrawOp::PushClip(b_rect)) =>
        rect_equal(a_rect, b_rect)
      (@c.DrawOp::PopClip, @c.DrawOp::PopClip) => true
      (@c.DrawOp::PushOffset(dx1, dy1), @c.DrawOp::PushOffset(dx2, dy2)) =>
        dx1 == dx2 && dy1 == dy2
      (@c.DrawOp::PopOffset, @c.DrawOp::PopOffset) => true
      _ => false
    }
    if !ok {
      return false
    }
  }
  for i in 0..<a.damage.rects.length() {
    if !rect_equal(a.damage.rects[i], b.damage.rects[i]) {
      return false
    }
  }
  true
}

///|
fn bytes_with_byte(bytes : Bytes, index : Int32, value : Byte) -> Bytes {
  let arr = bytes.to_array()
  arr[index] = value
  Bytes::from_array(arr[:])
}

///|
fn bytes_truncated(bytes : Bytes, new_len : Int32) -> Bytes {
  let arr = bytes.to_array()
  let out : Array[Byte] = []
  for i in 0..<new_len {
    out.push(arr[i])
  }
  Bytes::from_array(out[:])
}

///|
fn bytes_appended(bytes : Bytes, value : Byte) -> Bytes {
  let arr = bytes.to_array()
  arr.push(value)
  Bytes::from_array(arr[:])
}

///|
test "frame codec roundtrip, truncation and malformed payloads" {
  let frame = sample_frame()
  let encoded = encode_frame_snapshot(frame)
  if encoded.length() <= 25 {
    fail("encoded frame unexpectedly small")
  }
  let decoded = match decode_frame_snapshot(encoded) {
    Ok(f) => f
    Err(e) => fail("decode roundtrip failed: " + e)
  }
  if !frames_equal(frame, decoded) {
    fail("decoded frame differs from original")
  }
  // Truncation and trailing byte bounds.
  let truncated = bytes_truncated(encoded, encoded.length() / 2)
  match decode_frame_snapshot(truncated) {
    Ok(_) => fail("truncated payload decoded successfully")
    Err(e) => if !e.to_lower().contains("trunc") {
      fail("truncated error lacks context: " + e)
    }
  }
  let trailing = bytes_appended(encoded, b'\x00')
  match decode_frame_snapshot(trailing) {
    Ok(_) => fail("trailing bytes accepted")
    Err(e) => if !e.to_lower().contains("trailing") && !e.to_lower().contains("trunc") {
      fail("trailing error lacks context: " + e)
    }
  }
  // Wrong magic / version / unknown opcode.
  let bad_magic = bytes_with_byte(encoded, 0, b'X')
  match decode_frame_snapshot(bad_magic) {
    Ok(_) => fail("bad magic accepted")
    Err(e) => if !e.to_lower().contains("magic") { fail("bad magic error: " + e) }
  }
  let bad_version = bytes_with_byte(encoded, 4, b'\x02')
  match decode_frame_snapshot(bad_version) {
    Ok(_) => fail("bad version accepted")
    Err(e) => if !e.to_lower().contains("version") { fail("bad version error: " + e) }
  }
  // Opcode byte follows header (4 magic + 1 version + 8 seq + 8 scale + 4 count = 25).
  let bad_opcode = bytes_with_byte(encoded, 25, b'\x63')
  match decode_frame_snapshot(bad_opcode) {
    Ok(_) => fail("unknown opcode accepted")
    Err(e) => if !e.to_lower().contains("unknown") {
      fail("bad opcode error: " + e)
    }
  }
}

///|
test "task queue owned frame bytes, replacement boundary, cancel and close" {
  let queue = match @task_queue.TaskQueue::new(4, 1) {
    Err(_) => fail("TaskQueue::new failed")
    Ok(q) => q
  }
  let frame = sample_frame()
  let payload = encode_frame_snapshot(frame)
  let expected_checksum = @task_queue.checksum64(payload)
  match queue.submit_latest_frame(1L, payload, 0L) {
    Err(_) => fail("submit_latest_frame failed")
    Ok(_) => ()
  }
  let comp = match queue.wait_completion(2_000_000L) {
    Err(_) => fail("wait_completion failed")
    Ok(c) => c
  }
  if comp.status is @task_queue.CompletionStatus::Cancelled {
    fail("frame task unexpectedly cancelled")
  }
  if comp.frame_seq != 1L || comp.checksum != expected_checksum {
    fail("completion metadata/checksum mismatch")
  }
  if !Bytes::equal(comp.payload, payload) {
    fail("completion payload bytes differ from submitted bytes")
  }
  let decoded = match decode_frame_snapshot(comp.payload) {
    Ok(f) => f
    Err(e) => fail("queued completion payload did not decode: " + e)
  }
  if !frames_equal(frame, decoded) {
    fail("queued frame payload roundtrip mismatch")
  }
  // Strictly increasing latest-frame sequence is enforced.
  match queue.submit_latest_frame(1L, payload, 0L) {
    Ok(_) => fail("non-increasing latest frame seq was accepted")
    Err(@task_queue.QueueError::InvalidFrameSequence) => ()
    Err(_) => fail("unexpected error for duplicate latest seq")
  }
  // Cancel a pending delayed task while another is running.
  let first = match queue.submit(payload, 200_000L) {
    Ok(id) => id
    Err(_) => fail("submit delayed task failed")
  }
  let pending_id = match queue.submit(payload, 200_000L) {
    Ok(id) => id
    Err(_) => fail("submit pending task failed")
  }
  match queue.cancel(pending_id) {
    @task_queue.CancelOutcome::CancelledPending => ()
    @task_queue.CancelOutcome::CancelRequestedRunning => ()
    @task_queue.CancelOutcome::NotFound => fail("pending cancel returned NotFound")
  }
  let first_comp = match queue.wait_completion(2_000_000L) {
    Err(_) => fail("first delayed task did not complete")
    Ok(c) => c
  }
  if first_comp.task_id != first {
    fail("unexpected completion task id")
  }
  // Shutdown is idempotent and release frees the wrapper.
  queue.shutdown()
  queue.shutdown()
  queue.release()
  queue.release()
  if !queue.is_released() {
    fail("queue not marked released")
  }
  match queue.stats() {
    Ok(_) => fail("stats available after release")
    Err(_) => ()
  }
  match queue.wait_completion(0L) {
    Ok(_) => fail("completion available after release")
    Err(@task_queue.QueueError::Closed) => ()
    Err(_) => fail("wrong error after release")
  }
}

///|
fn rebuild_pixel_bytes() -> Bytes {
  let arr : FixedArray[Byte] = FixedArray::make(4 * 4 * 4, b'\x00')
  for i in 0..<16 {
    arr[i * 4] = b'\x00'
    arr[i * 4 + 1] = b'\x00'
    arr[i * 4 + 2] = b'\x80'
    arr[i * 4 + 3] = b'\x80'
  }
  Bytes::from_array(arr[:])
}

///|
test "controlled device rebuild rejects stale ResourceId and renders again" {
  ignore(@win32_window.init_dpi_awareness())
  let win = match
    @win32_window.create_hidden_window("Cairn runtime rebuild test", 120.0, 90.0) {
    Err(e) => fail("hidden window failed: " + e.message())
    Ok(w) => w
  }
  let stack = match
    GraphicsStack::create(win.hwnd(), win.width_px(), win.height_px(), false) {
    Err(e) => fail("stack create failed: " + e)
    Ok(s) => s
  }
  let scale = win.scale()
  let id1 = match
    stack.create_texture(
      4,
      4,
      @texture_pool.TextureFormat::BGRA8,
      rebuild_pixel_bytes(),
    ) {
    Err(e) => fail("texture create failed: " + e)
    Ok(id) => id
  }
  let frame1 : @c.FrameSnapshot = {
    seq: 1L,
    scale,
    commands: {
      items: [
        @c.DrawOp::Fill(
          {
            x: 0.0,
            y: 0.0,
            w: stack.width_px().to_double() / scale,
            h: stack.height_px().to_double() / scale,
          },
          0xFF000000U,
        ),
        @c.DrawOp::Image(id1, { x: 10.0, y: 10.0, w: 12.0, h: 12.0 }),
      ],
    },
    damage: { rects: [] },
  }
  match stack.render_to_backbuffer(frame1, 1L) {
    Err(e) => fail("pre-loss render failed: " + e)
    Ok(_) => ()
  }
  let sample_x = (16.0 * scale).to_int()
  let sample_y = (16.0 * scale).to_int()
  let px_before = match stack.read_offscreen_pixel(sample_x, sample_y) {
    Ok(p) => p
    Err(e) => fail("pre-loss read failed: " + e)
  }
  if px_before != 0x80800000U {
    // pixel rounded premultiplied red over black
    let r = (px_before >> 16) & 0xFFU
    if r < 120U || r > 136U {
      fail("pre-loss image pixel unexpected: 0x\{px_before.to_string(radix=16)}")
    }
  }
  stack.inject_loss_for_test()
  if !stack.is_device_lost() {
    fail("device did not report lost after injection")
  }
  let info = match stack.rebuild_after_loss() {
    Ok(i) => i
    Err(e) => fail("rebuild_after_loss failed: " + e)
  }
  if stack.recovery_count() != 1 || info.recovery_count != 1 {
    fail("recovery count did not increment")
  }
  if stack.is_texture_valid(id1) {
    fail("old ResourceId survived device rebuild")
  }
  match stack.render_to_backbuffer(frame1, 1L) {
    Ok(_) => fail("stale ResourceId accepted after rebuild")
    Err(e) => if !e.to_lower().contains("invalid") && !e.to_lower().contains("handle") {
      fail("stale id error lacks context: " + e)
    }
  }
  let id2 = match
    stack.create_texture(
      4,
      4,
      @texture_pool.TextureFormat::BGRA8,
      rebuild_pixel_bytes(),
    ) {
    Err(e) => fail("post-rebuild texture create failed: " + e)
    Ok(id) => id
  }
  if id1.slot == id2.slot && id1.generation == id2.generation {
    fail("new ResourceId reused the old slot/generation")
  }
  if !stack.is_texture_valid(id2) {
    fail("new texture invalid after rebuild")
  }
  let frame2 : @c.FrameSnapshot = {
    seq: 2L,
    scale,
    commands: {
      items: [
        @c.DrawOp::Fill(
          {
            x: 0.0,
            y: 0.0,
            w: stack.width_px().to_double() / scale,
            h: stack.height_px().to_double() / scale,
          },
          0xFF000000U,
        ),
        @c.DrawOp::Image(id2, { x: 10.0, y: 10.0, w: 12.0, h: 12.0 }),
      ],
    },
    damage: { rects: [] },
  }
  match stack.render_and_present(frame2, 2L, 0) {
    Err(e) => fail("post-rebuild render failed: " + e)
    Ok(stats) =>
      if stats.seq != 2L {
        fail("post-rebuild stats seq mismatch")
      }
  }
  let px_after = match stack.read_offscreen_pixel(sample_x, sample_y) {
    Ok(p) => p
    Err(e) => fail("post-rebuild read failed: " + e)
  }
  let r_after = (px_after >> 16) & 0xFFU
  if r_after < 120U || r_after > 136U {
    fail("post-rebuild image pixel unexpected: 0x\{px_after.to_string(radix=16)}")
  }
  stack.close()
  win.close()
}
