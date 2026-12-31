// R4.3 math typesetting public contracts, decoupled from any third-party
// engine. Layout produces a reusable VectorScene; syntax errors are reported
// explicitly and never silently ignored.

///|
#derive(Eq, Debug)
pub(all) enum MathFontStyle {
  MathItalic
  MathRoman
  MathBold
  MathBoldItalic
  MathText
}

///|
#derive(Eq, Debug)
pub(all) enum MathAtomClass {
  AtomOrd
  AtomOp
  AtomBin
  AtomRel
  AtomOpen
  AtomClose
  AtomPunct
  AtomInner
}

///|
#derive(Eq, Debug)
pub(all) enum MathBigOpKind {
  BigSum
  BigProd
  BigIntegral
  BigLim
  BigOperatorName
  BigPlain
}

///|
#derive(Eq, Debug)
pub(all) enum MathMatrixKind {
  MatrixPlain
  MatrixParen
  MatrixBracket
  MatrixCases
  MatrixAligned
}

///|
pub(all) enum MathExprNode {
  MathEmpty
  MathRow(Array[MathExprNode])
  MathAtom(String, MathAtomClass, MathFontStyle)
  MathFrac(MathExprNode, MathExprNode)
  MathSqrt(MathExprNode, MathExprNode?)
  MathScripts(MathExprNode, MathExprNode?, MathExprNode?)
  MathLeftRight(String, String, MathExprNode)
  MathStyle(MathFontStyle, MathExprNode)
  MathAccent(String, MathExprNode)
  MathSpace(Double)
  MathMatrix(MathMatrixKind, Array[Array[MathExprNode]])
  MathText(String)
  MathBigOp(String, MathBigOpKind, Double)
}

///|
pub(all) struct MathExpression {
  root : MathExprNode
  source : String
}

///|
pub(all) enum MathSource {
  Latex(String)
  Ast(MathExprNode)
}

///|
#derive(Eq, Debug)
pub(all) enum MathShrinkPolicy {
  ShrinkToFit
  HorizontalScroll
}

///|
/// Named render configuration. Never conflate available_width with scale:
/// font_size_dip, layout_scale, available_width_dip, device_dpi, device_scale
/// and zoom each have one defined meaning.
pub(all) struct MathRenderOptions {
  font_size_dip : Double
  available_width_dip : Double?
  layout_scale : Double
  device_dpi : Double
  device_scale : Double
  zoom : Double
  display_style : Bool
  color : @vg.VectorBrush
  font_family : String
  shrink_policy : MathShrinkPolicy
  max_nesting_depth : Int32
  max_source_length : Int32
}

///|
pub fn MathRenderOptions::default(display_style : Bool) -> MathRenderOptions {
  {
    font_size_dip: 18.0,
    available_width_dip: None,
    layout_scale: 1.0,
    device_dpi: 96.0,
    device_scale: 1.0,
    zoom: 1.0,
    display_style,
    color: @vg.ThemeForeground,
    font_family: "Segoe UI",
    shrink_policy: ShrinkToFit,
    max_nesting_depth: 32,
    max_source_length: 65536,
  }
}

///|
pub fn MathRenderOptions::with_width(
  self : MathRenderOptions,
  width : Double,
) -> MathRenderOptions {
  { ..self, available_width_dip: Some(width) }
}

///|
pub(all) struct MathDiagnostic {
  code : String
  message : String
  offset : Int32
}

///|
pub fn MathDiagnostic::to_string(self : MathDiagnostic) -> String {
  "\{self.code}@\{self.offset}: \{self.message}"
}

///|
pub(all) struct MathMetrics {
  width : Double
  height : Double
  ascent : Double
  descent : Double
  baseline : Double
  math_axis : Double
}

///|
pub(all) struct MathLayout {
  width : Double
  height : Double
  ascent : Double
  descent : Double
  /// distance from layout top to baseline
  baseline : Double
  /// distance from layout top to the math axis line
  math_axis : Double
  ink_bounds : @vg.VectorBounds
  logical_bounds : @vg.VectorBounds
  vector_scene : @vg.VectorScene
  diagnostics : Array[MathDiagnostic]
  horizontal_overflow : Bool
  effective_font_size : Double
}

