// Static SVG import: XML tree -> VectorScene. Supports the documented minimal
// SVG subset (shapes, path commands, transforms, defs/use, clipPath, text,
// fill/stroke/opacity/currentColor) and rejects scripts, event handlers and
// external references with explicit diagnostics.

///|
pub(all) struct SvgDocument {
  scene : @vg.VectorScene
  preserve_aspect_ratio : String
  title : String
  diagnostics : Array[SvgDiagnostic]
}

///|
priv struct SvgStyle {
  fill : @vg.VectorBrush?
  stroke : @vg.VectorBrush?
  stroke_width : Double
  fill_rule : @vg.VectorFillRule
  cap : @vg.VectorLineCap
  join : @vg.VectorLineJoin
  miter : Double
  dash : Array[Double]
  dash_offset : Double
  opacity : Double
  color : UInt32?
  fill_opacity : Double
  stroke_opacity : Double
  font_family : String
  font_size : Double
  italic : Bool
  bold : Bool
  anchor : @vg.VectorTextAnchor
}

///|
fn svg_default_style() -> SvgStyle {
  {
    fill: Some(ExplicitColor(0xFF000000U)),
    stroke: None,
    stroke_width: 1.0,
    fill_rule: NonZero,
    cap: ButtCap,
    join: MiterJoin,
    miter: 4.0,
    dash: [],
    dash_offset: 0.0,
    opacity: 1.0,
    color: None,
    fill_opacity: 1.0,
    stroke_opacity: 1.0,
    font_family: "Segoe UI",
    font_size: 16.0,
    italic: false,
    bold: false,
    anchor: AnchorStart,
  }
}

///|
priv struct SvgBuildState {
  ids : Map[String, XNode]
  clip_paths : Map[String, XNode]
  diagnostics : Array[SvgDiagnostic]
  limits : SvgLimits
  mut commands_used : Int32
  mut use_expansions : Int32
  active_uses : Array[String]
}

///|
fn svg_error(state : SvgBuildState, code : String, message : String) -> Unit {
  state.diagnostics.push({ code, message })
}

///|
fn svg_hex_digit(cp : Int) -> Int? {
  if cp >= 48 && cp <= 57 {
    Some(cp - 48)
  } else if cp >= 65 && cp <= 70 {
    Some(cp - 55)
  } else if cp >= 97 && cp <= 102 {
    Some(cp - 87)
  } else {
    None
  }
}

///|
fn svg_parse_color(s : String) -> UInt32? {
  let text = s.trim().to_string()
  if text == "black" {
    return Some(0xFF000000U)
  }
  if text == "white" {
    return Some(0xFFFFFFFFU)
  }
  if text == "red" {
    return Some(0xFFFF0000U)
  }
  if text == "green" {
    return Some(0xFF008000U)
  }
  if text == "blue" {
    return Some(0xFF0000FFU)
  }
  if text == "gray" || text == "grey" {
    return Some(0xFF808080U)
  }
  if text == "silver" {
    return Some(0xFFC0C0C0U)
  }
  if text == "yellow" {
    return Some(0xFFFFFF00U)
  }
  if text == "orange" {
    return Some(0xFFFFA500U)
  }
  if text == "purple" {
    return Some(0xFF800080U)
  }
  if text == "navy" {
    return Some(0xFF000080U)
  }
  if text == "teal" {
    return Some(0xFF008080U)
  }
  if text == "complete" {
    return None
  }
  if text.length() > 1 && text[0] == '#' {
    let n = text.length()
    if n == 4 {
      let r = match svg_hex_digit(text[1].to_int()) {
        Some(v) => v * 17
        None => return None
      }
      let g = match svg_hex_digit(text[2].to_int()) {
        Some(v) => v * 17
        None => return None
      }
      let b = match svg_hex_digit(text[3].to_int()) {
        Some(v) => v * 17
        None => return None
      }
      return Some(
        0xFF000000U |
        (r.reinterpret_as_uint() << 16) |
        (g.reinterpret_as_uint() << 8) |
        b.reinterpret_as_uint(),
      )
    }
    if n == 7 || n == 9 {
      let vals : Array[Int] = []
      let mut i = 1
      while i + 1 < n {
        let hi = match svg_hex_digit(text[i].to_int()) {
          Some(v) => v
          None => return None
        }
        let lo = match svg_hex_digit(text[i + 1].to_int()) {
          Some(v) => v
          None => return None
        }
        vals.push(hi * 16 + lo)
        i = i + 2
      }
      let a = if vals.length() == 4 {
        vals[3]
      } else {
        255
      }
      return Some(
        (a.reinterpret_as_uint() << 24) |
        (vals[0].reinterpret_as_uint() << 16) |
        (vals[1].reinterpret_as_uint() << 8) |
        vals[2].reinterpret_as_uint(),
      )
    }
    return None
  }
  if text.has_prefix("rgb(") && text.has_suffix(")") {
    let inner = text[4:text.length() - 1].to_string()
    let parts = inner.split(",")
    if parts.length() == 3 {
      let vals : Array[Int] = []
      for p in parts {
        let t = p.trim().to_string()
        let n = match svg_parse_number_list(t) {
          Some(arr) =>
            if arr.length() == 1 {
              Some(arr[0].max(0.0).min(255.0).to_int())
            } else {
              None
            }
          None => None
        }
        match n {
          Some(v) => vals.push(v)
          None => return None
        }
      }
      return Some(
        0xFF000000U |
        (vals[0].reinterpret_as_uint() << 16) |
        (vals[1].reinterpret_as_uint() << 8) |
        vals[2].reinterpret_as_uint(),
      )
    }
  }
  None
}

