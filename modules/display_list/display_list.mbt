///|
/// Validation and construction errors for DisplayList display lists.
///
/// All geometry is in DIP with a top-left origin, +x rightward and +y
/// downward. Rectangles are half-open: [x, x + w) x [y, y + h). Width and
/// height must be finite and non-negative; zero-sized rectangles are valid
/// empty rectangles that never hit-test.
#derive(Eq, Debug)
pub(all) enum DrawError {
  /// Invalid drawing rectangle: op name, x, y, w, h.
  InvalidRect(String, Double, Double, Double, Double)
  /// Invalid line: x1, y1, x2, y2, stroke width.
  InvalidLine(Double, Double, Double, Double, Double)
  /// Invalid text font size in DIP (must be finite and > 0).
  InvalidTextSize(Double)
  /// Invalid push-offset delta (must be finite and must not overflow the
  /// accumulated offset).
  InvalidOffset(Double, Double)
  /// PopClip without a matching PushClip on the stack.
  PopClipUnderflow
  /// PopClip found a PushOffset at the top of the stack.
  PopClipTypeMismatch
  /// PopOffset without a matching PushOffset on the stack.
  PopOffsetUnderflow
  /// PopOffset found a PushClip at the top of the stack.
  PopOffsetTypeMismatch
  /// Stacks still have frames when finishing or validating; payload is the
  /// remaining combined stack depth.
  UnclosedStacks(Int32)
}

///|
/// Stack entries save the previous state so popping restores it exactly.
priv enum StackEntry {
  /// Previous effective clip before a PushClip (None = unbounded).
  Clip(@c.Rect?)
  /// Previous accumulated offset before a PushOffset.
  Offset(Double, Double)
}

///|
fn rect_option_equal(a : @c.Rect?, b : @c.Rect?) -> Bool {
  match (a, b) {
    (None, None) => true
    (Some(x), Some(y)) => x.x == y.x && x.y == y.y && x.w == y.w && x.h == y.h
    _ => false
  }
}

///|
/// Intersects two DIP rectangles. The result is clamped to non-negative width
/// and height, so disjoint inputs produce a zero-sized empty rectangle.
pub fn intersect_rect(a : @c.Rect, b : @c.Rect) -> @c.Rect {
  let left = if a.x > b.x { a.x } else { b.x }
  let top = if a.y > b.y { a.y } else { b.y }
  let ar = a.x + a.w
  let br = b.x + b.w
  let right = if ar < br { ar } else { br }
  let ab = a.y + a.h
  let bb = b.y + b.h
  let bottom = if ab < bb { ab } else { bb }
  let w = right - left
  let h = bottom - top
  {
    x: left,
    y: top,
    w: if w > 0.0 {
      w
    } else {
      0.0
    },
    h: if h > 0.0 {
      h
    } else {
      0.0
    },
  }
}

///|
/// True for a zero-width or zero-height rectangle. Contract: empty rectangles
/// never hit-test.
pub fn rect_is_empty(r : @c.Rect) -> Bool {
  r.w <= 0.0 || r.h <= 0.0
}

///|
fn check_rect(op_name : String, r : @c.Rect) -> DrawError? {
  if !r.x.is_finite() ||
    !r.y.is_finite() ||
    !r.w.is_finite() ||
    !r.h.is_finite() ||
    r.w < 0.0 ||
    r.h < 0.0 {
    Some(InvalidRect(op_name, r.x, r.y, r.w, r.h))
  } else {
    None
  }
}

///|
fn check_line(
  x1 : Double,
  y1 : Double,
  x2 : Double,
  y2 : Double,
  width : Double,
) -> DrawError? {
  if !x1.is_finite() ||
    !y1.is_finite() ||
    !x2.is_finite() ||
    !y2.is_finite() ||
    !width.is_finite() ||
    width < 0.0 {
    Some(InvalidLine(x1, y1, x2, y2, width))
  } else {
    None
  }
}

///|
/// Internal state machine shared by the builder and the standalone validator.
/// It tracks the effective clip (intersection of all active PushClip rects),
/// the accumulated offset, and the typed push/pop stack.
priv struct Machine {
  mut clip : @c.Rect?
  mut offset_x : Double
  mut offset_y : Double
  stack : Array[StackEntry]
  mut max_stack_depth : Int32
  mut draw_ops : Int32
  mut stack_ops : Int32
}

///|
fn Machine::new() -> Machine {
  {
    clip: None,
    offset_x: 0.0,
    offset_y: 0.0,
    stack: [],
    max_stack_depth: 0,
    draw_ops: 0,
    stack_ops: 0,
  }
}

///|
fn Machine::note_depth(self : Machine) -> Unit {
  let depth = self.stack.length()
  if depth > self.max_stack_depth {
    self.max_stack_depth = depth
  }
}

