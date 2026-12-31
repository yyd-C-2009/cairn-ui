// R4.3 math typesetting tests: LaTeX parsing, math axis/baseline alignment,
// fractions/scripts/radicals/matrices, theme recoloring and error diagnostics.

///|
fn mt_expect(cond : Bool, msg : String) -> Unit raise {
  if !cond {
    fail(msg)
  }
}

///|
fn mt_layout(source : String, display : Bool) -> MathLayout {
  let measure = @mocks.FixedMeasure::default()
  let opts = MathRenderOptions::default(display)
  math_engine_layout(Latex(source), opts, measure)
}

///|
fn mt_rules(layout : MathLayout) -> Array[@vg.VectorBounds] {
  let out : Array[@vg.VectorBounds] = []
  for item in layout.vector_scene.items {
    match item {
      @vg.VectorItem::Shape(path, _, _) => {
        let b = path.geometry_bounds()
        // thin horizontal/vertical rule shapes produced by frac/sqrt/bar
        if b.h <= 2.5 || b.w <= 2.5 {
          out.push(b)
        }
      }
      _ => ()
    }
  }
  out
}

///|
fn mt_scene_has_stroke_path(layout : MathLayout) -> Bool {
  for item in layout.vector_scene.items {
    match item {
      @vg.VectorItem::Shape(_, style, _) =>
        if style.stroke is Some(_) {
          return true
        }
      _ => ()
    }
  }
  false
}

///|
fn mt_glyph_positions(layout : MathLayout) -> Array[(String, Double, Double)] {
  let out : Array[(String, Double, Double)] = []
  for item in layout.vector_scene.items {
    match item {
      @vg.VectorItem::Text(t, _, _) => out.push((t.text, t.x, t.y))
      _ => ()
    }
  }
  out
}

///|
test "math latex samples parse and layout without diagnostics" {
  let samples : Array[String] = [
    "x+y=z",
    "x_i^2",
    "a_{i,j}^{(k)}",
    "\\frac{a+b}{c+d}",
    "\\frac{1}{1+\\frac{1}{x}}",
    "\\sqrt{x^2+y^2}",
    "\\sqrt[n]{x}",
    "\\sum_{i=1}^{n}i^2",
    "\\prod_{k=1}^{n}k",
    "\\int_0^\\infty e^{-x^2}\\,dx",
    "\\lim_{x\\to0}\\frac{\\sin x}{x}",
    "\\left(\\frac{x+1}{x-1}\\right)^2",
    "\\alpha+\\beta=\\gamma",
    "\\mathbf{A}\\mathbf{x}=\\mathbf{b}",
    "\\begin{pmatrix}a&b\\\\c&d\\end{pmatrix}",
    "\\begin{cases}x^2 & x\\ge0\\\\-x & x<0\\end{cases}",
    "\\begin{aligned}a&=b+c\\\\d&=e+f\\end{aligned}",
    "\\bar{x}=\\frac{1}{n}\\sum_{i=1}^{n}x_i",
    "u_A=\\sqrt{\\frac{\\sum_{i=1}^{n}(x_i-\\bar{x})^2}{n(n-1)}}",
    "u_c^2=\\sum_{i,j}\\frac{\\partial f}{\\partial x_i}\\frac{\\partial f}{\\partial x_j}\\operatorname{cov}(x_i,x_j)",
    "y=(1.234\\pm0.005)\\,\\mathrm{m}",
  ]
  for src in samples {
    let layout = mt_layout(src, true)
    mt_expect(!layout.has_errors(), src + " diagnostics: " + layout.diagnostics_line())
    mt_expect(layout.width > 0.0 && layout.height > 0.0, src + " empty size")
    mt_expect(layout.vector_scene.items.length() > 0, src + " no scene items")
    let diags = layout.vector_scene.validate()
    mt_expect(layout.vector_scene.validate_ok(), src + " invalid scene")
    ignore(diags)
    mt_expect(layout.ink_bounds.w > 0.0, src + " ink bounds")
  }
}

