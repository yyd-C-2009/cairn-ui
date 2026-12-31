// TeX-style math box layout: math axis, baseline alignment, fraction rules,
// scripts, radicals, stretchy delimiters, big operators with limits, matrices
// and aligned environments. Layout emits a reusable VectorScene.

///|
priv enum MathDraw {
  MDText(String, Double, Double, Double, Bool, Bool)
  MDRule(Double, Double, Double, Double)
  MDPath(@vg.VectorPath, Double)
}

///|
priv struct MBox {
  width : Double
  ascent : Double
  descent : Double
  draws : Array[MathDraw]
}

///|
priv struct LaidOut {
  box : MBox
  cls : MathAtomClass
  limits_above : Bool
}

///|
fn math_mbox_empty() -> MBox {
  { width: 0.0, ascent: 0.0, descent: 0.0, draws: [] }
}

///|
fn math_laid_out_empty() -> LaidOut {
  { box: math_mbox_empty(), cls: AtomOrd, limits_above: false }
}

///|
fn math_style_scale(level : Int32) -> Double {
  match level {
    0 => 1.0
    1 => 1.0
    2 => 0.7
    _ => 0.5
  }
}

///|
fn math_frac_child_level(level : Int32) -> Int32 {
  if level == 0 {
    1
  } else {
    (level + 1).min(3)
  }
}

///|
fn math_script_child_level(level : Int32) -> Int32 {
  if level <= 1 {
    2
  } else {
    3
  }
}

///|
fn math_axis(fs : Double) -> Double {
  fs * 0.25
}

///|
fn math_rule_thickness(fs : Double) -> Double {
  (fs * 0.045).max(0.5)
}

///|
fn math_estimate_width(text : String, fs : Double) -> Double {
  let mut units = 0.0
  for c in text {
    let cp = c.to_int()
    units = units +
    (match cp {
      32 => 0.28
      105 | 108 | 106 => 0.28
      109 | 119 => 0.78
      102 | 116 | 114 => 0.36
      40 | 41 | 91 | 93 => 0.34
      43 | 45 | 61 | 60 | 62 => 0.58
      _ => 0.55
    })
  }
  units * fs
}

///|
fn math_measure_width(
  text : String,
  fs : Double,
  measure : &@c.Measure,
) -> Double {
  if text.length() == 0 {
    return 0.0
  }
  let limit = fs * (text.length().to_double() * 2.0 + 4.0)
  let m = measure.measure(text, fs, limit)
  if @vg.vg_finite(m.width) && m.width > 0.0 {
    m.width
  } else {
    math_estimate_width(text, fs)
  }
}

///|
fn math_shift_path(path : @vg.VectorPath, dx : Double, dy : Double) -> @vg.VectorPath {
  let out = @vg.VectorPath::new()
  for cmd in path.commands {
    match cmd {
      MoveTo(x, y) => out.move_to(x + dx, y + dy)
      LineTo(x, y) => out.line_to(x + dx, y + dy)
      QuadraticBezierTo(cx, cy, x, y) =>
        out.quad_to(cx + dx, cy + dy, x + dx, y + dy)
      CubicBezierTo(c1x, c1y, c2x, c2y, x, y) =>
        out.cubic_to(c1x + dx, c1y + dy, c2x + dx, c2y + dy, x + dx, y + dy)
      ArcTo(rx, ry, rot, large, sweep, x, y) =>
        out.arc_to(rx, ry, rot, large, sweep, x + dx, y + dy)
      ClosePath => out.close()
    }
  }
  out
}

///|
fn math_append_shifted(
  out : Array[MathDraw],
  draws : Array[MathDraw],
  dx : Double,
  dy : Double,
) -> Unit {
  for d in draws {
    out.push(
      match d {
        MDText(t, x, y, s, b, i) => MDText(t, x + dx, y + dy, s, b, i)
        MDRule(x, y, w, h) => MDRule(x + dx, y + dy, w, h)
        MDPath(p, sw) => MDPath(math_shift_path(p, dx, dy), sw)
      },
    )
  }
}

///|
fn math_make_text_box(
  text : String,
  fs : Double,
  style : MathFontStyle,
  family : String,
  measure : &@c.Measure,
) -> MBox {
  let width = math_measure_width(text, fs, measure)
  let bold = style is MathBold || style is MathBoldItalic
  let italic = style is MathItalic || style is MathBoldItalic
  // Text font line box proportions match DirectWrite's Segoe UI baseline.
  let ascent = fs * 0.78
  let descent = fs * 0.22
  {
    width,
    ascent,
    descent,
    draws: [MDText(text, 0.0, 0.0, fs, bold, italic)],
  }
}