///|
fn svg_parse_length(s : String) -> Double? {
  let t = s.trim().to_string()
  if t == "" {
    return None
  }
  let mut v = t
  if t.ends_with("px") {
    v = t[:t.length() - 2].to_string()
  } else if t.ends_with("pt") {
    match svg_parse_number_list(t[:t.length() - 2].to_string()) {
      Some(a) =>
        if a.length() == 1 {
          return Some(a[0] * 1.3333333333333333)
        } else {
          return None
        }
      None => return None
    }
  }
  match svg_parse_number_list(v) {
    Some(a) =>
      if a.length() == 1 {
        Some(a[0])
      } else {
        None
      }
    None => None
  }
}

///|
fn svg_parse_paint(
  value : String,
  style : SvgStyle,
  state : SvgBuildState,
) -> @vg.VectorBrush? {
  let v = value.trim().to_string()
  if v == "none" {
    None
  } else if v == "transparent" {
    Some(@vg.Transparent)
  } else if v == "currentColor" {
    match style.color {
      Some(c) => Some(ExplicitColor(c))
      None => Some(@vg.CurrentColor)
    }
  } else if v.has_prefix("url(") {
    svg_error(
      state,
      "unsupported_paint",
      "gradient/pattern paint is not supported: " + v,
    )
    style.fill
  } else {
    match svg_parse_color(v) {
      Some(c) => Some(ExplicitColor(c))
      None => {
        svg_error(state, "unsupported_color", "unsupported color: " + v)
        style.fill
      }
    }
  }
}

///|
fn svg_apply_property(
  style : SvgStyle,
  key : String,
  value : String,
  state : SvgBuildState,
) -> SvgStyle {
  let v = value.trim().to_string()
  match key {
    "fill" => {
      let b = svg_parse_paint(v, style, state)
      { ..style, fill: b }
    }
    "stroke" => {
      let b = svg_parse_paint(v, style, state)
      { ..style, stroke: b }
    }
    "stroke-width" =>
      match svg_parse_length(v) {
        Some(n) if n >= 0.0 => { ..style, stroke_width: n }
        _ => {
          svg_error(state, "invalid_length", "invalid stroke-width: " + v)
          style
        }
      }
    "fill-rule" =>
      match v {
        "nonzero" => { ..style, fill_rule: NonZero }
        "evenodd" => { ..style, fill_rule: EvenOdd }
        _ => {
          svg_error(state, "invalid_value", "invalid fill-rule: " + v)
          style
        }
      }
    "stroke-linecap" =>
      match v {
        "butt" => { ..style, cap: ButtCap }
        "round" => { ..style, cap: RoundCap }
        "square" => { ..style, cap: SquareCap }
        _ => style
      }
    "stroke-linejoin" =>
      match v {
        "miter" => { ..style, join: MiterJoin }
        "round" => { ..style, join: RoundJoin }
        "bevel" => { ..style, join: BevelJoin }
        _ => style
      }
    "stroke-miterlimit" =>
      match svg_parse_length(v) {
        Some(n) if n >= 1.0 => { ..style, miter: n }
        _ => style
      }
    "stroke-dasharray" =>
      if v == "none" {
        { ..style, dash: [] }
      } else {
        match svg_parse_number_list(v) {
          Some(a) =>
            if a.length() > 0 && a.length() % 2 == 1 {
              let doubled : Array[Double] = []
              for x in a {
                doubled.push(x)
              }
              for x in a {
                doubled.push(x)
              }
              { ..style, dash: doubled }
            } else {
              { ..style, dash: a }
            }
          None => style
        }
      }
    "stroke-dashoffset" =>
      match svg_parse_length(v) {
        Some(n) => { ..style, dash_offset: n }
        None => style
      }
    "opacity" =>
      match svg_parse_length(v) {
        Some(n) if n >= 0.0 && n <= 1.0 => { ..style, opacity: style.opacity * n }
        _ => style
      }
    "fill-opacity" =>
      match svg_parse_length(v) {
        Some(n) if n >= 0.0 && n <= 1.0 => { ..style, fill_opacity: n }
        _ => style
      }
    "stroke-opacity" =>
      match svg_parse_length(v) {
        Some(n) if n >= 0.0 && n <= 1.0 => { ..style, stroke_opacity: n }
        _ => style
      }
    "color" =>
      match svg_parse_color(v) {
        Some(c) => { ..style, color: Some(c) }
        None =>
          match v {
            "currentColor" => style
            _ => {
              svg_error(state, "unsupported_color", "unsupported color: " + v)
              style
            }
          }
      }
    "font-family" => { ..style, font_family: v }
    "font-size" =>
      match svg_parse_length(v) {
        Some(n) if n > 0.0 => { ..style, font_size: n }
        _ => style
      }
    "font-style" => { ..style, italic: v == "italic" || v == "oblique" }
    "font-weight" => { ..style, bold: v == "bold" || v == "700" || v == "600" }
    "text-anchor" =>
      match v {
        "middle" => { ..style, anchor: AnchorMiddle }
        "end" => { ..style, anchor: AnchorEnd }
        _ => { ..style, anchor: AnchorStart }
      }
    _ => style
  }
}

