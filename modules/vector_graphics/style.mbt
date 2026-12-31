// R4.3 vector paint model: brushes with theme/currentColor semantics,
// stroke descriptions, opacity and diagnostics.

///|
#derive(Eq, Debug)
pub(all) enum VectorDiagnosticSeverity {
  Warning
  Error
}

///|
#derive(Eq, Debug)
pub(all) struct VectorDiagnostic {
  code : String
  message : String
  severity : VectorDiagnosticSeverity
}

///|
pub fn VectorDiagnostic::is_error(self : VectorDiagnostic) -> Bool {
  self.severity is VectorDiagnosticSeverity::Error
}

///|
pub fn VectorDiagnostic::to_string(self : VectorDiagnostic) -> String {
  let level = match self.severity {
    Warning => "warning"
    Error => "error"
  }
  "\{level}:\{self.code}: \{self.message}"
}

///|
/// Theme color resolution for symbolic brushes. `current_color` is the
/// inherited `currentColor` value (SVG); when unset it defaults to
/// `foreground`.
pub(all) struct VectorThemeColors {
  foreground : UInt32
  secondary : UInt32
  background : UInt32
  current_color : UInt32?
}

///|
pub fn VectorThemeColors::light() -> VectorThemeColors {
  {
    foreground: 0xFF1F2937U,
    secondary: 0xFF556070U,
    background: 0xFFFFFFFFU,
    current_color: None,
  }
}

///|
pub fn VectorThemeColors::dark() -> VectorThemeColors {
  {
    foreground: 0xFFE6EDF3U,
    secondary: 0xFF9AA7B8U,
    background: 0xFF101418U,
    current_color: None,
  }
}

///|
pub fn VectorThemeColors::with_current(
  self : VectorThemeColors,
  color : UInt32,
) -> VectorThemeColors {
  { ..self, current_color: Some(color) }
}

///|
/// Symbolic or explicit color. Math formulas default to ThemeForeground;
/// document SVG artwork keeps explicit colors; CurrentColor is inherited from
/// the scene/theme current color.
#derive(Eq, Debug)
pub(all) enum VectorBrush {
  ExplicitColor(UInt32)
  CurrentColor
  ThemeForeground
  ThemeSecondary
  Transparent
}

///|
pub fn VectorBrush::resolve(
  self : VectorBrush,
  theme : VectorThemeColors,
) -> UInt32? {
  match self {
    ExplicitColor(c) => Some(c)
    CurrentColor =>
      Some(match theme.current_color {
        Some(c) => c
        None => theme.foreground
      })
    ThemeForeground => Some(theme.foreground)
    ThemeSecondary => Some(theme.secondary)
    Transparent => None
  }
}

///|
pub fn vector_apply_opacity(argb : UInt32, opacity : Double) -> UInt32 {
  if !vg_finite(opacity) || opacity <= 0.0 {
    return 0U
  }
  let clamped = opacity.min(1.0)
  let a = ((argb >> 24) & 0xFFU).to_double() * clamped
  let alpha = (a + 0.5).to_int().max(0).min(255).reinterpret_as_uint()
  (argb & 0x00FFFFFFU) | (alpha << 24)
}

///|
#derive(Eq, Debug)
pub(all) enum VectorLineCap {
  ButtCap
  RoundCap
  SquareCap
}

///|
#derive(Eq, Debug)
pub(all) enum VectorLineJoin {
  MiterJoin
  RoundJoin
  BevelJoin
}

///|
pub(all) struct VectorStroke {
  width : Double
  cap : VectorLineCap
  join : VectorLineJoin
  miter_limit : Double
  dash : Array[Double]
  dash_offset : Double
}

///|
pub fn VectorStroke::default() -> VectorStroke {
  {
    width: 1.0,
    cap: ButtCap,
    join: MiterJoin,
    miter_limit: 4.0,
    dash: [],
    dash_offset: 0.0,
  }
}

///|
pub fn VectorStroke::width(width : Double) -> VectorStroke {
  { ..VectorStroke::default(), width }
}

///|
pub(all) struct VectorStyle {
  fill : VectorBrush?
  stroke : VectorBrush?
  stroke_style : VectorStroke
  opacity : Double
  fill_rule : VectorFillRule
}

///|
pub fn VectorStyle::default() -> VectorStyle {
  {
    fill: Some(ExplicitColor(0xFF000000U)),
    stroke: None,
    stroke_style: VectorStroke::default(),
    opacity: 1.0,
    fill_rule: NonZero,
  }
}

///|
pub fn VectorStyle::fill_only(brush : VectorBrush) -> VectorStyle {
  { ..VectorStyle::default(), fill: Some(brush), stroke: None }
}

///|
pub fn VectorStyle::stroke_only(brush : VectorBrush, width : Double) -> VectorStyle {
  {
    ..VectorStyle::default(),
    fill: None,
    stroke: Some(brush),
    stroke_style: VectorStroke::width(width),
  }
}

///|
pub fn VectorStyle::validate(self : VectorStyle) -> Array[VectorDiagnostic] {
  let out : Array[VectorDiagnostic] = []
  if !vg_finite(self.opacity) || self.opacity < 0.0 || self.opacity > 1.0 {
    out.push({
      code: "invalid_opacity",
      message: "opacity must be finite and within [0,1]",
      severity: Error,
    })
  }
  let st = self.stroke_style
  if !vg_finite(st.width) || st.width < 0.0 {
    out.push({
      code: "invalid_stroke_width",
      message: "stroke width must be finite and non-negative",
      severity: Error,
    })
  }
  if !vg_finite(st.miter_limit) || st.miter_limit < 1.0 {
    out.push({
      code: "invalid_miter_limit",
      message: "miter limit must be finite and >= 1",
      severity: Error,
    })
  }
  if !vg_finite(st.dash_offset) {
    out.push({
      code: "invalid_dash_offset",
      message: "dash offset must be finite",
      severity: Error,
    })
  }
  let mut sum = 0.0
  for d in st.dash {
    if !vg_finite(d) || d < 0.0 {
      out.push({
        code: "invalid_dash_array",
        message: "dash entries must be finite and non-negative",
        severity: Error,
      })
      break
    }
    sum = sum + d
  }
  if st.dash.length() > 0 && sum <= 0.0 {
    out.push({
      code: "invalid_dash_array",
      message: "dash array sum must be positive",
      severity: Error,
    })
  }
  out
}

///|
/// Stroke bounds are reported separately from geometry bounds. A conservative
/// expansion by half the stroke width times the join factor is used.
pub fn VectorStyle::stroke_expansion(self : VectorStyle) -> Double {
  match self.stroke {
    None => 0.0
    Some(Transparent) => 0.0
    Some(_) => {
      let st = self.stroke_style
      let join_factor = match st.join {
        MiterJoin => st.miter_limit.min(4.0)
        _ => 1.0
      }
      (st.width / 2.0) * join_factor
    }
  }
}