///|
fn math_make_centered_glyph(
  text : String,
  fs : Double,
  center_y : Double,
  style : MathFontStyle,
  family : String,
  measure : &@c.Measure,
) -> MBox {
  let width = math_measure_width(text, fs, measure)
  let ascent = fs * 0.78
  let descent = fs * 0.22
  // Ink center of a glyph box is roughly ((descent-ascent)/2) above baseline.
  let ink_center = (descent - ascent) / 2.0
  let dy = center_y - ink_center
  let bold = style is MathBold || style is MathBoldItalic
  let italic = style is MathItalic || style is MathBoldItalic
  {
    width,
    ascent: ascent - dy,
    descent: descent + dy,
    draws: [MDText(text, 0.0, dy, fs, bold, italic)],
  }
}

///|
/// TeX inter-atom spacing table (in em) based on atom classes.
fn math_atom_spacing(prev : MathAtomClass, next : MathAtomClass) -> Double {
  match (prev, next) {
    (AtomOrd, AtomOp) | (AtomOp, AtomOrd) => 0.1667
    (AtomOrd, AtomBin) | (AtomClose, AtomBin) | (AtomInner, AtomBin) => 0.2222
    (AtomBin, AtomOrd) | (AtomBin, AtomOpen) | (AtomBin, AtomInner) => 0.2222
    (AtomOrd, AtomRel) | (AtomOp, AtomRel) | (AtomClose, AtomRel)
    | (AtomBin, AtomRel) | (AtomInner, AtomRel) => 0.2778
    (AtomRel, AtomOrd) | (AtomRel, AtomOpen) | (AtomRel, AtomInner) => 0.2778
    (AtomPunct, AtomOrd) | (AtomPunct, AtomOpen) => 0.1667
    (AtomOrd, AtomInner) | (AtomInner, AtomOrd) => 0.1667
    (AtomOp, AtomOpen) | (AtomOp, AtomInner) => 0.1667
    _ => 0.0
  }
}

///|
fn math_layout_row(
  items : Array[MathExprNode],
  level : Int32,
  fs_base : Double,
  display : Bool,
  options : MathRenderOptions,
  measure : &@c.Measure,
  forced : MathFontStyle?,
) -> LaidOut {
  let fs = fs_base * math_style_scale(level)
  let laid : Array[LaidOut] = []
  for item in items {
    laid.push(
      math_layout_node(item, level, fs_base, display, options, measure, forced),
    )
  }
  let draws : Array[MathDraw] = []
  let mut x = 0.0
  let mut ascent = 0.0
  let mut descent = 0.0
  let mut prev_cls : MathAtomClass? = None
  let mut count = 0
  for item in laid {
    match prev_cls {
      Some(pc) => {
        let space = math_atom_spacing(pc, item.cls) * fs
        x = x + space
      }
      None => ()
    }
    math_append_shifted(draws, item.box.draws, x, 0.0)
    x = x + item.box.width
    ascent = ascent.max(item.box.ascent)
    descent = descent.max(item.box.descent)
    prev_cls = Some(item.cls)
    count = count + 1
  }
  let width = x.max(0.0)
  {
    box: { width, ascent, descent, draws },
    cls: if count == 1 && laid.length() == 1 { laid[0].cls } else { AtomOrd },
    limits_above: false,
  }
}

///|
fn math_layout_frac(
  num : MathExprNode,
  den : MathExprNode,
  level : Int32,
  fs_base : Double,
  display : Bool,
  options : MathRenderOptions,
  measure : &@c.Measure,
  forced : MathFontStyle?,
) -> LaidOut {
  let fs = fs_base * math_style_scale(level)
  let child_level = math_frac_child_level(level)
  let num_lo = math_layout_node(num, child_level, fs_base, display, options, measure, forced)
  let den_lo = math_layout_node(den, child_level, fs_base, display, options, measure, forced)
  let axis = math_axis(fs)
  let thickness = math_rule_thickness(fs)
  let gap = fs * 0.12
  let side_pad = fs * 0.08
  let width = num_lo.box.width.max(den_lo.box.width) + side_pad * 2.0
  let num_dx = (width - num_lo.box.width) / 2.0
  let den_dx = (width - den_lo.box.width) / 2.0
  let num_baseline = -axis - thickness / 2.0 - gap - num_lo.box.descent
  let den_baseline = -axis + thickness / 2.0 + gap + den_lo.box.ascent
  let draws : Array[MathDraw] = []
  math_append_shifted(draws, num_lo.box.draws, num_dx, num_baseline)
  draws.push(MDRule(0.0, -axis - thickness / 2.0, width, thickness))
  math_append_shifted(draws, den_lo.box.draws, den_dx, den_baseline)
  let top = num_baseline - num_lo.box.ascent
  let bottom = den_baseline + den_lo.box.descent
  let ascent = -top
  let descent = bottom
  {
    box: { width, ascent, descent, draws },
    cls: AtomOrd,
    limits_above: false,
  }
}