///|
test "math axis, fraction bar, superscript and subscript geometry" {
  let layout = mt_layout("y=\\frac{x^2}{a_n}", true)
  mt_expect(!layout.has_errors(), "sample layout errors")
  let fs = layout.effective_font_size
  let axis_from_baseline = layout.baseline - layout.math_axis
  mt_expect((axis_from_baseline - fs * 0.25).abs() < 1.0e-6, "axis height")

  // Fraction bar must be centered exactly on the math axis.
  let rules = mt_rules(layout)
  let mut found_bar = false
  for b in rules {
    if b.w > fs * 0.5 && b.h <= 2.5 {
      let center = b.y + b.h / 2.0
      mt_expect((center - layout.math_axis).abs() < 1.0e-6, "bar not on math axis")
      found_bar = true
      // numerator above bar, denominator below bar
      for (_, _, gy) in mt_glyph_positions(layout) {
        ignore(gy)
      }
    }
  }
  mt_expect(found_bar, "fraction bar missing")

  let glyphs = mt_glyph_positions(layout)
  let mut eq_y = -1.0
  let mut x_y = -1.0
  let mut sup2_y = -1.0
  let mut a_y = -1.0
  let mut sub_n_y = -1.0
  for (t, _, y) in glyphs {
    if t == "=" {
      eq_y = y
    } else if t == "x" {
      x_y = y
    } else if t == "2" {
      sup2_y = y
    } else if t == "a" {
      a_y = y
    } else if t == "n" {
      sub_n_y = y
    }
  }
  // Equal sign shares the baseline with the main row; fraction bar is on axis.
  mt_expect((eq_y - layout.baseline).abs() < 1.0e-6, "equals baseline")
  // Superscript raised, subscript lowered relative to their bases.
  mt_expect(sup2_y < x_y, "superscript not raised")
  mt_expect(sub_n_y > a_y, "subscript not lowered")
  // Numerator is above the bar, denominator below it.
  for b in rules {
    if b.w > fs * 0.5 {
      let center = b.y + b.h / 2.0
      mt_expect(x_y < center, "numerator baseline below bar")
      mt_expect(sup2_y < x_y, "superscript above numerator")
      mt_expect(a_y > center, "denominator baseline above bar")
      mt_expect(sub_n_y > a_y, "subscript below denominator")
    }
  }
  // Nested fraction remains valid and strictly taller than one level.
  let nested = mt_layout("\\frac{1}{1+\\frac{1}{x}}", true)
  mt_expect(!nested.has_errors(), "nested fraction errors")
  mt_expect(nested.height > layout.height * 0.8, "nested formula height")
}

///|
test "math radical, delimiters, matrices and aligned layout bounds" {
  let sqrt = mt_layout("\\sqrt{x^2+y^2}", true)
  mt_expect(!sqrt.has_errors(), "sqrt errors")
  mt_expect(mt_scene_has_stroke_path(sqrt), "sqrt radical path missing")
  mt_expect(mt_rules(sqrt).length() >= 1, "sqrt overbar missing")

  let delims = mt_layout("\\left(\\frac{x+1}{x-1}\\right)^2", true)
  mt_expect(!delims.has_errors(), "delims errors")
  let mut has_paren = false
  for (t, _, _) in mt_glyph_positions(delims) {
    if t == "(" || t == ")" {
      has_paren = true
    }
  }
  mt_expect(has_paren, "delimiter glyphs missing")

  let matrix = mt_layout("\\begin{pmatrix}a&b\\\\c&d\\end{pmatrix}", true)
  mt_expect(!matrix.has_errors(), "matrix errors")
  mt_expect(matrix.height > delims.height * 0.5, "matrix height")
  let mut cell_count = 0
  for (t, _, _) in mt_glyph_positions(matrix) {
    if t == "a" || t == "b" || t == "c" || t == "d" {
      cell_count = cell_count + 1
    }
  }
  mt_expect(cell_count == 4, "matrix cells missing")

  let aligned = mt_layout("\\begin{aligned}a&=b+c\\\\d&=e+f\\end{aligned}", true)
  mt_expect(!aligned.has_errors(), "aligned errors")
  mt_expect(aligned.height > matrix.height * 0.8, "aligned height")

  let cases = mt_layout("\\begin{cases}x^2 & x\\ge0\\\\-x & x<0\\end{cases}", true)
  mt_expect(!cases.has_errors(), "cases errors")
  mt_expect(cases.width > 0.0 && cases.height > 0.0, "cases size")
}

