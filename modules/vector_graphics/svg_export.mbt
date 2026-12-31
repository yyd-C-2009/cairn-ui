// R4.3 SVG export from VectorScene. Emits real vector paths/text (never an
// embedded raster image), supports viewBox, transforms, nested clip paths and
// explicit/theme colors.

///|
pub(all) struct VectorSvgOptions {
  include_background : Bool
  theme : VectorThemeColors
  precision : Int32
  title : String
}

///|
pub fn VectorSvgOptions::default() -> VectorSvgOptions {
  {
    include_background: false,
    theme: VectorThemeColors::light(),
    precision: 3,
    title: "",
  }
}

///|
fn svg_escape(s : String) -> String {
  let sb = StringBuilder::new()
  for c in s {
    match c.to_int() {
      38 => sb.write_string("&amp;")
      60 => sb.write_string("&lt;")
      62 => sb.write_string("&gt;")
      34 => sb.write_string("&quot;")
      39 => sb.write_string("&apos;")
      _ => sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
fn svg_num(v : Double, precision : Int32) -> String {
  if !vg_finite(v) {
    return "0"
  }
  let p = precision.max(0).min(9)
  let mut scale = 1.0
  for _ in 0..<p {
    scale = scale * 10.0
  }
  let bias = if v >= 0.0 { 0.5 } else { -0.5 }
  let scaled = (v * scale + bias).to_int().to_double() / scale
  let s = scaled.to_string()
  if s.contains(".") {
    let mut end = s.length()
    while end > 0 && s[end - 1] == '0' {
      end = end - 1
    }
    if end > 0 && s[end - 1] == '.' {
      end = end - 1
    }
    s[:end].to_string()
  } else {
    s
  }
}

///|
fn svg_hex_color(argb : UInt32) -> String {
  let r = ((argb >> 16) & 0xFFU).reinterpret_as_int()
  let g = ((argb >> 8) & 0xFFU).reinterpret_as_int()
  let b = (argb & 0xFFU).reinterpret_as_int()
  "#" + r.to_string(radix=16).pad_start(2, '0') +
  g.to_string(radix=16).pad_start(2, '0') +
  b.to_string(radix=16).pad_start(2, '0')
}

///|
fn svg_brush_attrs(
  brush : VectorBrush?,
  opacity : Double,
  theme : VectorThemeColors,
) -> (String, String) {
  match brush {
    None => ("none", "")
    Some(Transparent) => ("none", "")
    Some(CurrentColor) => ("currentColor", "")
    Some(b) =>
      match b.resolve(theme) {
        None => ("none", "")
        Some(argb) => {
          let a = ((argb >> 24) & 0xFFU).reinterpret_as_int()
          let hex = svg_hex_color(argb)
          let base_opacity = opacity.min(1.0).max(0.0)
          let total = (a.to_double() / 255.0) * base_opacity
          if total >= 0.999 {
            (hex, "")
          } else {
            (hex, svg_num(total, 3))
          }
        }
      }
  }
}

///|
fn svg_path_data(path : VectorPath, precision : Int32) -> String {
  let sb = StringBuilder::new()
  let mut first = true
  for cmd in path.commands {
    if !first {
      sb.write_char(' ')
    }
    first = false
    match cmd {
      MoveTo(x, y) => {
        sb.write_string("M ")
        sb.write_string(svg_num(x, precision))
        sb.write_char(' ')
        sb.write_string(svg_num(y, precision))
      }
      LineTo(x, y) => {
        sb.write_string("L ")
        sb.write_string(svg_num(x, precision))
        sb.write_char(' ')
        sb.write_string(svg_num(y, precision))
      }
      QuadraticBezierTo(cx, cy, x, y) => {
        sb.write_string("Q ")
        sb.write_string(svg_num(cx, precision))
        sb.write_char(' ')
        sb.write_string(svg_num(cy, precision))
        sb.write_char(' ')
        sb.write_string(svg_num(x, precision))
        sb.write_char(' ')
        sb.write_string(svg_num(y, precision))
      }
      CubicBezierTo(c1x, c1y, c2x, c2y, x, y) => {
        sb.write_string("C ")
        sb.write_string(svg_num(c1x, precision))
        sb.write_char(' ')
        sb.write_string(svg_num(c1y, precision))
        sb.write_char(' ')
        sb.write_string(svg_num(c2x, precision))
        sb.write_char(' ')
        sb.write_string(svg_num(c2y, precision))
        sb.write_char(' ')
        sb.write_string(svg_num(x, precision))
        sb.write_char(' ')
        sb.write_string(svg_num(y, precision))
      }
      ArcTo(rx, ry, rot, large, sweep, x, y) => {
        sb.write_string("A ")
        sb.write_string(svg_num(rx, precision))
        sb.write_char(' ')
        sb.write_string(svg_num(ry, precision))
        sb.write_char(' ')
        sb.write_string(svg_num(rot, precision))
        sb.write_char(' ')
        sb.write_string(if large { "1" } else { "0" })
        sb.write_char(' ')
        sb.write_string(if sweep { "1" } else { "0" })
        sb.write_char(' ')
        sb.write_string(svg_num(x, precision))
        sb.write_char(' ')
        sb.write_string(svg_num(y, precision))
      }
      ClosePath => sb.write_string("Z")
    }
  }
  sb.to_string()
}

///|
fn svg_transform_attr(t : VectorTransform, precision : Int32) -> String {
  if t.a == 1.0 && t.b == 0.0 && t.c == 0.0 && t.d == 1.0 && t.e == 0.0 && t.f == 0.0 {
    ""
  } else {
    " transform=\"matrix(" + svg_num(t.a, precision) + " " +
    svg_num(t.b, precision) + " " + svg_num(t.c, precision) + " " +
    svg_num(t.d, precision) + " " + svg_num(t.e, precision) + " " +
    svg_num(t.f, precision) + ")\""
  }
}

///|
priv struct SvgEmitState {
  sb : StringBuilder
  defs : StringBuilder
  mut clip_id : Int32
  options : VectorSvgOptions
}

///|
fn svg_emit_items(
  state : SvgEmitState,
  items : Array[VectorItem],
  indent : String,
) -> Unit {
  let opt = state.options
  for item in items {
    match item {
      Shape(path, style, transform) => {
        if !transform.is_finite() || transform.is_singular() {
          continue
        }
        let fill_val = svg_brush_attrs(style.fill, style.opacity, opt.theme)
        let stroke_val = svg_brush_attrs(style.stroke, style.opacity, opt.theme)
        if fill_val.0 == "none" && stroke_val.0 == "none" {
          continue
        }
        state.sb.write_string(indent)
        state.sb.write_string("<path d=\"")
        state.sb.write_string(svg_path_data(path, opt.precision))
        state.sb.write_string("\"")
        state.sb.write_string(svg_transform_attr(transform, opt.precision))
        state.sb.write_string(" fill=\"" + fill_val.0 + "\"")
        if fill_val.1 != "" {
          state.sb.write_string(" fill-opacity=\"" + fill_val.1 + "\"")
        }
        if stroke_val.0 != "none" {
          state.sb.write_string(" stroke=\"" + stroke_val.0 + "\"")
          if stroke_val.1 != "" {
            state.sb.write_string(" stroke-opacity=\"" + stroke_val.1 + "\"")
          }
          let st = style.stroke_style
          state.sb.write_string(
            " stroke-width=\"" + svg_num(st.width, opt.precision) + "\"",
          )
          let cap = match st.cap {
            ButtCap => "butt"
            RoundCap => "round"
            SquareCap => "square"
          }
          let join = match st.join {
            MiterJoin => "miter"
            RoundJoin => "round"
            BevelJoin => "bevel"
          }
          state.sb.write_string(" stroke-linecap=\"" + cap + "\"")
          state.sb.write_string(" stroke-linejoin=\"" + join + "\"")
          if join == "miter" {
            state.sb.write_string(
              " stroke-miterlimit=\"" + svg_num(st.miter_limit, opt.precision) + "\"",
            )
          }
          if st.dash.length() > 0 {
            state.sb.write_string(" stroke-dasharray=\"")
            for i, d in st.dash {
              if i > 0 {
                state.sb.write_char(' ')
              }
              state.sb.write_string(svg_num(d, opt.precision))
            }
            state.sb.write_string("\"")
            if st.dash_offset != 0.0 {
              state.sb.write_string(
                " stroke-dashoffset=\"" +
                svg_num(st.dash_offset, opt.precision) + "\"",
              )
            }
          }
        }
        state.sb.write_string("/>\n")
      }
      Group(children, transform, clip) => {
        if !transform.is_finite() || transform.is_singular() {
          continue
        }
        let mut clip_attr = ""
        match clip {
          None => ()
          Some(c) => {
            state.clip_id = state.clip_id + 1
            let id = "cairnClip\{state.clip_id}"
            let rule = match c.fill_rule {
              NonZero => "nonzero"
              EvenOdd => "evenodd"
            }
            state.defs.write_string(
              "<clipPath id=\"" + id + "\"><path d=\"" +
              svg_path_data(c.path, opt.precision) + "\" clip-rule=\"" + rule +
              "\"" + svg_transform_attr(c.transform, opt.precision) +
              "/></clipPath>\n",
            )
            clip_attr = " clip-path=\"url(#" + id + ")\""
          }
        }
        state.sb.write_string(indent + "<g")
        state.sb.write_string(svg_transform_attr(transform, opt.precision))
        state.sb.write_string(clip_attr)
        state.sb.write_string(">\n")
        svg_emit_items(state, children, indent + "  ")
        state.sb.write_string(indent + "</g>\n")
      }
      Text(t, brush, transform) => {
        if !transform.is_finite() || transform.is_singular() || t.text.length() == 0 {
          continue
        }
        let color_val = svg_brush_attrs(Some(brush), 1.0, opt.theme)
        if color_val.0 == "none" {
          continue
        }
        let anchor = match t.anchor {
          AnchorStart => "start"
          AnchorMiddle => "middle"
          AnchorEnd => "end"
        }
        state.sb.write_string(indent + "<text x=\"")
        state.sb.write_string(svg_num(t.x, opt.precision))
        state.sb.write_string("\" y=\"")
        state.sb.write_string(svg_num(t.y, opt.precision))
        state.sb.write_string("\" font-family=\"")
        state.sb.write_string(svg_escape(t.font_family))
        state.sb.write_string("\" font-size=\"")
        state.sb.write_string(svg_num(t.font_size, opt.precision))
        state.sb.write_string("\" fill=\"" + color_val.0 + "\"")
        if color_val.1 != "" {
          state.sb.write_string(" fill-opacity=\"" + color_val.1 + "\"")
        }
        if t.italic {
          state.sb.write_string(" font-style=\"italic\"")
        }
        if t.bold {
          state.sb.write_string(" font-weight=\"bold\"")
        }
        if anchor != "start" {
          state.sb.write_string(" text-anchor=\"" + anchor + "\"")
        }
        if t.letter_spacing != 0.0 {
          state.sb.write_string(
            " letter-spacing=\"" + svg_num(t.letter_spacing, opt.precision) + "\"",
          )
        }
        state.sb.write_string(svg_transform_attr(transform, opt.precision))
        state.sb.write_string(">")
        state.sb.write_string(svg_escape(t.text))
        state.sb.write_string("</text>\n")
      }
    }
  }
}

///|
/// Serializes the scene to a standalone vector SVG document. Paths remain
/// vector geometry; text is emitted as SVG text with the font family (no
/// raster embedding and no silent PNG fallback).
pub fn VectorScene::to_svg(
  self : VectorScene,
  options : VectorSvgOptions,
) -> String {
  let opt = options
  let vb = self.logical_bounds()
  let sb = StringBuilder::new()
  sb.write_string("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n")
  sb.write_string("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"")
  sb.write_string(svg_num(vb.x, opt.precision))
  sb.write_char(' ')
  sb.write_string(svg_num(vb.y, opt.precision))
  sb.write_char(' ')
  sb.write_string(svg_num(vb.w, opt.precision))
  sb.write_char(' ')
  sb.write_string(svg_num(vb.h, opt.precision))
  sb.write_string("\" width=\"")
  sb.write_string(svg_num(vb.w, opt.precision))
  sb.write_string("\" height=\"")
  sb.write_string(svg_num(vb.h, opt.precision))
  sb.write_string("\"")
  match opt.theme.current_color {
    Some(c) => sb.write_string(" color=\"" + svg_hex_color(c) + "\"")
    None => ()
  }
  sb.write_string(">\n")
  if opt.title != "" {
    sb.write_string("<title>" + svg_escape(opt.title) + "</title>\n")
  }
  let defs = StringBuilder::new()
  if opt.include_background {
    match self.background {
      None => ()
      Some(b) =>
        match svg_brush_attrs(Some(b), 1.0, opt.theme) {
          (val, alpha) =>
            if val != "none" {
              sb.write_string(
                "<rect x=\"" + svg_num(vb.x, opt.precision) + "\" y=\"" +
                svg_num(vb.y, opt.precision) + "\" width=\"" +
                svg_num(vb.w, opt.precision) + "\" height=\"" +
                svg_num(vb.h, opt.precision) + "\" fill=\"" + val + "\"",
              )
              if alpha != "" {
                sb.write_string(" fill-opacity=\"" + alpha + "\"")
              }
              sb.write_string("/>\n")
            }
        }
    }
  }
  let state : SvgEmitState = { sb, defs, clip_id: 0, options: opt }
  svg_emit_items(state, self.items, "  ")
  let defs_text = state.defs.to_string()
  if defs_text.length() > 0 {
    sb.write_string("  <defs>\n")
    for line in defs_text.split("\n") {
      if line.length() > 0 {
        sb.write_string("    " + line.to_string() + "\n")
      }
    }
    sb.write_string("  </defs>\n")
  }
  sb.write_string("</svg>\n")
  sb.to_string()
}