///|
fn math_layout_sqrt(
  body : MathExprNode,
  index : MathExprNode?,
  level : Int32,
  fs_base : Double,
  display : Bool,
  options : MathRenderOptions,
  measure : &@c.Measure,
  forced : MathFontStyle?,
) -> LaidOut {
  let fs = fs_base * math_style_scale(level)
  // Radical content keeps the current style size (TeX cramped style).
  let body_lo = math_layout_node(body, level, fs_base, display, options, measure, forced)
  let content = body_lo.box
  let thickness = math_rule_thickness(fs)
  let gap = fs * 0.12
  let sign_width = fs * 0.55 + content.ascent * 0.06
  let pad_right = fs * 0.06
  let top_of_content = -content.ascent
  let bar_top = top_of_content - gap - thickness
  let bottom_y = content.descent
  // Radical sign polyline scaled to the content height.
  let sign = @vg.VectorPath::new()
  let mid_y = -content.ascent * 0.15 + content.descent * 0.25
  sign.move_to(0.0, mid_y)
  sign.line_to(sign_width * 0.22, mid_y - fs * 0.16)
  sign.line_to(sign_width * 0.46, bottom_y - fs * 0.02)
  sign.line_to(sign_width * 0.92, bar_top + thickness)
  let sign_stroke = (fs * 0.075).max(0.6)
  let draws : Array[MathDraw] = []
  // Optional root index at the upper-left.
  let mut index_width = 0.0
  let mut extra_ascent = 0.0
  match index {
    None => ()
    Some(idx) => {
      let idx_level = math_script_child_level(level)
      let idx_lo = math_layout_node(idx, idx_level, fs_base, display, options, measure, forced)
      let idx_baseline = bar_top + fs * 0.18
      math_append_shifted(draws, idx_lo.box.draws, 0.0, idx_baseline)
      index_width = idx_lo.box.width * 0.75
      extra_ascent = (-(idx_baseline - idx_lo.box.ascent) - (-bar_top)).max(0.0)
    }
  }
  let sign_x = index_width
  draws.push(MDPath(math_shift_path(sign, sign_x, 0.0), sign_stroke))
  let bar_x = sign_x + sign_width * 0.86
  let bar_w = (content.width + fs * 0.12).max(sign_width * 0.2)
  draws.push(MDRule(bar_x, bar_top, bar_w, thickness))
  let content_x = sign_x + sign_width + fs * 0.08
  math_append_shifted(draws, content.draws, content_x, 0.0)
  let width = content_x + content.width + pad_right
  let ascent = content.ascent + gap + thickness + extra_ascent
  let descent = content.descent
  {
    box: { width, ascent, descent, draws },
    cls: AtomOrd,
    limits_above: false,
  }
}

