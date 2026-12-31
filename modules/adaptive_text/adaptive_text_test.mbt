///|
test "DirectWrite line metric newline semantics used by adapter" {
  let engine = match @directwrite.TextEngine::new() {
    Ok(e) => e
    Err(e) => fail(e)
  }
  defer engine.close()
  let cases : Array[(String, Int32, Int32, Int32)] = [
    ("line1\nline2", 2, 6, 1),
    ("a\r\nb", 2, 3, 2),
    ("a😀b", 1, 4, 0),
  ]
  for c in cases {
    let (text, expected_lines, first_len, first_nl) = c
    let h = match engine.create_layout(text, 16.0, 200.0) {
      Ok(v) => v
      Err(e) => fail(e)
    }
    let metrics = match engine.layout_line_metrics_range(h, 0, 256) {
      Ok(v) => v
      Err(e) => fail(e)
    }
    if metrics.length() != expected_lines {
      fail("line count mismatch for \{text}: \{metrics.length()}")
    }
    if metrics[0].length != first_len || metrics[0].newline_length != first_nl {
      fail(
        "first line metrics mismatch: len=\{metrics[0].length} nl=\{metrics[0].newline_length}",
      )
    }
    if metrics[0].height <= 0.0 || metrics[0].baseline <= 0.0 {
      fail("line metrics must have positive height/baseline")
    }
    let _ = engine.release_layout(h)
  }
}