///|
pub fn MathLayout::metrics(self : MathLayout) -> MathMetrics {
  {
    width: self.width,
    height: self.height,
    ascent: self.ascent,
    descent: self.descent,
    baseline: self.baseline,
    math_axis: self.math_axis,
  }
}

///|
pub fn MathLayout::has_errors(self : MathLayout) -> Bool {
  self.diagnostics.length() > 0
}

///|
pub fn MathLayout::diagnostics_line(self : MathLayout) -> String {
  let sb = StringBuilder()
  for i, d in self.diagnostics {
    if i > 0 {
      sb.write_string("; ")
    }
    sb.write_string(d.to_string())
  }
  sb.to_string()
}

///|
pub fn MathLayout::to_svg(
  self : MathLayout,
  options : @vg.VectorSvgOptions,
) -> String {
  self.vector_scene.to_svg(options)
}

///|
pub(all) enum MathAlign {
  AlignLeft
  AlignCenter
  AlignRight
}

///|
/// Offset of a block formula inside an available width. Short formulas keep
/// their natural size and are only positioned, never magnified.
pub fn math_block_x_offset(
  layout_width : Double,
  available_width : Double,
  align : MathAlign,
) -> Double {
  match align {
    AlignLeft => 0.0
    AlignCenter => ((available_width - layout_width) / 2.0).max(0.0)
    AlignRight => (available_width - layout_width).max(0.0)
  }
}

///|
/// Inline math shares a text line: baselines coincide; line ascent/descent are
/// the maxima of text and math boxes.
pub(all) struct MathInlineMetrics {
  ascent : Double
  descent : Double
  height : Double
  baseline_shift : Double
}

///|
pub fn math_inline_metrics(
  text_ascent : Double,
  text_descent : Double,
  math : MathLayout,
) -> MathInlineMetrics {
  let ascent = text_ascent.max(math.ascent)
  let descent = text_descent.max(math.descent)
  {
    ascent,
    descent,
    height: ascent + descent,
    baseline_shift: 0.0,
  }
}

///|
/// Editable formula state: retains the last successful layout when new source
/// fails to parse/layout, while exposing the current diagnostics.
pub struct MathBlockState {
  mut source : String
  mut layout : MathLayout?
  mut diagnostics : Array[MathDiagnostic]
  mut last_good_layout : MathLayout?
}

///|
pub fn MathBlockState::new(source : String) -> MathBlockState {
  {
    source,
    layout: None,
    diagnostics: [],
    last_good_layout: None,
  }
}

///|
pub fn MathBlockState::set_source(self : MathBlockState, source : String) -> Unit {
  self.source = source
}

///|
/// Updates layout; on failure keeps `last_good_layout` intact.
pub fn MathBlockState::update(
  self : MathBlockState,
  options : MathRenderOptions,
  measure : &@c.Measure,
) -> Result[MathLayout, Array[MathDiagnostic]] {
  let layout = math_engine_layout(
    Latex(self.source),
    options,
    measure,
  )
  self.layout = Some(layout)
  self.diagnostics = layout.diagnostics
  if layout.has_errors() {
    Err(layout.diagnostics)
  } else {
    self.last_good_layout = Some(layout)
    Ok(layout)
  }
}

///|
pub fn MathBlockState::visible_layout(self : MathBlockState) -> MathLayout? {
  match self.layout {
    Some(l) =>
      if l.has_errors() {
        self.last_good_layout
      } else {
        Some(l)
      }
    None => self.last_good_layout
  }
}

///|
pub fn MathBlockState::error_status(self : MathBlockState) -> String {
  if self.diagnostics.length() == 0 {
    "ok"
  } else {
    "error: " + math_diagnostics_to_string(self.diagnostics)
  }
}