///|
fn math_layout_scripts(
  base_node : MathExprNode,
  sup : MathExprNode?,
  sub : MathExprNode?,
  level : Int32,
  fs_base : Double,
  display : Bool,
  options : MathRenderOptions,
  measure : &@c.Measure,
  forced : MathFontStyle?,
) -> LaidOut {
  let fs = fs_base * math_style_scale(level)
  let base_lo = math_layout_node(base_node, level, fs_base, display, options, measure, forced)
  let base = base_lo.box
  let script_level = math_script_child_level(level)
  let sup_lo = match sup {
    None => None
    Some(n) => Some(math_layout_node(n, script_level, fs_base, display, options, measure, forced))
  }
  let sub_lo = match sub {
    None => None
    Some(n) => Some(math_layout_node(n, script_level, fs_base, display, options, measure, forced))
  }
  let is_limits = base_lo.limits_above && level == 0
  if is_limits && (sup_lo is Some(_) || sub_lo is Some(_)) {
    // Limits centered above/below the base operator.
    let gap = fs * 0.16
    let mut width = base.width
    match sup_lo {
      Some(s) => width = width.max(s.box.width)
      None => ()
    }
    match sub_lo {
      Some(s) => width = width.max(s.box.width)
      None => ()
    }
    let draws : Array[MathDraw] = []
    math_append_shifted(draws, base.draws, (width - base.width) / 2.0, 0.0)
    let mut ascent = base.ascent
    let mut descent = base.descent
    match sup_lo {
      None => ()
      Some(s) => {
        let baseline = -base.ascent - gap - s.box.descent
        math_append_shifted(draws, s.box.draws, (width - s.box.width) / 2.0, baseline)
        ascent = (-(baseline - s.box.ascent)).max(ascent)
      }
    }
    match sub_lo {
      None => ()
      Some(s) => {
        let baseline = base.descent + gap + s.box.ascent
        math_append_shifted(draws, s.box.draws, (width - s.box.width) / 2.0, baseline)
        descent = (baseline + s.box.descent).max(descent)
      }
    }
    {
      box: { width, ascent, descent, draws },
      cls: base_lo.cls,
      limits_above: false,
    }
  } else {
    let mut sup_up = 0.0
    let mut sub_down = 0.0
    match sup_lo {
      None => ()
      Some(s) => {
        sup_up = (base.ascent * 0.55).max(fs * 0.42)
      }
    }
    match sub_lo {
      None => ()
      Some(s) => {
        sub_down = fs * 0.25 + (base.descent - fs * 0.22).max(0.0)
      }
    }
    // Resolve superscript/subscript collision by raising the superscript.
    match (sup_lo, sub_lo) {
      (Some(sup_box), Some(sub_box)) => {
        let sup_bottom = -sup_up + sup_box.box.descent
        let sub_top = sub_down - sub_box.box.ascent
        let gap = fs * 0.06
        if sup_bottom > sub_top - gap {
          sup_up = sup_up + (sup_bottom - (sub_top - gap))
        }
      }
      _ => ()
    }
    let gap_x = fs * 0.03
    let max_script_w = match (sup_lo, sub_lo) {
      (Some(s), Some(t)) => s.box.width.max(t.box.width)
      (Some(s), None) => s.box.width
      (None, Some(t)) => t.box.width
      (None, None) => 0.0
    }
    let width = base.width + gap_x + max_script_w
    let draws : Array[MathDraw] = []
    math_append_shifted(draws, base.draws, 0.0, 0.0)
    let mut ascent = base.ascent
    let mut descent = base.descent
    match sup_lo {
      None => ()
      Some(s) => {
        math_append_shifted(draws, s.box.draws, base.width + gap_x, -sup_up)
        ascent = ascent.max(sup_up + s.box.ascent)
        descent = descent.max(s.box.descent - sup_up)
      }
    }
    match sub_lo {
      None => ()
      Some(t) => {
        math_append_shifted(draws, t.box.draws, base.width + gap_x, sub_down)
        ascent = ascent.max(t.box.ascent - sub_down)
        descent = descent.max(sub_down + t.box.descent)
      }
    }
    {
      box: { width, ascent, descent, draws },
      cls: base_lo.cls,
      limits_above: false,
    }
  }
}

///|
fn math_make_delimiter(
  text : String,
  content_ascent : Double,
  content_descent : Double,
  fs : Double,
  family : String,
  measure : &@c.Measure,
) -> MBox {
  if text.length() == 0 {
    return math_mbox_empty()
  }
  let total = content_ascent + content_descent
  let delim_size = total.max(fs)
  let width = math_measure_width(text, delim_size, measure)
  let ascent_local = delim_size * 0.78
  let descent_local = delim_size * 0.22
  let content_center = (content_descent - content_ascent) / 2.0
  let dy = content_center + 0.28 * delim_size
  let ascent = ascent_local - dy
  let descent = dy + descent_local
  {
    width,
    ascent: ascent.max(0.0),
    descent: descent.max(0.0),
    draws: [MDText(text, 0.0, dy, delim_size, false, false)],
  }
}

///|
fn math_layout_left_right(
  open_delim : String,
  close_delim : String,
  inner : MathExprNode,
  level : Int32,
  fs_base : Double,
  display : Bool,
  options : MathRenderOptions,
  measure : &@c.Measure,
  forced : MathFontStyle?,
) -> LaidOut {
  let fs = fs_base * math_style_scale(level)
  let inner_lo = math_layout_node(inner, level, fs_base, display, options, measure, forced)
  let content = inner_lo.box
  let left = math_make_delimiter(
    open_delim, content.ascent, content.descent, fs, options.font_family, measure,
  )
  let right = math_make_delimiter(
    close_delim, content.ascent, content.descent, fs, options.font_family, measure,
  )
  let draws : Array[MathDraw] = []
  let mut x = 0.0
  math_append_shifted(draws, left.draws, x, 0.0)
  x = x + left.width
  math_append_shifted(draws, content.draws, x, 0.0)
  x = x + content.width
  math_append_shifted(draws, right.draws, x, 0.0)
  x = x + right.width
  let ascent = content.ascent.max(left.ascent).max(right.ascent)
  let descent = content.descent.max(left.descent).max(right.descent)
  {
    box: { width: x, ascent, descent, draws },
    cls: AtomOrd,
    limits_above: false,
  }
}