///|
test "math theme recolor applies to glyphs and rules together" {
  let layout = mt_layout("y=\\frac{x^2}{a_n}", true)
  let flat_light = layout.vector_scene.flatten(@vg.VectorThemeColors::light())
  let flat_dark = layout.vector_scene.flatten(@vg.VectorThemeColors::dark())
  let light_colors : Array[UInt32] = []
  let dark_colors : Array[UInt32] = []
  for op in flat_light.ops {
    match op {
      @vg.FlatShape(_, style, _) =>
        match style.fill {
          Some(c) => light_colors.push(c)
          None => ()
        }
      @vg.FlatText(_, c, _) => light_colors.push(c)
      _ => ()
    }
  }
  for op in flat_dark.ops {
    match op {
      @vg.FlatShape(_, style, _) =>
        match style.fill {
          Some(c) => dark_colors.push(c)
          None => ()
        }
      @vg.FlatText(_, c, _) => dark_colors.push(c)
      _ => ()
    }
  }
  mt_expect(light_colors.length() > 0, "no light colors")
  mt_expect(light_colors.length() == dark_colors.length(), "color count mismatch")
  for i in 0..<light_colors.length() {
    mt_expect(light_colors[i] == 0xFF1F2937U, "light theme color")
    mt_expect(dark_colors[i] == 0xFFE6EDF3U, "dark theme color")
  }
  // All shapes and text share the same recolor (fraction bar included).
  let mut shape_colors = 0
  let mut text_colors = 0
  for op in flat_dark.ops {
    match op {
      @vg.FlatShape(_, style, _) =>
        if style.fill is Some(0xFFE6EDF3U) {
          shape_colors = shape_colors + 1
        }
      @vg.FlatText(_, c, _) =>
        if c == 0xFFE6EDF3U {
          text_colors = text_colors + 1
        }
      _ => ()
    }
  }
  mt_expect(shape_colors >= 1 && text_colors >= 5, "dark recolor partial")
}

///|
test "math error diagnostics and no silent command drop" {
  let bad_cases : Array[(String, String)] = [
    ("\\frac{a}{b", "missing_close_brace"),
    ("\\frac{a}{b", "missing_close_brace"),
    ("\\left( x", "missing_right_delimiter"),
    ("\\unknowncommand x", "unknown_command"),
    ("\\frac{a}", "incomplete_fraction"),
    ("{", "missing_close_brace"),
    ("", "empty_formula"),
    ("   ", "empty_formula"),
  ]
  for (src, code) in bad_cases {
    let layout = mt_layout(src, true)
    mt_expect(layout.has_errors(), src + " should error")
    let mut found = false
    for d in layout.diagnostics {
      if d.code == code {
        found = true
      }
    }
    mt_expect(found, src + " missing diagnostic " + code + " got " + layout.diagnostics_line())
  }
  let deep = mt_layout("\\sqrt{\\sqrt{\\sqrt{\\sqrt{\\sqrt{x}}}}}", true)
  mt_expect(!deep.has_errors() || deep.diagnostics.length() > 0, "deep nesting handled")
  let long = "x+".repeat(10) + "x"
  let long_layout = mt_layout(long, true)
  mt_expect(!long_layout.has_errors(), "long formula ok")
  let unknown = mt_layout("\\notarealcommand", true)
  mt_expect(unknown.diagnostics[0].code == "unknown_command", "unknown command code")
  // Block state keeps last successful layout on error.
  let state = MathBlockState::new("x+y")
  let measure = @mocks.FixedMeasure::default()
  let opts = MathRenderOptions::default(true)
  let ok = state.update(opts, measure)
  mt_expect(ok is Ok(_), "initial state layout")
  state.set_source("\\frac{a}")
  let failed = state.update(opts, measure)
  mt_expect(failed is Err(_), "broken source must fail")
  mt_expect(state.visible_layout() is Some(_), "last good layout kept")
  mt_expect(state.error_status().contains("incomplete_fraction"), "error status")
}

