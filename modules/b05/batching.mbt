///|
/// Material/resource key of a draw operation used for adjacent batching.
/// Stack operations have no batch key.
#derive(Eq, Debug)
pub(all) enum BatchKey {
  /// Fill with straight sRGB color.
  SolidFill(UInt32)
  /// Line stroke with straight sRGB color.
  StrokeLine(UInt32)
  /// Text run with straight sRGB color and font size in DIP.
  GlyphRun(UInt32, Double)
  /// Image draw keyed by resource slot and generation.
  ImageResource(Int32, Int32)
}

///|
/// A contiguous run of draw operations sharing the same effective clip,
/// accumulated offset and material/resource key. `start` is inclusive and
/// `end` is exclusive, indexing into DisplayList.items. Stack operations are
/// never inside a batch; they terminate the preceding batch.
pub(all) struct Batch {
  start : Int32
  end : Int32
  clip : @c.Rect?
  offset_x : Double
  offset_y : Double
  key : BatchKey
}

///|
/// Number of operations in this batch.
pub fn Batch::op_count(self : Batch) -> Int32 {
  self.end - self.start
}

///|
/// True when `index` lies in [start, end).
pub fn Batch::contains(self : Batch, index : Int32) -> Bool {
  index >= self.start && index < self.end
}

///|
/// Validation summary returned by validate(). Contains operation counts, stack
/// high-water mark, the final offset (0.0 after balanced pops) and the
/// computed adjacent batches.
pub(all) struct ValidationSummary {
  op_count : Int32
  draw_op_count : Int32
  stack_op_count : Int32
  max_stack_depth : Int32
  final_offset_x : Double
  final_offset_y : Double
  batches : Array[Batch]
}

///|
/// Number of batches produced.
pub fn ValidationSummary::batch_count(self : ValidationSummary) -> Int32 {
  self.batches.length()
}

///|
/// Batch key for a draw operation; None for stack operations.
fn batch_key_of(op : @c.DrawOp) -> BatchKey? {
  match op {
    Fill(_, color) => Some(SolidFill(color))
    Line(_, _, _, _, _, color) => Some(StrokeLine(color))
    Text(_, _, size, color) => Some(GlyphRun(color, size))
    Image(resource, _) =>
      Some(ImageResource(resource.slot, resource.generation))
    PushClip(_) => None
    PopClip => None
    PushOffset(_, _) => None
    PopOffset => None
  }
}

///|
/// Internal accumulator for an open batch whose end index still grows.
priv struct OpenBatch {
  start : Int32
  mut end : Int32
  clip : @c.Rect?
  offset_x : Double
  offset_y : Double
  key : BatchKey
}

///|
fn flush_open(open : OpenBatch?, batches : Array[Batch]) -> Unit {
  match open {
    None => ()
    Some(b) => {
      let batch : Batch = {
        start: b.start,
        end: b.end,
        clip: b.clip,
        offset_x: b.offset_x,
        offset_y: b.offset_y,
        key: b.key,
      }
      batches.push(batch)
    }
  }
}

///|
/// Validates an entire DisplayList: geometry constraints, typed stack balance
/// and matching, and computes adjacent batches. Returns the first error
/// encountered and no partial summary.
///
/// Stack rules: PopClip matches only PushClip; PopOffset matches only
/// PushOffset. Underflow, type mismatch and unclosed frames are distinct
/// errors. Clip rectangles intersect as they are pushed; offsets accumulate by
/// addition; both are restored exactly on pop.
pub fn validate(
  display_list : @c.DisplayList,
) -> Result[ValidationSummary, DrawError] {
  let machine = Machine::new()
  let batches : Array[Batch] = []
  let mut open : OpenBatch? = None
  let mut index = 0
  for op in display_list.items {
    match machine.apply_op(op) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
    match batch_key_of(op) {
      Some(key) => {
        let same = match open {
          None => false
          Some(b) =>
            b.end == index &&
            b.key == key &&
            b.offset_x == machine.offset_x &&
            b.offset_y == machine.offset_y &&
            rect_option_equal(b.clip, machine.clip)
        }
        if same {
          match open {
            Some(b) => b.end = index + 1
            None => ()
          }
        } else {
          flush_open(open, batches)
          let next : OpenBatch = {
            start: index,
            end: index + 1,
            clip: machine.clip,
            offset_x: machine.offset_x,
            offset_y: machine.offset_y,
            key,
          }
          open = Some(next)
        }
      }
      None => {
        flush_open(open, batches)
        open = None
      }
    }
    index += 1
  }
  let depth = machine.stack.length()
  if depth > 0 {
    return Err(UnclosedStacks(depth))
  }
  flush_open(open, batches)
  Ok({
    op_count: display_list.items.length(),
    draw_op_count: machine.draw_ops,
    stack_op_count: machine.stack_ops,
    max_stack_depth: machine.max_stack_depth,
    final_offset_x: machine.offset_x,
    final_offset_y: machine.offset_y,
    batches,
  })
}

///|
/// Convenience wrapper returning only the adjacent batches, validating on the
/// way. Returns the same errors as validate().
pub fn partition_batches(
  display_list : @c.DisplayList,
) -> Result[Array[Batch], DrawError] {
  match validate(display_list) {
    Err(e) => Err(e)
    Ok(summary) => Ok(summary.batches)
  }
}