///|
fn math_layout_accent(
  name : String,
  body : MathExprNode,
  level : Int32,
  fs_base : Double,
  display : Bool,
  options : MathRenderOptions,
  measure : &@c.Measure,
  forced : MathFontStyle?,
  family : String,
) -> LaidOut {
  let fs = fs_base * math_style_scale(level)
  let body_lo = math_layout_node(body, level, fs_base, display, options, measure, forced)
  let content = body_lo.box
  let thickness = math_rule_thickness(fs)
  let gap = fs * 0.1
  let draws : Array[MathDraw] = []
  math_append_shifted(draws, content.draws, 0.0, 0.0)
  if name == "bar" || name == "overline" || name == "underline" {
    if name == "underline" {
      let y = content.descent + gap
      draws.push(MDRule(0.0, y, content.width, thickness))
      {
        box: {
          width: content.width,
          ascent: content.ascent,
          descent: content.descent + gap + thickness,
          draws,
        },
        cls: body_lo.cls,
        limits_above: false,
      }
    } else {
      let y = -content.ascent - gap - thickness
      draws.push(MDRule(0.0, y, content.width, thickness))
      {
        box: {
          width: content.width,
          ascent: content.ascent + gap + thickness,
          descent: content.descent,
          draws,
        },
        cls: body_lo.cls,
        limits_above: false,
      }
    }
  } else {
    let accent_char = match name {
      "hat" => "ˆ"
      "tilde" => "˜"
      "vec" => "→"
      "dot" => "˙"
      "ddot" => "¨"
      _ => "ˆ"
    }
    let accent_size = fs * 0.6
    let accent_w = math_measure_width(accent_char, accent_size, measure)
    let x = ((content.width - accent_w) / 2.0).max(0.0)
    let baseline = -content.ascent - gap - accent_size * 0.15
    draws.push(MDText(accent_char, x, baseline, accent_size, false, false))
    let top = baseline - accent_size * 0.78
    {
      box: {
        width: content.width.max(accent_w),
        ascent: (-top).max(content.ascent),
        descent: content.descent,
        draws,
      },
      cls: body_lo.cls,
      limits_above: false,
    }
  }
}

///|
fn math_layout_matrix(
  kind : MathMatrixKind,
  rows : Array[Array[MathExprNode]],
  level : Int32,
  fs_base : Double,
  display : Bool,
  options : MathRenderOptions,
  measure : &@c.Measure,
  forced : MathFontStyle?,
  family : String,
) -> LaidOut {
  let fs = fs_base * math_style_scale(level)
  let row_count = rows.length()
  if row_count == 0 {
    return math_laid_out_empty()
  }
  let mut col_count = 0
  for row in rows {
    col_count = col_count.max(row.length())
  }
  if col_count == 0 {
    return math_laid_out_empty()
  }
  let laid_rows : Array[Array[LaidOut]] = []
  let col_widths : Array[Double] = Array::make(col_count, 0.0)
  for row in rows {
    let laid_row : Array[LaidOut] = []
    for c in 0..<row.length() {
      let lo = math_layout_node(row[c], level, fs_base, display, options, measure, forced)
      col_widths[c] = col_widths[c].max(lo.box.width)
      laid_row.push(lo)
    }
    laid_rows.push(laid_row)
  }
  let col_gap = match kind {
    MatrixAligned => fs * 0.2778
    MatrixCases => fs * 1.0
    _ => fs * 0.6
  }
  let row_gap = fs * 0.35
  let mut total_w = 0.0
  for c in 0..<col_count {
    total_w = total_w + col_widths[c]
    if c + 1 < col_count {
      total_w = total_w + col_gap
    }
  }
  let total_w = total_w + fs * 0.2
  let pad_x = fs * 0.1
  let mut total_h = 0.0
  for r in 0..<laid_rows.length() {
    let mut row_ascent = 0.0
    let mut row_descent = 0.0
    for cell in laid_rows[r] {
      row_ascent = row_ascent.max(cell.box.ascent)
      row_descent = row_descent.max(cell.box.descent)
    }
    total_h = total_h + row_ascent + row_descent
    if r + 1 < laid_rows.length() {
      total_h = total_h + row_gap
    }
  }
  let axis = math_axis(fs)
  let top_y = -axis - total_h / 2.0
  let draws : Array[MathDraw] = []
  let mut y = top_y
  for r in 0..<laid_rows.length() {
    let laid_row = laid_rows[r]
    let mut row_ascent = 0.0
    let mut row_descent = 0.0
    for cell in laid_row {
      row_ascent = row_ascent.max(cell.box.ascent)
      row_descent = row_descent.max(cell.box.descent)
    }
    let baseline_y = y + row_ascent
    let mut col_x = pad_x
    for c in 0..<col_count {
      let cell = if c < laid_row.length() {
        Some(laid_row[c])
      } else {
        None
      }
      match cell {
        None => ()
        Some(lo) => {
          let align = match kind {
            MatrixCases => AlignLeft
            MatrixAligned =>
              if c % 2 == 0 {
                AlignRight
              } else {
                AlignLeft
              }
            _ => AlignCenter
          }
          let dx = match align {
            AlignLeft => col_x
            AlignCenter => col_x + (col_widths[c] - lo.box.width) / 2.0
            AlignRight => col_x + (col_widths[c] - lo.box.width)
          }
          math_append_shifted(draws, lo.box.draws, dx, baseline_y)
        }
      }
      col_x = col_x + col_widths[c] + col_gap
    }
    y = y + row_ascent + row_descent + row_gap
  }
  let matrix_box : MBox = {
    width: total_w,
    ascent: (-top_y).max(0.0),
    descent: (top_y + total_h).max(0.0),
    draws,
  }
  match kind {
    MatrixParen =>
      math_wrap_delimiters("(", ")", matrix_box, fs, family, measure)
    MatrixBracket =>
      math_wrap_delimiters("[", "]", matrix_box, fs, family, measure)
    MatrixCases =>
      math_wrap_delimiters("{", "", matrix_box, fs, family, measure)
    _ => {
      box: matrix_box,
      cls: AtomOrd,
      limits_above: false,
    }
  }
}