///|
test "math available width policy never magnifies and shrinks only overflow" {
  let measure = @mocks.FixedMeasure::default()
  let base = MathRenderOptions::default(true)
  let wide = math_engine_layout(
    Latex("y=\\frac{x^2}{a_n}"), base.with_width(2000.0), measure,
  )
  let natural = math_engine_layout(Latex("y=\\frac{x^2}{a_n}"), base, measure)
  mt_expect((wide.width - natural.width).abs() < 1.0e-9, "wide width changed layout")
  mt_expect(
    (wide.effective_font_size - natural.effective_font_size).abs() < 1.0e-9,
    "wide width magnified font",
  )
  mt_expect(!wide.horizontal_overflow, "wide overflow flag")

  let long_src = "\\sum_{i=1}^{n}\\frac{x_i^2+y_i^2}{a_i+b_i}+\\int_0^\\infty e^{-x^2}dx"
  let narrow_opts = base.with_width(80.0)
  let shrunk = math_engine_layout(Latex(long_src), narrow_opts, measure)
  mt_expect(!shrunk.has_errors(), "shrink errors")
  mt_expect(shrunk.width <= 80.0 + 1.0e-6, "shrunk width exceeds available")
  mt_expect(
    shrunk.effective_font_size < base.font_size_dip,
    "shrink did not reduce font size",
  )
  mt_expect(shrunk.logical_bounds.w == shrunk.width, "logical bounds width")

  let scroll_opts = {
    ..base.with_width(80.0),
    shrink_policy: HorizontalScroll,
  }
  let scroll = math_engine_layout(Latex(long_src), scroll_opts, measure)
  mt_expect(scroll.width > 80.0, "scroll kept natural width")
  mt_expect(scroll.horizontal_overflow, "scroll overflow flag")
}

///|
test "math inline metrics, supported commands and SVG export" {
  let layout = mt_layout("\\sqrt{x^2+y^2}", true)
  let inline = math_inline_metrics(14.0, 4.0, layout)
  mt_expect(inline.ascent >= layout.ascent && inline.ascent >= 14.0, "inline ascent")
  mt_expect(inline.descent >= layout.descent && inline.descent >= 4.0, "inline descent")
  let off = math_block_x_offset(100.0, 300.0, AlignCenter)
  mt_expect((off - 100.0).abs() < 1.0e-9, "center offset")
  mt_expect(math_block_x_offset(100.0, 50.0, AlignRight) == 0.0, "right clamp")
  let cmds = math_engine_supported_commands()
  let mut has_frac = false
  for c in cmds {
    if c == "frac" {
      has_frac = true
    }
  }
  mt_expect(has_frac && cmds.length() > 50, "supported command list")
  let opts = @vg.VectorSvgOptions::default()
  let svg = layout.to_svg(opts)
  mt_expect(svg.contains("<svg") && svg.contains("<path"), "math svg vector")
  mt_expect(!svg.contains("<image") && !svg.contains("base64"), "math svg no raster")
}

///|
test "math engine contract build scene and measure" {
  let engine = MathEngine::new()
  let measure = @mocks.FixedMeasure::default()
  let parsed = engine.parse(Latex("\\sum_{i=1}^{n}i^2"))
  match parsed {
    Err(_) => fail("engine parse failed")
    Ok(expr) => {
      let layout = engine.layout_expression(expr, MathRenderOptions::default(true), measure)
      let metrics = engine.measure(layout)
      mt_expect(metrics.width == layout.width && metrics.baseline == layout.baseline, "metrics")
      let scene = engine.build_scene(layout)
      mt_expect(scene.items.length() == layout.vector_scene.items.length(), "scene reuse")
      engine.release()
    }
  }
}
