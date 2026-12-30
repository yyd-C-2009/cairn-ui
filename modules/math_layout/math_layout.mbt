// C10 math layout: formula tree box model, baseline alignment, fraction bars,
// superscript/subscript, recursive nesting, depth limit and DPI/scale output.

///|
pub(all) enum MathExpr {
  Empty
  Glyph(String)
  Row(Array[MathExpr])
  Fraction(MathExpr, MathExpr)
  Sup(MathExpr, MathExpr)
  Sub(MathExpr, MathExpr)
}

///|
pub(all) struct MathBox {
  width : Double
  height : Double
  baseline : Double
  commands : Array[@c.DrawOp]
}

///|
pub const MATH_MAX_DEPTH : Int32 = 32

///|
fn math_layout(
  expr : MathExpr,
  font_size : Double,
  scale : Double,
  measure : &@c.Measure,
  depth : Int32,
) -> Result[MathBox, String] {
  if depth > MATH_MAX_DEPTH {
    return Err("math layout depth limit exceeded")
  }
  if !@c.r3_is_finite(font_size) || font_size <= 0.0 ||
    !@c.r3_is_finite(scale) || scale <= 0.0 {
    return Err("math font size/scale must be positive and finite")
  }
  let fs = font_size * scale
  match expr {
    Empty =>
      Ok({
        width: 0.0,
        height: 0.0,
        baseline: 0.0,
        commands: [],
      })
    Glyph(text) =>
      if text.length() == 0 {
        Ok({ width: 0.0, height: 0.0, baseline: 0.0, commands: [] })
      } else {
        let m = measure.measure(text, fs, 0.0)
        Ok({
          width: m.width,
          height: m.height,
          baseline: m.baseline,
          commands: [
            @c.DrawOp::Text(text, { x: 0.0, y: 0.0, w: m.width, h: m.height }, fs, 0xFF000000U),
          ],
        })
      }
    Row(items) => {
      let cmds : Array[@c.DrawOp] = []
      let mut width = 0.0
      let mut max_h = 0.0
      let mut max_b = 0.0
      for item in items {
        let box = match math_layout(item, font_size, scale, measure, depth + 1) {
          Err(e) => return Err(e)
          Ok(b) => b
        }
        for op in box.commands {
          cmds.push(translate_op(op, width, max_b - box.baseline))
        }
        width = width + box.width
        max_h = max_h.max(box.height)
        max_b = max_b.max(box.baseline)
      }
      Ok({ width, height: max_h, baseline: max_b, commands: cmds })
    }
    Fraction(num, den) => {
      let nfs = fs * 0.8
      let num_box = match math_layout(num, nfs / scale, scale, measure, depth + 1) {
        Err(e) => return Err(e)
        Ok(b) => b
      }
      let den_box = match math_layout(den, nfs / scale, scale, measure, depth + 1) {
        Err(e) => return Err(e)
        Ok(b) => b
      }
      let gap = 2.0 * scale
      let pad = 2.0 * scale
      let w = num_box.width.max(den_box.width) + pad * 2.0
      let bar_y = num_box.height + gap
      let bar_h = 1.0 * scale
      let cmds : Array[@c.DrawOp] = []
      let nx = (w - num_box.width) / 2.0
      for op in num_box.commands {
        cmds.push(translate_op(op, nx, 0.0))
      }
      cmds.push(@c.DrawOp::Line(0.0, bar_y, w, bar_y, bar_h, 0xFF000000U))
      let dy = bar_y + bar_h + gap
      let dx = (w - den_box.width) / 2.0
      for op in den_box.commands {
        cmds.push(translate_op(op, dx, dy))
      }
      Ok({
        width: w,
        height: dy + den_box.height,
        baseline: bar_y + bar_h / 2.0,
        commands: cmds,
      })
    }
    Sup(base, sup) => {
      let bb = match math_layout(base, font_size, scale, measure, depth + 1) {
        Err(e) => return Err(e)
        Ok(b) => b
      }
      let sb = match math_layout(sup, font_size * 0.7 / scale, scale, measure, depth + 1) {
        Err(e) => return Err(e)
        Ok(b) => b
      }
      let shift = fs * 0.4
      let cmds : Array[@c.DrawOp] = []
      for op in bb.commands {
        cmds.push(op)
      }
      for op in sb.commands {
        cmds.push(translate_op(op, bb.width, -(shift)))
      }
      Ok({
        width: bb.width + sb.width,
        height: bb.height.max(sb.height + shift),
        baseline: bb.baseline,
        commands: cmds,
      })
    }
    Sub(base, sub) => {
      let bb = match math_layout(base, font_size, scale, measure, depth + 1) {
        Err(e) => return Err(e)
        Ok(b) => b
      }
      let sb = match math_layout(sub, font_size * 0.7 / scale, scale, measure, depth + 1) {
        Err(e) => return Err(e)
        Ok(b) => b
      }
      let shift = fs * 0.2
      let cmds : Array[@c.DrawOp] = []
      for op in bb.commands {
        cmds.push(op)
      }
      for op in sb.commands {
        cmds.push(translate_op(op, bb.width, shift))
      }
      Ok({
        width: bb.width + sb.width,
        height: bb.height.max(sb.height + shift),
        baseline: bb.baseline,
        commands: cmds,
      })
    }
  }
}

///|
fn translate_op(op : @c.DrawOp, dx : Double, dy : Double) -> @c.DrawOp {
  match op {
    @c.DrawOp::Fill(r, c) =>
      @c.DrawOp::Fill({ x: r.x + dx, y: r.y + dy, w: r.w, h: r.h }, c)
    @c.DrawOp::Line(x1, y1, x2, y2, w, c) =>
      @c.DrawOp::Line(x1 + dx, y1 + dy, x2 + dx, y2 + dy, w, c)
    @c.DrawOp::Text(t, r, s, c) =>
      @c.DrawOp::Text(t, { x: r.x + dx, y: r.y + dy, w: r.w, h: r.h }, s, c)
    @c.DrawOp::Image(id, r) =>
      @c.DrawOp::Image(id, { x: r.x + dx, y: r.y + dy, w: r.w, h: r.h })
    @c.DrawOp::PushClip(r) =>
      @c.DrawOp::PushClip({ x: r.x + dx, y: r.y + dy, w: r.w, h: r.h })
    @c.DrawOp::PopClip => @c.DrawOp::PopClip
    @c.DrawOp::PushOffset(ox, oy) => @c.DrawOp::PushOffset(ox + dx, oy + dy)
    @c.DrawOp::PopOffset => @c.DrawOp::PopOffset
  }
}

///|
pub fn layout_math(
  expr : MathExpr,
  font_size : Double,
  scale : Double,
  measure : &@c.Measure,
) -> Result[MathBox, String] {
  math_layout(expr, font_size, scale, measure, 0)
}