///|
fn math_wrap_delimiters(
  open_delim : String,
  close_delim : String,
  content : MBox,
  fs : Double,
  family : String,
  measure : &@c.Measure,
) -> LaidOut {
  let left = math_make_delimiter(
    open_delim, content.ascent, content.descent, fs, family, measure,
  )
  let right = math_make_delimiter(
    close_delim, content.ascent, content.descent, fs, family, measure,
  )
  let draws : Array[MathDraw] = []
  let mut x = 0.0
  math_append_shifted(draws, left.draws, x, 0.0)
  x = x + left.width
  math_append_shifted(draws, content.draws, x, 0.0)
  x = x + content.width
  math_append_shifted(draws, right.draws, x, 0.0)
  x = x + right.width
  {
    box: {
      width: x,
      ascent: content.ascent.max(left.ascent).max(right.ascent),
      descent: content.descent.max(left.descent).max(right.descent),
      draws,
    },
    cls: AtomOrd,
    limits_above: false,
  }
}

///|
fn math_layout_bigop(
  text : String,
  kind : MathBigOpKind,
  level : Int32,
  fs_base : Double,
  display : Bool,
  options : MathRenderOptions,
  measure : &@c.Measure,
  family : String,
) -> LaidOut {
  let fs = fs_base * math_style_scale(level)
  let axis = math_axis(fs)
  match kind {
    BigOperatorName | BigLim => {
      let bold = false
      let width = math_measure_width(text, fs, measure)
      let ascent = fs * 0.78
      let descent = fs * 0.22
      {
        box: {
          width,
          ascent,
          descent,
          draws: [MDText(text, 0.0, 0.0, fs, bold, false)],
        },
        cls: AtomOp,
        limits_above: kind is BigLim,
      }
    }
    BigIntegral => {
      let size = fs * 1.55
      let box = math_make_centered_glyph(text, size, -axis, MathRoman, family, measure)
      {
        box,
        cls: AtomOp,
        limits_above: false,
      }
    }
    BigSum | BigProd => {
      let size = if level == 0 { fs * 1.45 } else { fs * 1.2 }
      let box = math_make_centered_glyph(text, size, -axis, MathRoman, family, measure)
      {
        box,
        cls: AtomOp,
        limits_above: true,
      }
    }
    BigPlain => {
      let box = math_make_text_box(text, fs, MathRoman, family, measure)
      { box, cls: AtomOp, limits_above: false }
    }
  }
}