///|
fn svg_node_style(
  node : XNode,
  inherited : SvgStyle,
  state : SvgBuildState,
) -> SvgStyle {
  let mut style = inherited
  // presentation attributes
  for a in node.attrs {
    match a.0 {
      "fill" | "stroke" | "stroke-width" | "fill-rule" | "stroke-linecap"
      | "stroke-linejoin" | "stroke-miterlimit" | "stroke-dasharray"
      | "stroke-dashoffset" | "opacity" | "fill-opacity" | "stroke-opacity"
      | "color" | "font-family" | "font-size" | "font-style" | "font-weight"
      | "text-anchor" => style = svg_apply_property(style, a.0, a.1, state)
      _ => ()
    }
  }
  // inline style="prop:value;..."
  match xml_attribute(node, "style") {
    None => ()
    Some(css) =>
      for decl in css.split(";") {
        let d = decl.trim().to_string()
        if d.length() > 0 {
          match d.split_once(":") {
            Some((k, val)) =>
              style = svg_apply_property(
                style, k.trim().to_string(), val.trim().to_string(), state,
              )
            None => ()
          }
        }
      }
  }
  style
}

///|
fn svg_adjust_alpha(brush : @vg.VectorBrush?, factor : Double) -> @vg.VectorBrush? {
  match brush {
    None => None
    Some(ExplicitColor(c)) => Some(ExplicitColor(@vg.vector_apply_opacity(c, factor)))
    Some(b) => Some(b)
  }
}

///|
fn svg_vector_style(style : SvgStyle) -> @vg.VectorStyle {
  let fill = svg_adjust_alpha(style.fill, style.fill_opacity)
  let stroke = svg_adjust_alpha(style.stroke, style.stroke_opacity)
  {
    fill,
    stroke: if style.stroke_width > 0.0 {
      stroke
    } else {
      None
    },
    stroke_style: {
      width: style.stroke_width,
      cap: style.cap,
      join: style.join,
      miter_limit: style.miter,
      dash: style.dash,
      dash_offset: style.dash_offset,
    },
    opacity: style.opacity,
    fill_rule: style.fill_rule,
  }
}

///|
fn svg_node_transform(
  node : XNode,
  parent : @vg.VectorTransform,
  state : SvgBuildState,
) -> @vg.VectorTransform {
  match xml_attribute(node, "transform") {
    None => parent
    Some(t) =>
      match svg_parse_transform_str(t) {
        Ok(tr) => parent.mul(tr)
        Err(d) => {
          svg_error(state, d.code, d.message)
          parent
        }
      }
  }
}

///|
fn svg_circle_path(cx : Double, cy : Double, rx : Double, ry : Double) -> @vg.VectorPath {
  let p = @vg.VectorPath::new()
  if rx <= 0.0 || ry <= 0.0 {
    return p
  }
  p.move_to(cx + rx, cy)
  p.arc_to(rx, ry, 0.0, false, true, cx - rx, cy)
  p.arc_to(rx, ry, 0.0, false, true, cx + rx, cy)
  p.close()
  p
}

