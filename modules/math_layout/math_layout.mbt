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
priv struct MathChild {
  dx : Double
  dy : Double
  node : MathNode
}

///|
priv struct FractionData {
  num : MathChild
  den : MathChild
  bar_y : Double
  bar_w : Double
  bar_h : Double
}

///|
priv struct ScriptData {
  base : MathChild
  script : MathChild
}

///|
priv enum MathNodeKind {
  MEmpty
  MGlyph(String, Double)
  MRow(Array[MathChild])
  MFraction(FractionData)
  MSup(ScriptData)
  MSub(ScriptData)
}

///|
priv struct MathNode {
  width : Double
  height : Double
  baseline : Double
  kind : MathNodeKind
}

///|
/// First pass: bottom-up measurement only. No draw commands are allocated or
/// copied in this phase; each glyph is measured exactly once.
fn math_measure(
  expr : MathExpr,
  fs : Double,
  scale : Double,
  measure : &@c.Measure,
  depth : Int32,
) -> Result[MathNode, String] {
  if depth > MATH_MAX_DEPTH {
    return Err("math layout depth limit exceeded")
  }
  match expr {
    Empty =>
      Ok({ width: 0.0, height: 0.0, baseline: 0.0, kind: MEmpty })
    Glyph(text) =>
      if text.length() == 0 {
        Ok({ width: 0.0, height: 0.0, baseline: 0.0, kind: MEmpty })
      } else {
        let m = measure.measure(text, fs, 0.0)
        Ok({
          width: m.width,
          height: m.height,
          baseline: m.baseline,
          kind: MGlyph(text, fs),
        })
      }
    Row(items) => {
      let children : Array[(Double, MathNode)] = []
      let mut width = 0.0
      let mut ascent = 0.0
      let mut descent = 0.0
      for item in items {
        let child = match math_measure(item, fs, scale, measure, depth + 1) {
          Err(e) => return Err(e)
          Ok(n) => n
        }
        children.push((width, child))
        width = width + child.width
        ascent = ascent.max(child.baseline)
        descent = descent.max(child.height - child.baseline)
      }
      let row_children : Array[MathChild] = []
      for (dx, child) in children {
        row_children.push({ dx, dy: ascent - child.baseline, node: child })
      }
      Ok({
        width,
        height: ascent + descent,
        baseline: ascent,
        kind: MRow(row_children),
      })
    }
    Fraction(num, den) => {
      let nfs = fs * 0.8
      let num_node = match math_measure(num, nfs, scale, measure, depth + 1) {
        Err(e) => return Err(e)
        Ok(n) => n
      }
      let den_node = match math_measure(den, nfs, scale, measure, depth + 1) {
        Err(e) => return Err(e)
        Ok(n) => n
      }
      let gap = 2.0 * scale
      let pad = 2.0 * scale
      let w = num_node.width.max(den_node.width) + pad * 2.0
      let bar_y = num_node.height + gap
      let bar_h = 1.0 * scale
      let dy = bar_y + bar_h + gap
      let data : FractionData = {
        num: { dx: (w - num_node.width) / 2.0, dy: 0.0, node: num_node },
        den: { dx: (w - den_node.width) / 2.0, dy, node: den_node },
        bar_y,
        bar_w: w,
        bar_h,
      }
      Ok({
        width: w,
        height: dy + den_node.height,
        baseline: bar_y + bar_h / 2.0,
        kind: MFraction(data),
      })
    }
    Sup(base, sup) => {
      let bb = match math_measure(base, fs, scale, measure, depth + 1) {
        Err(e) => return Err(e)
        Ok(n) => n
      }
      let sb = match math_measure(sup, fs * 0.7, scale, measure, depth + 1) {
        Err(e) => return Err(e)
        Ok(n) => n
      }
      let shift = fs * 0.4
      // Keep the superscript logical box inside the parent bounds while
      // preserving the base baseline. If the ideal raise would cross y=0,
      // clamp the top offset and report the actual extent.
      let desired_dy = bb.baseline - sb.baseline - shift
      let dy = desired_dy.max(0.0)
      let data : ScriptData = {
        base: { dx: 0.0, dy: 0.0, node: bb },
        script: { dx: bb.width, dy, node: sb },
      }
      Ok({
        width: bb.width + sb.width,
        height: bb.height.max(dy + sb.height),
        baseline: bb.baseline,
        kind: MSup(data),
      })
    }
    Sub(base, sub) => {
      let bb = match math_measure(base, fs, scale, measure, depth + 1) {
        Err(e) => return Err(e)
        Ok(n) => n
      }
      let sb = match math_measure(sub, fs * 0.7, scale, measure, depth + 1) {
        Err(e) => return Err(e)
        Ok(n) => n
      }
      let shift = fs * 0.2
      let data : ScriptData = {
        base: { dx: 0.0, dy: 0.0, node: bb },
        script: { dx: bb.width, dy: shift, node: sb },
      }
      Ok({
        width: bb.width + sb.width,
        height: bb.height.max(sb.height + shift),
        baseline: bb.baseline,
        kind: MSub(data),
      })
    }
  }
}

///|
/// Second pass: top-down emission into one output array with accumulated
/// offsets. Each logical node emits its own ops once; no subtree command
/// array is copied at parent nodes. O(nodes + output).
fn math_emit(node : MathNode, ox : Double, oy : Double, out : Array[@c.DrawOp]) -> Unit {
  match node.kind {
    MEmpty => ()
    MGlyph(text, fs) =>
      out.push(
        @c.DrawOp::Text(
          text,
          { x: ox, y: oy, w: node.width, h: node.height },
          fs,
          0xFF000000U,
        ),
      )
    MRow(children) =>
      for child in children {
        math_emit(child.node, ox + child.dx, oy + child.dy, out)
      }
    MFraction(data) => {
      math_emit(data.num.node, ox + data.num.dx, oy + data.num.dy, out)
      out.push(
        @c.DrawOp::Line(
          ox,
          oy + data.bar_y,
          ox + data.bar_w,
          oy + data.bar_y,
          data.bar_h,
          0xFF000000U,
        ),
      )
      math_emit(data.den.node, ox + data.den.dx, oy + data.den.dy, out)
    }
    MSup(data) => {
      math_emit(data.base.node, ox + data.base.dx, oy + data.base.dy, out)
      math_emit(data.script.node, ox + data.script.dx, oy + data.script.dy, out)
    }
    MSub(data) => {
      math_emit(data.base.node, ox + data.base.dx, oy + data.base.dy, out)
      math_emit(data.script.node, ox + data.script.dx, oy + data.script.dy, out)
    }
  }
}

///|
pub fn layout_math(
  expr : MathExpr,
  font_size : Double,
  scale : Double,
  measure : &@c.Measure,
) -> Result[MathBox, String] {
  if !@c.r3_is_finite(font_size) || font_size <= 0.0 ||
    !@c.r3_is_finite(scale) || scale <= 0.0 {
    return Err("math font size/scale must be positive and finite")
  }
  let fs = font_size * scale
  if !@c.r3_is_finite(fs) || fs <= 0.0 {
    return Err("math font size/scale must be positive and finite")
  }
  let root = match math_measure(expr, fs, scale, measure, 0) {
    Err(e) => return Err(e)
    Ok(n) => n
  }
  let commands : Array[@c.DrawOp] = []
  math_emit(root, 0.0, 0.0, commands)
  Ok({
    width: root.width,
    height: root.height,
    baseline: root.baseline,
    commands,
  })
}