///|
fn math_layout_node(
  node : MathExprNode,
  level : Int32,
  fs_base : Double,
  display : Bool,
  options : MathRenderOptions,
  measure : &@c.Measure,
  forced : MathFontStyle?,
) -> LaidOut {
  let fs = fs_base * math_style_scale(level)
  match node {
    MathEmpty => math_laid_out_empty()
    MathRow(items) =>
      math_layout_row(items, level, fs_base, display, options, measure, forced)
    MathAtom(text, cls, style) => {
      let use_style = match forced {
        Some(f) => f
        None => style
      }
      let box = math_make_text_box(text, fs, use_style, options.font_family, measure)
      { box, cls, limits_above: false }
    }
    MathText(text) => {
      let box = math_make_text_box(text, fs, MathText, options.font_family, measure)
      { box, cls: AtomOrd, limits_above: false }
    }
    MathSpace(em) => {
      let w = em * fs
      {
        box: {
          width: w,
          ascent: 0.0,
          descent: 0.0,
          draws: [],
        },
        cls: AtomOrd,
        limits_above: false,
      }
    }
    MathFrac(num, den) =>
      math_layout_frac(num, den, level, fs_base, display, options, measure, forced)
    MathSqrt(body, index) =>
      math_layout_sqrt(body, index, level, fs_base, display, options, measure, forced)
    MathScripts(base, sup, sub) =>
      math_layout_scripts(base, sup, sub, level, fs_base, display, options, measure, forced)
    MathLeftRight(open_delim, close_delim, inner) =>
      math_layout_left_right(
        open_delim, close_delim, inner, level, fs_base, display, options, measure,
        forced,
      )
    MathStyle(style, child) =>
      math_layout_node(child, level, fs_base, display, options, measure, Some(style))
    MathAccent(name, body) =>
      math_layout_accent(
        name, body, level, fs_base, display, options, measure, forced,
        options.font_family,
      )
    MathMatrix(kind, rows) =>
      math_layout_matrix(
        kind, rows, level, fs_base, display, options, measure, forced,
        options.font_family,
      )
    MathBigOp(text, kind, _scale) =>
      math_layout_bigop(
        text, kind, level, fs_base, display, options, measure, options.font_family,
      )
  }
}

///|
fn math_build_scene_from_box(
  box : MBox,
  options : MathRenderOptions,
) -> @vg.VectorScene {
  let height = box.ascent + box.descent
  let scene = @vg.VectorScene::new(
    @vg.VectorViewport::new(0.0, 0.0, box.width, height),
  )
  let baseline = box.ascent
  for d in box.draws {
    match d {
      MDText(text, x, y, size, bold, italic) => {
        let t = @vg.VectorText::new(text, x, baseline + y, size)
        let vt = {
          ..t,
          font_family: options.font_family,
          bold,
          italic,
        }
        scene.add_text(vt, options.color, @vg.VectorTransform::identity())
      }
      MDRule(x, y, w, h) => {
        if w > 0.0 && h > 0.0 {
          let p = @vg.VectorPath::new()
          p.move_to(x, baseline + y)
          p.line_to(x + w, baseline + y)
          p.line_to(x + w, baseline + y + h)
          p.line_to(x, baseline + y + h)
          p.close()
          scene.add_shape(
            p,
            @vg.VectorStyle::fill_only(options.color),
            @vg.VectorTransform::identity(),
          )
        }
      }
      MDPath(path, stroke_width) => {
        let shifted = math_shift_path(path, 0.0, baseline)
        let style = if stroke_width > 0.0 {
          @vg.VectorStyle::stroke_only(options.color, stroke_width)
        } else {
          @vg.VectorStyle::fill_only(options.color)
        }
        scene.add_shape(shifted, style, @vg.VectorTransform::identity())
      }
    }
  }
  scene
}

///|
fn math_error_layout(
  source : String,
  diagnostics : Array[MathDiagnostic],
  options : MathRenderOptions,
) -> MathLayout {
  ignore(source)
  let scene = @vg.VectorScene::new(@vg.VectorViewport::new(0.0, 0.0, 1.0, 1.0))
  {
    width: 0.0,
    height: 0.0,
    ascent: 0.0,
    descent: 0.0,
    baseline: 0.0,
    math_axis: 0.0,
    ink_bounds: @vg.VectorBounds::empty(),
    logical_bounds: @vg.VectorBounds::empty(),
    vector_scene: scene,
    diagnostics,
    horizontal_overflow: false,
    effective_font_size: options.font_size_dip * options.layout_scale,
  }
}

///|
fn math_layout_expr_once(
  root : MathExprNode,
  options : MathRenderOptions,
  scale : Double,
  measure : &@c.Measure,
) -> MathLayout {
  let fs_base = options.font_size_dip * scale
  let level = if options.display_style {
    0
  } else {
    1
  }
  let lo = math_layout_node(
    root, level, fs_base, options.display_style, options, measure, None,
  )
  let box = lo.box
  let scene = math_build_scene_from_box(box, options)
  let width = box.width
  let height = box.ascent + box.descent
  let diagnostics : Array[MathDiagnostic] = []
  {
    width,
    height,
    ascent: box.ascent,
    descent: box.descent,
    baseline: box.ascent,
    math_axis: box.ascent - math_axis(fs_base),
    ink_bounds: scene.ink_bounds(),
    logical_bounds: @vg.VectorBounds::from_rect(0.0, 0.0, width, height),
    vector_scene: scene,
    diagnostics,
    horizontal_overflow: false,
    effective_font_size: fs_base,
  }
}