///|
fn svg_rect_path(
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  rx_in : Double,
  ry_in : Double,
) -> @vg.VectorPath {
  let p = @vg.VectorPath::new()
  if w <= 0.0 || h <= 0.0 {
    return p
  }
  let mut rx = rx_in.max(0.0)
  let mut ry = ry_in.max(0.0)
  if rx > w / 2.0 {
    rx = w / 2.0
  }
  if ry > h / 2.0 {
    ry = h / 2.0
  }
  if rx == 0.0 && ry > 0.0 {
    rx = ry
  }
  if ry == 0.0 && rx > 0.0 {
    ry = rx
  }
  if rx == 0.0 && ry == 0.0 {
    p.move_to(x, y)
    p.line_to(x + w, y)
    p.line_to(x + w, y + h)
    p.line_to(x, y + h)
    p.close()
    return p
  }
  p.move_to(x + rx, y)
  p.line_to(x + w - rx, y)
  p.arc_to(rx, ry, 0.0, false, true, x + w, y + ry)
  p.line_to(x + w, y + h - ry)
  p.arc_to(rx, ry, 0.0, false, true, x + w - rx, y + h)
  p.line_to(x + rx, y + h)
  p.arc_to(rx, ry, 0.0, false, true, x, y + h - ry)
  p.line_to(x, y + ry)
  p.arc_to(rx, ry, 0.0, false, true, x + rx, y)
  p.close()
  p
}

///|
fn svg_points_path(points_s : String, close : Bool) -> @vg.VectorPath? {
  let nums = match svg_parse_number_list(points_s) {
    Some(n) => n
    None => return None
  }
  if nums.length() < 2 || nums.length() % 2 != 0 {
    return None
  }
  let p = @vg.VectorPath::new()
  p.move_to(nums[0], nums[1])
  let mut i = 2
  while i + 1 < nums.length() {
    p.line_to(nums[i], nums[i + 1])
    i = i + 2
  }
  if close {
    p.close()
  }
  Some(p)
}

///|
fn svg_text_content(node : XNode) -> String {
  let sb = StringBuilder()
  sb.write_string(node.text)
  for child in node.children {
    if child.name == "tspan" {
      sb.write_string(svg_text_content(child))
    }
  }
  sb.to_string()
}

///|
fn svg_attr_length(node : XNode, name : String, default : Double) -> Double {
  match xml_attribute(node, name) {
    Some(s) =>
      match svg_parse_length(s) {
        Some(v) => v
        None => default
      }
    None => default
  }
}

///|
fn svg_count_path_commands(
  path : @vg.VectorPath,
  state : SvgBuildState,
) -> Bool {
  state.commands_used = state.commands_used + path.commands.length()
  if state.commands_used > state.limits.max_path_commands {
    svg_error(
      state,
      "path_command_limit",
      "total SVG path command limit exceeded",
    )
    false
  } else {
    true
  }
}

///|
fn svg_shape_path(node : XNode, state : SvgBuildState) -> @vg.VectorPath? {
  match node.name {
    "path" =>
      match xml_attribute(node, "d") {
        None => {
          svg_error(state, "invalid_path_data", "<path> missing d attribute")
          None
        }
        Some(d) =>
          match svg_parse_path_data(d, state.limits.max_path_commands) {
            Ok(p) =>
              if svg_count_path_commands(p, state) {
                Some(p)
              } else {
                None
              }
            Err(diag) => {
              svg_error(state, diag.code, diag.message)
              None
            }
          }
      }
    "rect" => {
      let x = svg_attr_length(node, "x", 0.0)
      let y = svg_attr_length(node, "y", 0.0)
      let w = svg_attr_length(node, "width", 0.0)
      let h = svg_attr_length(node, "height", 0.0)
      let rx = svg_attr_length(node, "rx", 0.0)
      let ry = svg_attr_length(node, "ry", 0.0)
      let p = svg_rect_path(x, y, w, h, rx, ry)
      if svg_count_path_commands(p, state) {
        Some(p)
      } else {
        None
      }
    }
    "circle" => {
      let cx = svg_attr_length(node, "cx", 0.0)
      let cy = svg_attr_length(node, "cy", 0.0)
      let r = svg_attr_length(node, "r", 0.0)
      let p = svg_circle_path(cx, cy, r, r)
      if svg_count_path_commands(p, state) {
        Some(p)
      } else {
        None
      }
    }
    "ellipse" => {
      let cx = svg_attr_length(node, "cx", 0.0)
      let cy = svg_attr_length(node, "cy", 0.0)
      let rx = svg_attr_length(node, "rx", 0.0)
      let ry = svg_attr_length(node, "ry", 0.0)
      let p = svg_circle_path(cx, cy, rx, ry)
      if svg_count_path_commands(p, state) {
        Some(p)
      } else {
        None
      }
    }
    "line" => {
      let x1 = svg_attr_length(node, "x1", 0.0)
      let y1 = svg_attr_length(node, "y1", 0.0)
      let x2 = svg_attr_length(node, "x2", 0.0)
      let y2 = svg_attr_length(node, "y2", 0.0)
      let p = @vg.VectorPath::new()
      p.move_to(x1, y1)
      p.line_to(x2, y2)
      if svg_count_path_commands(p, state) {
        Some(p)
      } else {
        None
      }
    }
    "polyline" | "polygon" =>
      match xml_attribute(node, "points") {
        None => {
          svg_error(state, "invalid_points", "<" + node.name + "> missing points")
          None
        }
        Some(s) =>
          match svg_points_path(s, node.name == "polygon") {
            None => {
              svg_error(state, "invalid_points", "invalid points list")
              None
            }
            Some(p) =>
              if svg_count_path_commands(p, state) {
                Some(p)
              } else {
                None
              }
          }
      }
    _ => None
  }
}

