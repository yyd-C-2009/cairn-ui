// Independent tests for C10 math layout with fixed glyph metrics.

///|
fn close_math(a : Double, b : Double) -> Bool {
  (a - b).abs() <= 0.0001
}

///|
test "fraction, superscript and nested layout geometry" {
  let fm = @mocks.FixedMeasure::default()
  let m : &@c.Measure = fm
  let frac = MathExpr::Fraction(MathExpr::Glyph("a"), MathExpr::Glyph("b"))
  let box = match layout_math(frac, 16.0, 1.0, m) {
    Ok(b) => b
    Err(e) => fail("fraction layout failed: " + e)
  }
  if !close_math(box.width, 6.4 + 4.0) {
    fail("fraction width wrong: \{box.width}")
  }
  if !close_math(box.height, 45.0) {
    fail("fraction height wrong: \{box.height}")
  }
  if !close_math(box.baseline, 22.5) {
    fail("fraction baseline wrong: \{box.baseline}")
  }
  let mut bars = 0
  for op in box.commands {
    match op {
      @c.DrawOp::Line(_, y1, _, y2, _, _) =>
        if close_math(y1, 22.0) && close_math(y2, 22.0) {
          bars = bars + 1
        }
      _ => ()
    }
  }
  if bars != 1 {
    fail("fraction bar not found")
  }
  let sup = MathExpr::Sup(MathExpr::Glyph("x"), MathExpr::Glyph("2"))
  let sb = match layout_math(sup, 16.0, 1.0, m) {
    Ok(b) => b
    Err(e) => fail("sup layout failed: " + e)
  }
  if !close_math(sb.width, 8.0 + 5.6) {
    fail("sup width wrong: \{sb.width}")
  }
  if !close_math(sb.baseline, 16.0) {
    fail("sup baseline wrong")
  }
  let sub = MathExpr::Sub(MathExpr::Glyph("x"), MathExpr::Glyph("i"))
  let subb = match layout_math(sub, 16.0, 1.0, m) {
    Ok(b) => b
    Err(e) => fail("sub layout failed: " + e)
  }
  if subb.height <= 20.0 || !close_math(subb.baseline, 16.0) {
    fail("sub metrics wrong")
  }
  let row = MathExpr::Row([
    MathExpr::Glyph("a"),
    MathExpr::Sup(MathExpr::Glyph("b"), MathExpr::Glyph("c")),
    MathExpr::Glyph("d"),
  ])
  let rb = match layout_math(row, 16.0, 1.0, m) {
    Ok(b) => b
    Err(e) => fail("row failed: " + e)
  }
  if rb.commands.length() < 3 || rb.baseline < 16.0 {
    fail("nested row output wrong")
  }
}

///|
test "empty nodes, depth limit and DPI scale reproducibility" {
  let fm = @mocks.FixedMeasure::default()
  let m : &@c.Measure = fm
  let empty = match layout_math(MathExpr::Empty, 16.0, 1.0, m) {
    Ok(b) => b
    Err(_) => fail("empty failed")
  }
  if empty.width != 0.0 || empty.height != 0.0 || empty.commands.length() != 0 {
    fail("empty box should be zero")
  }
  let mut deep = MathExpr::Glyph("x")
  let mut i = 0
  while i < 34 {
    deep = MathExpr::Sup(deep, MathExpr::Glyph("1"))
    i = i + 1
  }
  match layout_math(deep, 16.0, 1.0, m) {
    Err(_) => ()
    Ok(_) => fail("depth limit not enforced")
  }
  let mut ok_depth = MathExpr::Glyph("x")
  let mut j = 0
  while j < 5 {
    ok_depth = MathExpr::Sup(ok_depth, MathExpr::Glyph("1"))
    j = j + 1
  }
  match layout_math(ok_depth, 16.0, 1.0, m) {
    Ok(_) => ()
    Err(_) => fail("valid depth rejected")
  }
  let expr = MathExpr::Row([MathExpr::Glyph("a"), MathExpr::Glyph("b")])
  let b1 = match layout_math(expr, 16.0, 1.0, m) {
    Ok(b) => b
    Err(_) => fail("scale1 failed")
  }
  let b2 = match layout_math(expr, 16.0, 2.0, m) {
    Ok(b) => b
    Err(_) => fail("scale2 failed")
  }
  if !close_math(b2.width, b1.width * 2.0) || !close_math(b2.height, b1.height * 2.0) ||
    !close_math(b2.baseline, b1.baseline * 2.0) {
    fail("DPI scale geometry not linear")
  }
  match layout_math(MathExpr::Glyph("a"), 0.0, 1.0, m) {
    Err(_) => ()
    Ok(_) => fail("zero font size accepted")
  }
}
