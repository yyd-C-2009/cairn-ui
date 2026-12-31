///|
test "wrapped LaTeX source retains all visual lines after resize" {
  let engine = match @directwrite.TextEngine::new() {
    Ok(e) => e
    Err(e) => fail(e)
  }
  defer engine.close()
  let text = "y=\\int " + "a".repeat(120)
  for width in [480.0, 140.0, 480.0] {
    let h = match engine.create_layout(text, 15.0, width) {
      Ok(v) => v
      Err(e) => fail(e)
    }
    let rows = match engine.layout_line_metrics(h, 256) {
      Ok(v) => v
      Err(e) => fail(e)
    }
    assert_true(rows.length() > 1)
    match engine.layout_line_metrics(h, 1) {
      Ok(first) => {
        assert_eq(first.length(), 1)
        assert_eq(first[0].length, rows[0].length)
        assert_true(first[0].baseline > 0.0)
      }
      Err(e) => fail(e)
    }
    let mut n = 0
    for row in rows {
      n += row.length
    }
    assert_eq(n, text.length())
    ignore(engine.release_layout(h))
  }
}