///|
fn svg_extract_url_ref(value : String) -> String? {
  let v = value.trim().to_string()
  if !v.has_prefix("url(") || !v.has_suffix(")") {
    return None
  }
  let inner = v[4:v.length() - 1].trim().to_string()
  let inner = if inner.length() >= 2 && inner[0] == '#' {
    inner[1:].to_string()
  } else {
    return None
  }
  let mut end = 0
  while end < inner.length() {
    let c = inner[end].to_int()
    if (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) ||
      c == 95 || c == 45 || c == 58 {
      end = end + 1
    } else {
      break
    }
  }
  if end == 0 {
    None
  } else {
    Some(inner[:end].to_string())
  }
}

///|
fn svg_transform_path(
  path : @vg.VectorPath,
  t : @vg.VectorTransform,
) -> @vg.VectorPath {
  let out = @vg.VectorPath::new()
  let expanded = @vg.vector_path_expand_arcs(path)
  for cmd in expanded {
    match cmd {
      MoveTo(x, y) => {
        let p = t.apply_point(x, y)
        out.move_to(p.x, p.y)
      }
      LineTo(x, y) => {
        let p = t.apply_point(x, y)
        out.line_to(p.x, p.y)
      }
      QuadraticBezierTo(cx, cy, x, y) => {
        let c = t.apply_point(cx, cy)
        let p = t.apply_point(x, y)
        out.quad_to(c.x, c.y, p.x, p.y)
      }
      CubicBezierTo(c1x, c1y, c2x, c2y, x, y) => {
        let c1 = t.apply_point(c1x, c1y)
        let c2 = t.apply_point(c2x, c2y)
        let p = t.apply_point(x, y)
        out.cubic_to(c1.x, c1.y, c2.x, c2.y, p.x, p.y)
      }
      ArcTo(_, _, _, _, _, _, _) => ()
      ClosePath => out.close()
    }
  }
  out
}

///|
fn svg_append_path(dst : @vg.VectorPath, src : @vg.VectorPath) -> Unit {
  for cmd in src.commands {
    dst.commands.push(cmd)
  }
}

///|
fn svg_build_clip(
  clip_node : XNode,
  state : SvgBuildState,
) -> (@vg.VectorPath, @vg.VectorFillRule)? {
  let path = @vg.VectorPath::new()
  let mut rule : @vg.VectorFillRule = NonZero
  let mut has_any = false
  for child in clip_node.children {
    match child.name {
      "title" | "desc" | "metadata" => continue
      "path" | "rect" | "circle" | "ellipse" | "line" | "polyline" | "polygon" => {
        match svg_shape_path(child, state) {
          None => ()
          Some(p) => {
            let local = match xml_attribute(child, "transform") {
              None => @vg.VectorTransform::identity()
              Some(t) =>
                match svg_parse_transform_str(t) {
                  Ok(tr) => tr
                  Err(d) => {
                    svg_error(state, d.code, d.message)
                    @vg.VectorTransform::identity()
                  }
                }
            }
            let transformed = svg_transform_path(p, local)
            svg_append_path(path, transformed)
            has_any = true
            match xml_attribute(child, "clip-rule") {
              Some("evenodd") => rule = EvenOdd
              Some("nonzero") => rule = NonZero
              _ => ()
            }
          }
        }
      }
      _ => {
        svg_error(
          state,
          "unsupported_element",
          "unsupported element inside clipPath: <" + child.name + ">",
        )
      }
    }
  }
  if has_any {
    Some((path, rule))
  } else {
    None
  }
}

