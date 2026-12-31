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
///|
test "audit row" {
  let fm = @mocks.FixedMeasure::default()
  let m : &@c.Measure = fm
  let a = MathExpr::Glyph("a")
  let f = MathExpr::Fraction(a,a)
  let box = match layout_math(MathExpr::Row([a,f]),16.0,1.0,m) {
    Ok(b) => b
    Err(e) => fail(e)
  }
  match box.commands[0] {
    @c.DrawOp::Text(_,rect,_,_) => if rect.y < 0.0 { fail("y=\{rect.y}") }
    _ => fail("unexpected")
  }
}

///|
struct CountingMathMeasure {
  calls : Array[Int32]
}

///|
fn CountingMathMeasure::new() -> CountingMathMeasure {
  { calls: [0] }
}

///|
pub impl @c.Measure for CountingMathMeasure with fn measure(self, text, size, limit) {
  self.calls[0] = self.calls[0] + 1
  let scale = size / 16.0
  let raw_w = @c.r3_utf16_len(text).to_double() * 8.0 * scale
  let w = if limit > 0.0 && raw_w > limit { limit } else { raw_w }
  let lines = if text.length() == 0 { 0 } else { 1 }
  {
    width: w,
    height: (size * 1.25).max(20.0) * lines.to_double(),
    baseline: size,
    lines,
  }
}

///|
fn math_check_bounds(label : String, box : MathBox) -> Unit raise {
  for op in box.commands {
    match op {
      @c.DrawOp::Text(_, r, _, _) =>
        if r.x < -0.0001 || r.y < -0.0001 ||
          r.x + r.w > box.width + 0.0001 || r.y + r.h > box.height + 0.0001 {
          fail(
            "\{label} text rect outside box: x=\{r.x} y=\{r.y} w=\{r.w} h=\{r.h} box=\{box.width}x\{box.height}",
          )
        }
      @c.DrawOp::Line(x1, y1, x2, y2, _, _) =>
        if x1 < -0.0001 || x2 > box.width + 0.0001 || y1 < -0.0001 ||
          y1 > box.height + 0.0001 || y2 < -0.0001 || y2 > box.height + 0.0001 {
          fail("\{label} line outside box")
        }
      _ => ()
    }
  }
}

///|
test "row baseline alignment forward/reverse, empty row and two-pass emission" {
  let cm = CountingMathMeasure::new()
  let m : &@c.Measure = cm
  let a = MathExpr::Glyph("a")
  let f = MathExpr::Fraction(a, a)
  let forward = match layout_math(MathExpr::Row([a, f]), 16.0, 1.0, m) {
    Ok(b) => b
    Err(e) => fail(e)
  }
  let reverse = match layout_math(MathExpr::Row([f, a]), 16.0, 1.0, m) {
    Ok(b) => b
    Err(e) => fail(e)
  }
  // Fraction baseline 22.5, glyph baseline 16 => row baseline 22.5.
  if !close_math(forward.baseline, 22.5) || !close_math(forward.height, 45.0) ||
    !close_math(reverse.baseline, 22.5) || !close_math(reverse.height, 45.0) {
    fail("row baseline/height wrong")
  }
  // First forward command is glyph shifted down by 22.5-16=6.5.
  match forward.commands[0] {
    @c.DrawOp::Text(_, r, _, _) =>
      if !close_math(r.x, 0.0) || !close_math(r.y, 6.5) {
        fail("forward row glyph offset wrong: x=\{r.x} y=\{r.y}")
      }
    _ => fail("unexpected first op")
  }
  // Reverse starts with fraction numerator at y=0; no negative offsets.
  math_check_bounds("forward", forward)
  math_check_bounds("reverse", reverse)
  let empty_row = match layout_math(MathExpr::Row([]), 16.0, 1.0, m) {
    Ok(b) => b
    Err(e) => fail(e)
  }
  if empty_row.width != 0.0 || empty_row.height != 0.0 ||
    empty_row.baseline != 0.0 || empty_row.commands.length() != 0 {
    fail("empty row should be zero box")
  }
  // Mixed sup/sub/fraction/nested; each glyph measured exactly once and each
  // logical leaf emits exactly one command (no subtree duplication).
  let expr = MathExpr::Row([
    MathExpr::Sup(MathExpr::Glyph("x"), MathExpr::Glyph("2")),
    MathExpr::Sub(MathExpr::Glyph("y"), MathExpr::Sub(MathExpr::Glyph("i"), MathExpr::Glyph("j"))),
    MathExpr::Fraction(MathExpr::Glyph("a"), MathExpr::Row([MathExpr::Glyph("b"), MathExpr::Glyph("c")])),
    MathExpr::Empty,
  ])
  let before = cm.calls[0]
  let box = match layout_math(expr, 16.0, 1.0, m) {
    Ok(b) => b
    Err(e) => fail(e)
  }
  // Actual glyph count: x,2,y,i,j,a,b,c = 8 glyphs; one fraction Line.
  let measured = cm.calls[0] - before
  if measured != 8 {
    fail("glyph measure count not once per glyph: \{measured}")
  }
  if box.commands.length() != 9 {
    fail("command count should be 8 text + 1 line: \{box.commands.length()}")
  }
  math_check_bounds("mixed", box)
  // DPI scale keeps bounds valid too.
  let scaled = match layout_math(expr, 16.0, 2.0, m) {
    Ok(b) => b
    Err(e) => fail(e)
  }
  math_check_bounds("scaled", scaled)
}