///|
fn Machine::apply_op(self : Machine, op : @c.DrawOp) -> Result[Unit, DrawError] {
  match op {
    Fill(r, _) =>
      match check_rect("Fill", r) {
        Some(e) => Err(e)
        None => {
          self.draw_ops += 1
          Ok(())
        }
      }
    Line(x1, y1, x2, y2, width, _) =>
      match check_line(x1, y1, x2, y2, width) {
        Some(e) => Err(e)
        None => {
          self.draw_ops += 1
          Ok(())
        }
      }
    Text(_, r, size, _) =>
      match check_rect("Text", r) {
        Some(e) => Err(e)
        None =>
          if !size.is_finite() || size <= 0.0 {
            Err(InvalidTextSize(size))
          } else {
            self.draw_ops += 1
            Ok(())
          }
      }
    Image(_, r) =>
      match check_rect("Image", r) {
        Some(e) => Err(e)
        None => {
          self.draw_ops += 1
          Ok(())
        }
      }
    PushClip(r) =>
      match check_rect("PushClip", r) {
        Some(e) => Err(e)
        None => {
          let next_clip = match self.clip {
            None => Some(r)
            Some(cur) => Some(intersect_rect(cur, r))
          }
          self.stack.push(Clip(self.clip))
          self.clip = next_clip
          self.stack_ops += 1
          self.note_depth()
          Ok(())
        }
      }
    PopClip =>
      match self.stack.last() {
        None => Err(PopClipUnderflow)
        Some(Clip(previous)) => {
          let _ = self.stack.pop()
          self.clip = previous
          self.stack_ops += 1
          Ok(())
        }
        Some(Offset(_, _)) => Err(PopClipTypeMismatch)
      }
    PushOffset(dx, dy) =>
      if !dx.is_finite() || !dy.is_finite() {
        Err(InvalidOffset(dx, dy))
      } else {
        let nx = self.offset_x + dx
        let ny = self.offset_y + dy
        if !nx.is_finite() || !ny.is_finite() {
          Err(InvalidOffset(dx, dy))
        } else {
          self.stack.push(Offset(self.offset_x, self.offset_y))
          self.offset_x = nx
          self.offset_y = ny
          self.stack_ops += 1
          self.note_depth()
          Ok(())
        }
      }
    PopOffset =>
      match self.stack.last() {
        None => Err(PopOffsetUnderflow)
        Some(Offset(px, py)) => {
          let _ = self.stack.pop()
          self.offset_x = px
          self.offset_y = py
          self.stack_ops += 1
          Ok(())
        }
        Some(Clip(_)) => Err(PopOffsetTypeMismatch)
      }
  }
}

///|
/// Snapshot of the builder's current paint state.
pub(all) struct PaintState {
  /// Effective clip intersection; None means unclipped.
  clip : @c.Rect?
  /// Accumulated DIP offset from active PushOffset frames.
  offset_x : Double
  offset_y : Double
  /// Combined typed stack depth (clip + offset frames).
  stack_depth : Int32
}

///|
/// Builder that validates each operation before appending it. Failed
/// operations leave the builder state unchanged.
#warnings("-pub_struct_all_private")
pub struct DisplayListBuilder {
  priv items : Array[@c.DrawOp]
  priv machine : Machine
}

///|
pub fn DisplayListBuilder::new() -> DisplayListBuilder {
  { items: [], machine: Machine::new(), }
}

///|
fn DisplayListBuilder::push_op(
  self : DisplayListBuilder,
  op : @c.DrawOp,
) -> Result[Unit, DrawError] {
  match self.machine.apply_op(op) {
    Err(e) => Err(e)
    Ok(_) => {
      self.items.push(op)
      Ok(())
    }
  }
}

///|
/// Appends Fill(rect, color). Color is straight sRGB 0xAARRGGBB, passed through
/// unchanged. Rect width/height must be finite and non-negative.
pub fn DisplayListBuilder::fill(
  self : DisplayListBuilder,
  rect : @c.Rect,
  color : UInt32,
) -> Result[Unit, DrawError] {
  self.push_op(Fill(rect, color))
}

///|
/// Appends Line(x1, y1, x2, y2, width, color). Coordinates and stroke width
/// must be finite; width must be non-negative.
pub fn DisplayListBuilder::line(
  self : DisplayListBuilder,
  x1 : Double,
  y1 : Double,
  x2 : Double,
  y2 : Double,
  width : Double,
  color : UInt32,
) -> Result[Unit, DrawError] {
  self.push_op(Line(x1, y1, x2, y2, width, color))
}

///|
/// Appends Text(content, rect, font_size, color). Font size is DIP and must be
/// finite and > 0. Rect width/height must be finite and non-negative.
pub fn DisplayListBuilder::text(
  self : DisplayListBuilder,
  content : String,
  rect : @c.Rect,
  font_size : Double,
  color : UInt32,
) -> Result[Unit, DrawError] {
  self.push_op(Text(content, rect, font_size, color))
}

///|
/// Appends Image(resource, rect). Resource identity is forwarded unchanged;
/// generation matching is owned by the resource pool (TexturePool), not by DisplayList.
pub fn DisplayListBuilder::image(
  self : DisplayListBuilder,
  resource : @c.ResourceId,
  rect : @c.Rect,
) -> Result[Unit, DrawError] {
  self.push_op(Image(resource, rect))
}