///|
fn svg_apply_clip(
  node : XNode,
  items : Array[@vg.VectorItem],
  abs_transform : @vg.VectorTransform,
  state : SvgBuildState,
) -> Array[@vg.VectorItem] {
  match xml_attribute(node, "clip-path") {
    None => items
    Some(value) =>
      match svg_extract_url_ref(value) {
        None => {
          svg_error(
            state,
            "external_reference",
            "only local url(#id) clip-path is supported",
          )
          items
        }
        Some(id) =>
          match state.clip_paths.get(id) {
            None => {
              svg_error(state, "missing_clip", "clipPath not found: #" + id)
              items
            }
            Some(clip_node) =>
              match svg_build_clip(clip_node, state) {
                None => {
                  svg_error(state, "empty_clip", "clipPath has no geometry: #" + id)
                  items
                }
                Some((path, rule)) =>
                  if items.length() == 0 {
                    items
                  } else {
                    [
                      @vg.VectorItem::Group(
                        items,
                        @vg.VectorTransform::identity(),
                        Some(@vg.VectorClip::new(path, rule)),
                      ),
                    ]
                  }
              }
          }
      }
  }
}

///|
fn svg_build_node(
  node : XNode,
  inherited_style : SvgStyle,
  parent_transform : @vg.VectorTransform,
  state : SvgBuildState,
) -> Array[@vg.VectorItem] {
  // display/visibility skip
  match xml_attribute(node, "display") {
    Some("none") => return []
    _ => ()
  }
  match xml_attribute(node, "visibility") {
    Some("hidden") => return []
    _ => ()
  }
  let style = svg_node_style(node, inherited_style, state)
  let transform = svg_node_transform(node, parent_transform, state)
  match node.name {
    "svg" => {
      // The root is handled by svg_parse. Nested SVG establishes its own
      // viewport, including MathJax's cropped, stretched delimiter pieces.
      let x = svg_attr_length(node, "x", 0.0)
      let y = svg_attr_length(node, "y", 0.0)
      let w = svg_attr_length(node, "width", -1.0)
      let h = svg_attr_length(node, "height", -1.0)
      if w == 0.0 || h == 0.0 {
        return []
      }
      let mut local = @vg.VectorTransform::identity()
      if xml_attribute(node, "viewBox") is Some(vb) {
        guard svg_parse_number_list(vb) is Some(a) &&
          a.length() == 4 && a[2] > 0.0 && a[3] > 0.0 else {
          svg_error(state, "invalid_viewbox", "invalid nested viewBox: " + vb)
          return []
        }
        let width = if w > 0.0 { w } else { a[2] }
        let height = if h > 0.0 { h } else { a[3] }
        let fit = xml_attribute(node, "preserveAspectRatio").unwrap_or("xMidYMid meet")
        let sx = width / a[2]
        let sy = height / a[3]
        let s = if fit.contains("slice") { sx.max(sy) } else { sx.min(sy) }
        let kx = if fit == "none" { sx } else { s }
        let ky = if fit == "none" { sy } else { s }
        let ax = if fit.contains("xMin") { 0.0 } else if fit.contains("xMax") { 1.0 } else { 0.5 }
        let ay = if fit.contains("YMin") { 0.0 } else if fit.contains("YMax") { 1.0 } else { 0.5 }
        local = { a: kx, b: 0.0, c: 0.0, d: ky,
          e: (width - a[2] * kx) * ax - a[0] * kx,
          f: (height - a[3] * ky) * ay - a[1] * ky }
      }
      let items : Array[@vg.VectorItem] = []
      for child in node.children {
        for it in svg_build_node(child, style, local, state) {
          items.push(it)
        }
      }
      let mask = if w > 0.0 && h > 0.0 && xml_attribute(node, "overflow") != Some("visible") {
        Some(@vg.VectorClip::new(svg_rect_path(0.0, 0.0, w, h, 0.0, 0.0), @vg.NonZero))
      } else { None }
      let placement = transform.mul(@vg.VectorTransform::translate(x, y))
      svg_apply_clip(node, [@vg.VectorItem::Group(items, placement, mask)], transform, state)
    }
    "g" => {
      let items : Array[@vg.VectorItem] = []
      for child in node.children {
        let sub = svg_build_node(child, style, transform, state)
        for it in sub {
          items.push(it)
        }
      }
      svg_apply_clip(node, items, transform, state)
    }
    "defs" | "clipPath" | "title" | "desc" | "metadata" | "tspan" => []
    "use" => {
      let href = match xml_attribute(node, "href") {
        Some(h) => Some(h)
        None => xml_attribute(node, "xlink:href")
      }
      match href {
        None => {
          svg_error(state, "missing_href", "<use> missing href")
          []
        }
        Some(h) =>
          if !h.has_prefix("#") {
            svg_error(
              state,
              "external_reference",
              "<use> only supports local #id references",
            )
            []
          } else {
            let id = h[1:].to_string()
            match state.ids.get(id) {
              None => {
                svg_error(state, "missing_use_target", "<use> target not found: #" + id)
                []
              }
              Some(target) => {
                let mut cycle = false
                for a in state.active_uses {
                  if a == id {
                    cycle = true
                  }
                }
                if cycle {
                  svg_error(state, "use_cycle", "<use> reference cycle: #" + id)
                  []
                } else if state.active_uses.length() >= state.limits.max_use_depth {
                  svg_error(state, "use_depth_limit", "<use> nesting limit exceeded")
                  []
                } else if state.use_expansions >= 4096 {
                  svg_error(state, "use_limit", "<use> expansion limit exceeded")
                  []
                } else {
                  state.use_expansions = state.use_expansions + 1
                  let x = svg_attr_length(node, "x", 0.0)
                  let y = svg_attr_length(node, "y", 0.0)
                  let local = transform.mul(@vg.VectorTransform::translate(x, y))
                  // Use element's own style is inherited; target overrides.
                  state.active_uses.push(id)
                  let items = svg_build_node(target, style, local, state)
                  ignore(state.active_uses.pop())
                  svg_apply_clip(node, items, transform, state)
                }
              }
            }
          }
      }
    }
    "path" | "rect" | "circle" | "ellipse" | "line" | "polyline" | "polygon" => {
      match svg_shape_path(node, state) {
        None => []
        Some(path) => {
          let vstyle = svg_vector_style(style)
          let items = [
            @vg.VectorItem::Shape(path, vstyle, transform),
          ]
          svg_apply_clip(node, items, transform, state)
        }
      }
    }
    "text" => {
      let text = svg_text_content(node)
      if text.length() == 0 {
        return []
      }
      let x = svg_attr_length(node, "x", 0.0)
      let y = svg_attr_length(node, "y", 0.0)
      let brush = match style.fill {
        None => @vg.CurrentColor
        Some(@vg.Transparent) => @vg.CurrentColor
        Some(b) => b
      }
      let vt = @vg.VectorText::new(text, x, y, style.font_size)
      let vt = {
        ..vt,
        font_family: style.font_family,
        italic: style.italic,
        bold: style.bold,
        anchor: style.anchor,
      }
      let items = [@vg.VectorItem::Text(vt, brush, transform)]
      svg_apply_clip(node, items, transform, state)
    }
    _ => {
      svg_error(
        state,
        "unsupported_element",
        "unsupported SVG element: <" + node.name + ">",
      )
      []
    }
  }
}