///|
fn math_layout_parsed(
  expr : MathExpression,
  options : MathRenderOptions,
  measure : &@c.Measure,
) -> MathLayout {
  if !@vg.vg_finite(options.font_size_dip) || options.font_size_dip <= 0.0 {
    return math_error_layout(
      expr.source,
      [
        {
          code: "invalid_font_size",
          message: "font_size_dip must be finite and positive",
          offset: 0,
        },
      ],
      options,
    )
  }
  if !@vg.vg_finite(options.layout_scale) || options.layout_scale <= 0.0 {
    return math_error_layout(
      expr.source,
      [
        {
          code: "invalid_layout_scale",
          message: "layout_scale must be finite and positive",
          offset: 0,
        },
      ],
      options,
    )
  }
  let natural = math_layout_expr_once(expr.root, options, options.layout_scale, measure)
  match options.available_width_dip {
    None => natural
    Some(avail) =>
      if !@vg.vg_finite(avail) || avail <= 0.0 {
        math_error_layout(
          expr.source,
          [
            {
              code: "invalid_available_width",
              message: "available_width_dip must be finite and positive",
              offset: 0,
            },
          ],
          options,
        )
      } else if natural.width <= avail || options.shrink_policy is HorizontalScroll {
        let overflow = natural.width > avail
        { ..natural, horizontal_overflow: overflow }
      } else {
        let shrink = avail / natural.width
        let scaled_scale = options.layout_scale * shrink
        let shrunk = math_layout_expr_once(expr.root, options, scaled_scale, measure)
        { ..shrunk, effective_font_size: options.font_size_dip * scaled_scale }
      }
  }
}

///|
/// Engine decoupled from any third-party typesetter. A future MicroTeX/MathJax
/// backend can replace the layout implementation behind these contracts.
pub struct MathEngine {
  priv version : Int32
}

///|
pub fn MathEngine::new() -> MathEngine {
  { version: 430 }
}

///|
pub fn MathEngine::version(self : MathEngine) -> Int32 {
  self.version
}

///|
pub fn MathEngine::supported_commands(self : MathEngine) -> Array[String] {
  math_supported_commands()
}

///|
pub fn MathEngine::parse(
  self : MathEngine,
  source : MathSource,
) -> Result[MathExpression, Array[MathDiagnostic]] {
  match source {
    Latex(text) => math_parse_latex(text, 32, 65536)
    Ast(root) => Ok({ root, source: "" })
  }
}

///|
pub fn MathEngine::layout(
  self : MathEngine,
  source : MathSource,
  options : MathRenderOptions,
  measure : &@c.Measure,
) -> MathLayout {
  ignore(self)
  match source {
    Latex(text) => {
      match
        math_parse_latex(
          text, options.max_nesting_depth, options.max_source_length,
        ) {
        Err(diags) => math_error_layout(text, diags, options)
        Ok(expr) => math_layout_parsed(expr, options, measure)
      }
    }
    Ast(root) => math_layout_parsed({ root, source: "" }, options, measure)
  }
}

///|
pub fn MathEngine::layout_expression(
  self : MathEngine,
  expr : MathExpression,
  options : MathRenderOptions,
  measure : &@c.Measure,
) -> MathLayout {
  ignore(self)
  math_layout_parsed(expr, options, measure)
}

///|
pub fn MathEngine::measure(self : MathEngine, layout : MathLayout) -> MathMetrics {
  ignore(self)
  layout.metrics()
}

///|
pub fn MathEngine::build_scene(
  self : MathEngine,
  layout : MathLayout,
) -> @vg.VectorScene {
  ignore(self)
  layout.vector_scene
}

///|
pub fn MathEngine::release(self : MathEngine) -> Unit {
  ignore(self)
}

///|
pub fn math_engine_parse(source : MathSource) -> Result[MathExpression, Array[MathDiagnostic]] {
  MathEngine::new().parse(source)
}

///|
pub fn math_engine_layout(
  source : MathSource,
  options : MathRenderOptions,
  measure : &@c.Measure,
) -> MathLayout {
  MathEngine::new().layout(source, options, measure)
}

///|
pub fn math_engine_measure(layout : MathLayout) -> MathMetrics {
  layout.metrics()
}

///|
pub fn math_engine_build_scene(layout : MathLayout) -> @vg.VectorScene {
  layout.vector_scene
}

///|
pub fn math_engine_supported_commands() -> Array[String] {
  math_supported_commands()
}