///|
/// Pushes a clip rectangle. The new effective clip is the intersection with
/// the current effective clip. Clip rectangles are expressed directly in
/// display space (they are not transformed by the offset stack).
pub fn DisplayListBuilder::push_clip(
  self : DisplayListBuilder,
  rect : @c.Rect,
) -> Result[Unit, DrawError] {
  self.push_op(PushClip(rect))
}

///|
/// Pops the most recent PushClip. Fails with PopClipUnderflow if the stack is
/// empty, or PopClipTypeMismatch if the top frame is a PushOffset.
pub fn DisplayListBuilder::pop_clip(
  self : DisplayListBuilder,
) -> Result[Unit, DrawError] {
  self.push_op(PopClip)
}

///|
/// Pushes an offset delta. Offsets accumulate by addition across nested frames.
pub fn DisplayListBuilder::push_offset(
  self : DisplayListBuilder,
  dx : Double,
  dy : Double,
) -> Result[Unit, DrawError] {
  self.push_op(PushOffset(dx, dy))
}

///|
/// Pops the most recent PushOffset. Fails with PopOffsetUnderflow if the stack
/// is empty, or PopOffsetTypeMismatch if the top frame is a PushClip.
pub fn DisplayListBuilder::pop_offset(
  self : DisplayListBuilder,
) -> Result[Unit, DrawError] {
  self.push_op(PopOffset)
}

///|
/// Number of operations currently recorded (draw + stack operations).
pub fn DisplayListBuilder::op_count(self : DisplayListBuilder) -> Int32 {
  self.items.length()
}

///|
/// Current effective clip; None means unclipped.
pub fn DisplayListBuilder::clip(self : DisplayListBuilder) -> @c.Rect? {
  self.machine.clip
}

///|
/// Current effective clip intersected with the surface bounds. When unclipped
/// this returns bounds unchanged.
pub fn DisplayListBuilder::effective_clip_within(
  self : DisplayListBuilder,
  bounds : @c.Rect,
) -> @c.Rect {
  match self.machine.clip {
    None => bounds
    Some(current) => intersect_rect(current, bounds)
  }
}

///|
/// Current accumulated offset (offset_x, offset_y) in DIP.
pub fn DisplayListBuilder::offset(
  self : DisplayListBuilder,
) -> (Double, Double) {
  (self.machine.offset_x, self.machine.offset_y)
}

///|
/// Current combined stack depth.
pub fn DisplayListBuilder::stack_depth(self : DisplayListBuilder) -> Int32 {
  self.machine.stack.length()
}

///|
/// Current paint state snapshot.
pub fn DisplayListBuilder::state(self : DisplayListBuilder) -> PaintState {
  {
    clip: self.machine.clip,
    offset_x: self.machine.offset_x,
    offset_y: self.machine.offset_y,
    stack_depth: self.machine.stack.length(),
  }
}

///|
/// Finishes building and returns a DisplayList. Fails with UnclosedStacks when
/// any clip/offset frame is still open. The returned items array is a copy, so
/// later builder operations cannot mutate the returned list.
pub fn DisplayListBuilder::finish(
  self : DisplayListBuilder,
) -> Result[@c.DisplayList, DrawError] {
  let depth = self.machine.stack.length()
  if depth > 0 {
    Err(UnclosedStacks(depth))
  } else {
    let out : @c.DisplayList = { items: self.items.copy(), }
    Ok(out)
  }
}

///|
/// Deep-copies a DisplayList's items array (DrawOp payloads are value types or
/// immutable strings, so copying the array isolates the two lists).
pub fn clone_display_list(display_list : @c.DisplayList) -> @c.DisplayList {
  let out : @c.DisplayList = { items: display_list.items.copy(), }
  out
}

///|
/// Deep-copies a DamageRegion's rects array.
pub fn clone_damage_region(damage : @c.DamageRegion) -> @c.DamageRegion {
  let out : @c.DamageRegion = { rects: damage.rects.copy(), }
  out
}

///|
/// Publishes an immutable FrameSnapshot by deep-copying both the command items
/// array and the damage rects array. Mutating the source arrays after this
/// call does not affect the returned snapshot.
pub fn publish_snapshot(
  seq : Int64,
  scale : Double,
  commands : @c.DisplayList,
  damage : @c.DamageRegion,
) -> @c.FrameSnapshot {
  {
    seq,
    scale,
    commands: clone_display_list(commands),
    damage: clone_damage_region(damage),
  }
}

///|
/// Finishes the builder and publishes an isolated FrameSnapshot. Fails with
/// UnclosedStacks if the builder stack is not balanced.
pub fn DisplayListBuilder::publish(
  self : DisplayListBuilder,
  seq : Int64,
  scale : Double,
  damage : @c.DamageRegion,
) -> Result[@c.FrameSnapshot, DrawError] {
  match self.finish() {
    Err(e) => Err(e)
    Ok(commands) => Ok(publish_snapshot(seq, scale, commands, damage))
  }
}