///|
fn svg_allowed_element(name : String) -> Bool {
  match name {
    "svg" | "g" | "defs" | "use" | "path" | "rect" | "circle" | "ellipse"
    | "line" | "polyline" | "polygon" | "text" | "tspan" | "clipPath"
    | "title" | "desc" | "metadata" => true
    _ => false
  }
}

///|
fn svg_sanitize_tree(node : XNode, state : SvgBuildState) -> Unit {
  match node.name {
    "script" | "foreignObject" | "image" | "style" | "animate"
    | "animateMotion" | "animateTransform" | "set" | "iframe" | "object"
    | "embed" | "filter" | "mask" | "pattern" | "marker" | "symbol" => {
      svg_error(
        state,
        "unsupported_element",
        "element is not supported in static SVG: <" + node.name + ">",
      )
      return
    }
    _ => ()
  }
  if !svg_allowed_element(node.name) {
    svg_error(
      state,
      "unsupported_element",
      "unsupported SVG element: <" + node.name + ">",
    )
  }
  for a in node.attrs {
    let an = a.0
    if an.length() >= 2 && an[0] == 'o' && an[1] == 'n' {
      svg_error(
        state,
        "event_handler",
        "event handler attributes are not allowed: " + an,
      )
    }
    let val = a.1.trim().to_string()
    if an == "href" || an == "xlink:href" {
      if !val.has_prefix("#") {
        svg_error(
          state,
          "external_reference",
          "external references are not allowed: " + val,
        )
      }
    }
    if val.contains("url(") || val.contains("@import") {
      match svg_extract_url_ref(val) {
        Some(_) => ()
        None => {
          svg_error(
            state,
            "external_reference",
            "external/unsupported url reference: " + val,
          )
        }
      }
    }
  }
  if node.name == "clipPath" {
    match xml_attribute(node, "id") {
      Some(id) => state.clip_paths.set(id, node)
      None => ()
    }
  }
  match xml_attribute(node, "id") {
    Some(id) => state.ids.set(id, node)
    None => ()
  }
  for child in node.children {
    svg_sanitize_tree(child, state)
  }
}

///|
/// Parse an SVG document into a VectorScene. Any unsupported feature, unsafe
/// construct or malformed input returns Err with explicit diagnostics.
pub fn svg_parse(
  source : String,
  limits : SvgLimits,
) -> Result[SvgDocument, Array[SvgDiagnostic]] {
  if source.length() > limits.max_bytes {
    return Err([
      {
        code: "size_limit",
        message: "SVG document exceeds byte limit \{limits.max_bytes}",
      },
    ])
  }
  let chars : Array[Char] = []
  for c in source {
    chars.push(c)
  }
  let parser : XmlParser = {
    chars,
    pos: 0,
    nodes: 0,
    diagnostics: [],
    limits,
  }
  let root = match xml_parse_document(parser) {
    None => {
      if parser.diagnostics.length() == 0 {
        parser.diagnostics.push({ code: "invalid_xml", message: "empty SVG" })
      }
      return Err(parser.diagnostics)
    }
    Some(r) => r
  }
  if root.name != "svg" {
    return Err([
      {
        code: "invalid_svg",
        message: "root element must be <svg>, got <" + root.name + ">",
      },
    ])
  }
  let state : SvgBuildState = {
    ids: Map([]),
    clip_paths: Map([]),
    diagnostics: parser.diagnostics,
    limits,
    commands_used: 0,
    use_expansions: 0,
    active_uses: [],
  }
  svg_sanitize_tree(root, state)
  // viewBox / preserveAspectRatio / title
  let mut view_box : @vg.VectorViewport? = None
  match xml_attribute(root, "viewBox") {
    None => ()
    Some(vb) =>
      match svg_parse_number_list(vb) {
        Some(a) =>
          if a.length() == 4 && a[2] > 0.0 && a[3] > 0.0 {
            view_box = Some(@vg.VectorViewport::new(a[0], a[1], a[2], a[3]))
          } else {
            svg_error(state, "invalid_viewbox", "invalid viewBox: " + vb)
          }
        None => svg_error(state, "invalid_viewbox", "invalid viewBox: " + vb)
      }
  }
  let preserve = match xml_attribute(root, "preserveAspectRatio") {
    Some(p) => p.trim().to_string()
    None => "xMidYMid meet".to_string()
  }
  let mut title = ""
  for child in root.children {
    if child.name == "title" {
      title = child.text.trim().to_string()
    }
  }
  let style = svg_node_style(root, svg_default_style(), state)
  let item_transform = svg_node_transform(root, @vg.VectorTransform::identity(), state)
  let items : Array[@vg.VectorItem] = []
  for child in root.children {
    let sub = svg_build_node(child, style, item_transform, state)
    for it in sub {
      items.push(it)
    }
  }
  if state.diagnostics.length() > 0 {
    return Err(state.diagnostics)
  }
  let final_viewbox = match view_box {
    Some(vb) => vb
    None => {
      let w = svg_attr_length(root, "width", 0.0)
      let h = svg_attr_length(root, "height", 0.0)
      if w > 0.0 && h > 0.0 {
        @vg.VectorViewport::new(0.0, 0.0, w, h)
      } else {
        let tmp = @vg.VectorScene::new(@vg.VectorViewport::new(0.0, 0.0, 1.0, 1.0))
        for it in items {
          tmp.add(it)
        }
        let b = tmp.ink_bounds()
        if !b.is_empty() && b.w > 0.0 && b.h > 0.0 {
          @vg.VectorViewport::new(b.x, b.y, b.w, b.h)
        } else {
          @vg.VectorViewport::new(0.0, 0.0, 1.0, 1.0)
        }
      }
    }
  }
  let scene = @vg.VectorScene::new(final_viewbox)
  for it in items {
    scene.add(it)
  }
  Ok({
    scene,
    preserve_aspect_ratio: preserve,
    title,
    diagnostics: state.diagnostics,
  })
}
