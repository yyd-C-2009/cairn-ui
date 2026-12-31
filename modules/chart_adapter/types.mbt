// R4.3 Cairn-Measure chart data contracts and JSON adapters. Consumes the
// kernel's structured curve/scatter/error-bar/residual output directly; never
// requires an intermediate SVG string.

///|
#borrow(path)
extern "C" fn chart_read_file_utf8(
  path : Bytes,
  max_bytes : Int32,
) -> Bytes = "cairn_chart_read_file_utf8"

///|
#derive(Eq, Debug)
pub(all) enum ChartSeriesKind {
  ChartLine
  ChartScatter
  ChartFit
  ChartResidual
}

///|
pub(all) struct ChartPoint {
  x : Double
  y : Double
  x_error : Double
  y_error : Double
  x_index : Int32
  row_key : String
}

///|
pub(all) struct ChartSegment {
  points : Array[ChartPoint]
  break_reason : String
}

///|
pub(all) struct ChartSeries {
  id : String
  name : String
  legend : String
  expr : String
  color : UInt32
  style : String
  hidden : Bool
  state : String
  unit : String
  kind : ChartSeriesKind
  segments : Array[ChartSegment]
  sample_count : Int32
  breaks : Array[String]
}

///|
pub(all) struct ErrorBar {
  x : Double
  y : Double
  x_error : Double
  y_error : Double
}

///|
pub(all) struct ResidualSeries {
  x_values : Array[Double]
  residuals : Array[Double]
  label : String
}

///|
pub(all) struct ChartDomain {
  xmin : Double
  xmax : Double
  ymin : Double
  ymax : Double
}

///|
pub(all) struct ChartAxis {
  label : String
  unit : String
  min : Double?
  max : Double?
  auto_min : Double?
  auto_max : Double?
}

///|
pub(all) struct ChartStyle {
  stroke_width : Double
  dash : Array[Double]
  marker : String
  color : UInt32
}

///|
pub(all) struct ChartAnnotation {
  kind : String
  text : String
  x : Double
  y : Double
}

///|
pub(all) struct ChartLegend {
  title : String
  entries : Array[String]
}

///|
pub(all) struct ChartDiagnostic {
  code : String
  message : String
}

///|
pub fn ChartDiagnostic::to_string(self : ChartDiagnostic) -> String {
  "\{self.code}: \{self.message}"
}

///|
pub(all) struct ChartDocument {
  id : String
  title : String
  x_axis : ChartAxis
  y_axis : ChartAxis
  series : Array[ChartSeries]
  scatter : ChartSeries?
  error_bars : Array[ErrorBar]
  residuals : ResidualSeries?
  annotations : Array[ChartAnnotation]
  legend : ChartLegend
  diagnostics : Array[ChartDiagnostic]
  source_kind : String
  chart_kind : String
}

///|
pub fn ChartDocument::diagnostics_line(self : ChartDocument) -> String {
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
pub fn chart_parse_hex_color(s : String) -> UInt32? {
  let t = s.trim().to_string()
  if t.length() != 7 || !t.has_prefix("#") {
    return None
  }
  let mut v = 0U
  let mut i = 1
  while i < 7 {
    let cp = t[i].to_int()
    let d = if cp >= 48 && cp <= 57 {
      cp - 48
    } else if cp >= 65 && cp <= 70 {
      cp - 55
    } else if cp >= 97 && cp <= 102 {
      cp - 87
    } else {
      return None
    }
    v = (v << 4) | d.reinterpret_as_uint()
    i = i + 1
  }
  Some(0xFF000000U | v)
}

///|
fn chart_trim(s : String) -> String {
  s.trim().to_string()
}

///|
fn chart_json_object(j : @json.Json) -> Map[String, @json.Json]? {
  match j {
    @json.Json::Object(m) => Some(m)
    _ => None
  }
}

///|
fn chart_jstr(m : Map[String, @json.Json], key : String, dflt : String) -> String {
  match m.get(key) {
    Some(@json.Json::String(s)) => s
    _ => dflt
  }
}

///|
fn chart_jnum(m : Map[String, @json.Json], key : String) -> Double? {
  match m.get(key) {
    Some(@json.Json::Number(d, ..)) => Some(d)
    Some(@json.Json::String(s)) =>
      match chart_parse_number_text(s) {
        Some(v) => Some(v)
        None => None
      }
    _ => None
  }
}

///|
fn chart_jbool(m : Map[String, @json.Json], key : String, dflt : Bool) -> Bool {
  match m.get(key) {
    Some(@json.Json::True) => true
    Some(@json.Json::False) => false
    _ => dflt
  }
}

///|
fn chart_jarray(m : Map[String, @json.Json], key : String) -> Array[@json.Json]? {
  match m.get(key) {
    Some(@json.Json::Array(a)) => Some(a)
    _ => None
  }
}

///|
fn chart_parse_number_text(s : String) -> Double? {
  let t = chart_trim(s)
  if t.length() == 0 {
    return None
  }
  let chars : Array[Char] = []
  for c in t {
    chars.push(c)
  }
  let mut i = 0
  let mut sign = 1.0
  if i < chars.length() && (chars[i] == '-' || chars[i] == '+') {
    if chars[i] == '-' {
      sign = -1.0
    }
    i = i + 1
  }
  let mut value = 0.0
  let mut seen = false
  while i < chars.length() {
    let cp = chars[i].to_int()
    if cp >= 48 && cp <= 57 {
      value = value * 10.0 + (cp - 48).to_double()
      seen = true
      i = i + 1
    } else {
      break
    }
  }
  if i < chars.length() && chars[i] == '.' {
    i = i + 1
    let mut scale = 0.1
    while i < chars.length() {
      let cp = chars[i].to_int()
      if cp >= 48 && cp <= 57 {
        value = value + (cp - 48).to_double() * scale
        scale = scale * 0.1
        seen = true
        i = i + 1
      } else {
        break
      }
    }
  }
  if !seen {
    return None
  }
  if i < chars.length() && (chars[i] == 'e' || chars[i] == 'E') {
    i = i + 1
    let mut esign = 1
    if i < chars.length() && (chars[i] == '+' || chars[i] == '-') {
      if chars[i] == '-' {
        esign = -1
      }
      i = i + 1
    }
    let mut ev = 0
    let mut ed = false
    while i < chars.length() {
      let cp = chars[i].to_int()
      if cp >= 48 && cp <= 57 {
        ev = ev * 10 + (cp - 48)
        ed = true
        i = i + 1
      } else {
        break
      }
    }
    if !ed {
      return None
    }
    let mut k = 0
    while k < ev && k < 400 {
      if esign > 0 {
        value = value * 10.0
      } else {
        value = value / 10.0
      }
      k = k + 1
    }
  }
  if i != chars.length() {
    return None
  }
  Some(value * sign)
}

///|
fn chart_parse_style(style : String) -> Array[Double] {
  match style {
    "dashed" => [6.0, 4.0]
    "dotted" => [2.0, 3.0]
    _ => []
  }
}

///|
/// Parse a typed Cairn-Measure value (int/real/measure) into
/// (value, uncertainty, unit). Returns None for missing/unparseable values.
pub fn chart_parse_typed_value(
  j : @json.Json,
) -> (Double, Double, String)? {
  match j {
    @json.Json::Number(v, ..) => Some((v, 0.0, ""))
    @json.Json::String(s) =>
      match chart_parse_number_text(s) {
        Some(v) => Some((v, 0.0, ""))
        None => None
      }
    @json.Json::Object(m) => {
      let kind = chart_jstr(m, "kind", "")
      match kind {
        "measure" => {
          let v = match chart_jnum(m, "value") {
            Some(x) => x
            None => return None
          }
          let u = match chart_jnum(m, "uncertainty") {
            Some(x) => x
            None => 0.0
          }
          let unit = chart_jstr(m, "unit", "")
          Some((v, u.max(0.0), unit))
        }
        "int" | "real" | "" => {
          match m.get("value") {
            Some(@json.Json::Number(v, ..)) => Some((v, 0.0, ""))
            Some(@json.Json::String(s)) =>
              match chart_parse_number_text(s) {
                Some(v) => Some((v, 0.0, ""))
                None => None
              }
            Some(@json.Json::Object(vm)) => {
              // nested typed value
              chart_parse_typed_value(@json.Json::object(vm))
            }
            _ => None
          }
        }
        _ => None
      }
    }
    _ => None
  }
}

///|
fn chart_parse_curve_segment(
  seg_json : @json.Json,
  start_index : Int32,
  break_reason : String,
) -> ChartSegment? {
  let points_arr = match seg_json {
    @json.Json::Array(a) => Some(a)
    @json.Json::Object(m) =>
      match chart_jarray(m, "points") {
        Some(a) => Some(a)
        None => match m.get("points") {
          Some(@json.Json::Array(a)) => Some(a)
          _ => None
        }
      }
    _ => None
  }
  match points_arr {
    None => None
    Some(arr) => {
      let points : Array[ChartPoint] = []
      let mut idx = start_index
      for item in arr {
        match item {
          @json.Json::Object(pm) => {
            let x = chart_jnum(pm, "x")
            let y = chart_jnum(pm, "y")
            match (x, y) {
              (Some(xv), Some(yv)) =>
                if @c.r3_is_finite(xv) && @c.r3_is_finite(yv) {
                  points.push({
                    x: xv,
                    y: yv,
                    x_error: 0.0,
                    y_error: 0.0,
                    x_index: idx,
                    row_key: chart_jstr(pm, "key", ""),
                  })
                }
              _ => ()
            }
          }
          _ => ()
        }
        idx = idx + 1
      }
      if points.length() == 0 {
        None
      } else {
        Some({ points, break_reason })
      }
    }
  }
}

///|
fn chart_parse_curves(
  curves_arr : Array[@json.Json],
  kind : ChartSeriesKind,
) -> Array[ChartSeries] {
  let out : Array[ChartSeries] = []
  let mut ci = 0
  for cj in curves_arr {
    match cj {
      @json.Json::Object(cm) => {
        let id = chart_jstr(cm, "id", "curve_" + ci.to_string())
        let name = chart_jstr(cm, "name", chart_jstr(cm, "expr", id))
        let legend = chart_jstr(cm, "legend", name)
        let expr = chart_jstr(cm, "expr", "")
        let color = match chart_parse_hex_color(chart_jstr(cm, "color", "")) {
          Some(c) => c
          None => 0xFF1F6FEBU
        }
        let style = chart_jstr(cm, "style", "solid")
        let hidden = chart_jbool(cm, "hidden", false)
        let state = chart_jstr(cm, "state", "ok")
        let unit = chart_jstr(cm, "unit", "")
        let sample_count = match chart_jnum(cm, "sampleCount") {
          Some(v) => v.to_int()
          None => 0
        }
        let breaks : Array[String] = []
        match chart_jarray(cm, "breaks") {
          Some(ba) =>
            for b in ba {
              match b {
                @json.Json::String(s) => breaks.push(s)
                _ => ()
              }
            }
          None => ()
        }
        let segments : Array[ChartSegment] = []
        match chart_jarray(cm, "segments") {
          Some(segs) => {
            let mut si = 0
            for seg in segs {
              let reason = if si < breaks.length() {
                breaks[si]
              } else {
                ""
              }
              match chart_parse_curve_segment(seg, 0, reason) {
                None => ()
                Some(parsed) => segments.push(parsed)
              }
              si = si + 1
            }
          }
          None => ()
        }
        out.push({
          id,
          name,
          legend,
          expr,
          color,
          style,
          hidden,
          state,
          unit,
          kind,
          segments,
          sample_count: if sample_count > 0 {
            sample_count
          } else {
            let mut n = 0
            for s in segments {
              n = n + s.points.length()
            }
            n
          },
          breaks,
        })
      }
      _ => ()
    }
    ci = ci + 1
  }
  out
}

///|
fn chart_parse_scatter_points(
  points_arr : Array[@json.Json],
  color : UInt32,
  legend : String,
) -> (ChartSeries, Array[ErrorBar]) {
  let points : Array[ChartPoint] = []
  let bars : Array[ErrorBar] = []
  let mut idx = 0
  for pj in points_arr {
    match pj {
      @json.Json::Object(pm) => {
        let xv = match pm.get("x") {
          Some(v) => chart_parse_typed_value(v)
          None => None
        }
        let yv = match pm.get("y") {
          Some(v) => chart_parse_typed_value(v)
          None => None
        }
        match (xv, yv) {
          (Some((x, xe, _)), Some((y, ye, _))) =>
            if @c.r3_is_finite(x) && @c.r3_is_finite(y) {
              let key = chart_jstr(pm, "key", idx.to_string())
              points.push({
                x,
                y,
                x_error: xe,
                y_error: ye,
                x_index: idx,
                row_key: key,
              })
              if xe > 0.0 || ye > 0.0 {
                bars.push({ x, y, x_error: xe, y_error: ye })
              }
            }
          _ => ()
        }
      }
      @json.Json::Array(pair) =>
        if pair.length() >= 2 {
          match (chart_parse_typed_value(pair[0]), chart_parse_typed_value(pair[1])) {
            (Some((x, xe, _)), Some((y, ye, _))) =>
              if @c.r3_is_finite(x) && @c.r3_is_finite(y) {
                points.push({
                  x,
                  y,
                  x_error: xe,
                  y_error: ye,
                  x_index: idx,
                  row_key: idx.to_string(),
                })
                if xe > 0.0 || ye > 0.0 {
                  bars.push({ x, y, x_error: xe, y_error: ye })
                }
              }
            _ => ()
          }
        }
      _ => ()
    }
    idx = idx + 1
  }
  let series : ChartSeries = {
    id: "scatter",
    name: legend,
    legend,
    expr: "",
    color,
    style: "solid",
    hidden: false,
    state: "ok",
    unit: "",
    kind: ChartScatter,
    segments: [{ points, break_reason: "" }],
    sample_count: points.length(),
    breaks: [],
  }
  (series, bars)
}

///|
fn chart_parse_residuals(m : Map[String, @json.Json]) -> ResidualSeries? {
  match m.get("fitnl") {
    None => None
    Some(@json.Json::Null) => None
    Some(@json.Json::Object(fm)) => {
      let xs : Array[Double] = []
      let rs : Array[Double] = []
      let x_source = match chart_jarray(fm, "residualX") {
        Some(a) =>
          match chart_jarray(fm, "xValues") {
            Some(b) =>
              if a.length() >= b.length() {
                a
              } else {
                b
              }
            None => a
          }
        None =>
          match chart_jarray(fm, "xValues") {
            Some(a) => a
            None => []
          }
      }
      let r_source = match chart_jarray(fm, "residualY") {
        Some(a) =>
          match chart_jarray(fm, "residuals") {
            Some(b) =>
              if a.length() >= b.length() {
                a
              } else {
                b
              }
            None => a
          }
        None =>
          match chart_jarray(fm, "residuals") {
            Some(a) => a
            None => []
          }
      }
      for item in x_source {
        match item {
          @json.Json::Number(v, ..) => xs.push(v)
          _ => xs.push(0.0 / 0.0)
        }
      }
      for item in r_source {
        match item {
          @json.Json::Number(v, ..) => rs.push(v)
          _ => rs.push(0.0 / 0.0)
        }
      }
      let n = xs.length().min(rs.length())
      if n == 0 {
        None
      } else {
        let xs2 : Array[Double] = []
        let rs2 : Array[Double] = []
        for i in 0..<n {
          if @c.r3_is_finite(xs[i]) && @c.r3_is_finite(rs[i]) {
            xs2.push(xs[i])
            rs2.push(rs[i])
          }
        }
        if xs2.length() == 0 {
          None
        } else {
          Some({ x_values: xs2, residuals: rs2, label: "residuals" })
        }
      }
    }
    Some(_) => None
  }
}

///|
fn chart_parse_axis(
  m : Map[String, @json.Json],
  label_key : String,
  unit_key : String,
  min_key : String,
  max_key : String,
  auto_min_key : String,
  auto_max_key : String,
  dflt : String,
) -> ChartAxis {
  let label = {
    let v = chart_jstr(m, label_key, "")
    if v == "" {
      dflt
    } else {
      v
    }
  }
  {
    label,
    unit: chart_jstr(m, unit_key, ""),
    min: chart_jnum(m, min_key),
    max: chart_jnum(m, max_key),
    auto_min: chart_jnum(m, auto_min_key),
    auto_max: chart_jnum(m, auto_max_key),
  }
}

///|
fn chart_parse_measure_cell(
  m : Map[String, @json.Json],
) -> ChartDocument {
  let chart_kind = chart_jstr(m, "chartKind", "scatter")
  let id = chart_jstr(m, "id", "")
  let title = chart_jstr(m, "title", "")
  let x_axis = chart_parse_axis(m, "xLabel", "xUnit", "xMin", "xMax", "autoXMin", "autoXMax", "x")
  let y_axis = chart_parse_axis(m, "yLabel", "yUnit", "yMin", "yMax", "autoYMin", "autoYMax", "y")
  let series : Array[ChartSeries] = []
  match chart_jarray(m, "curves") {
    Some(curves) =>
      for s in chart_parse_curves(curves, if chart_kind == "fit" { ChartFit } else { ChartLine }) {
        series.push(s)
      }
    None => ()
  }
  let scatter_color = 0xFFC0392BU
  let (scatter_opt, error_bars) = match chart_jarray(m, "points") {
    Some(points) if points.length() > 0 => {
      let (s, bars) = chart_parse_scatter_points(points, scatter_color, "Observed")
      (Some(s), bars)
    }
    _ => (None, [])
  }
  let residuals = chart_parse_residuals(m)
  let entries : Array[String] = []
  for s in series {
    if !s.hidden {
      entries.push(s.legend)
    }
  }
  match scatter_opt {
    Some(s) => entries.push(s.legend)
    None => ()
  }
  {
    id,
    title,
    x_axis,
    y_axis,
    series,
    scatter: scatter_opt,
    error_bars,
    residuals,
    annotations: [],
    legend: { title: "", entries },
    diagnostics: [],
    source_kind: "cairn_measure_cell",
    chart_kind,
  }
}

///|
fn chart_parse_figure_model(
  m : Map[String, @json.Json],
) -> ChartDocument {
  let id = chart_jstr(m, "cellId", "")
  let title = chart_jstr(m, "title", "")
  let x_axis = chart_parse_axis(m, "xLabel", "xUnit", "xMin", "xMax", "autoXMin", "autoXMax", "x")
  let y_axis = chart_parse_axis(m, "yLabel", "yUnit", "yMin", "yMax", "autoYMin", "autoYMax", "y")
  let series : Array[ChartSeries] = []
  match chart_jarray(m, "curves") {
    Some(curves) =>
      for s in chart_parse_curves(curves, ChartLine) {
        series.push(s)
      }
    None => ()
  }
  let (scatter_opt, error_bars) = match m.get("scatter") {
    Some(@json.Json::Object(sm)) => {
      if !chart_jbool(sm, "visible", true) {
        (None, [])
      } else {
        let color = match chart_parse_hex_color(chart_jstr(sm, "color", "")) {
          Some(c) => c
          None => 0xFFC0392BU
        }
        let legend = chart_jstr(sm, "legend", "Observed")
        match chart_jarray(sm, "points") {
          Some(points) if points.length() > 0 => {
            let (s, bars) = chart_parse_scatter_points(points, color, legend)
            (Some(s), bars)
          }
          _ => (None, [])
        }
      }
    }
    _ => (None, [])
  }
  let residuals = chart_parse_residuals(m)
  let entries : Array[String] = []
  for s in series {
    if !s.hidden {
      entries.push(s.legend)
    }
  }
  match scatter_opt {
    Some(s) => entries.push(s.legend)
    None => ()
  }
  {
    id,
    title,
    x_axis,
    y_axis,
    series,
    scatter: scatter_opt,
    error_bars,
    residuals,
    annotations: [],
    legend: { title: "", entries },
    diagnostics: [],
    source_kind: "figure_export_model",
    chart_kind: "figure_model",
  }
}

///|
fn chart_parse_segments_only(
  m : Map[String, @json.Json],
) -> ChartDocument {
  let segments : Array[ChartSegment] = []
  match chart_jarray(m, "segments") {
    Some(segs) =>
      for seg in segs {
        match chart_parse_curve_segment(seg, 0, "") {
          Some(s) => segments.push(s)
          None => ()
        }
      }
    None => ()
  }
  let sample_count = match chart_jnum(m, "sampleCount") {
    Some(v) => v.to_int()
    None => 0
  }
  let series = [
    {
      id: chart_jstr(m, "id", "series0"),
      name: chart_jstr(m, "name", "series"),
      legend: chart_jstr(m, "name", "series"),
      expr: "",
      color: 0xFF1F6FEBU,
      style: "solid",
      hidden: false,
      state: "ok",
      unit: "",
      kind: ChartLine,
      segments,
      sample_count,
      breaks: [],
    },
  ]
  {
    id: chart_jstr(m, "id", ""),
    title: chart_jstr(m, "title", ""),
    x_axis: { label: "x", unit: "", min: None, max: None, auto_min: None, auto_max: None },
    y_axis: { label: "y", unit: "", min: None, max: None, auto_min: None, auto_max: None },
    series,
    scatter: None,
    error_bars: [],
    residuals: None,
    annotations: [],
    legend: { title: "", entries: ["series"] },
    diagnostics: [],
    source_kind: "segments",
    chart_kind: "plot",
  }
}

///|
/// Parse Cairn-Measure chart JSON: a cell result (curves/scatter/fitnl), a
/// figure export model, or a structured segments document.
pub fn ChartDocument::from_json(
  source : String,
) -> Result[ChartDocument, Array[ChartDiagnostic]] {
  let parsed = @json.parse(source) catch {
    _ =>
      return Err([
        { code: "invalid_json", message: "chart JSON could not be parsed" },
      ])
  }
  let m = match chart_json_object(parsed) {
    None =>
      return Err([
        { code: "invalid_chart", message: "chart JSON root must be an object" },
      ])
    Some(m) => m
  }
  if m.contains("scatter") && m.contains("curves") {
    Ok(chart_parse_figure_model(m))
  } else if m.contains("curves") || m.contains("points") || m.contains("kind") {
    Ok(chart_parse_measure_cell(m))
  } else if m.contains("segments") {
    Ok(chart_parse_segments_only(m))
  } else {
    Err([
      {
        code: "unsupported_chart",
        message: "JSON does not match a supported Cairn-Measure chart schema",
      },
    ])
  }
}

///|
pub fn chart_document_from_json(
  source : String,
) -> Result[ChartDocument, Array[ChartDiagnostic]] {
  ChartDocument::from_json(source)
}

///|
/// Reads a local chart JSON file (bounded to 32 MiB) and parses it.
pub fn ChartDocument::from_file(
  path : String,
) -> Result[ChartDocument, Array[ChartDiagnostic]] {
  let path_bytes = @utf8.encode(path)
  let bytes = chart_read_file_utf8(path_bytes, 32 * 1024 * 1024)
  if bytes.length() == 0 {
    return Err([
      { code: "file_read", message: "failed to read chart file: " + path },
    ])
  }
  let text = @utf8.decode_lossy(bytes)
  ChartDocument::from_json(text)
}

///|
fn chart_expand_range(lo : Double, hi : Double) -> (Double, Double) {
  if hi > lo {
    (lo, hi)
  } else if lo == 0.0 {
    (-1.0, 1.0)
  } else {
    let d = lo.abs() * 0.5
    if d > 0.0 {
      (lo - d, hi + d)
    } else {
      (-1.0, 1.0)
    }
  }
}

///|
/// Resolve visible data domain without throwing away explicit empty ranges.
fn chart_domain_from_axis(
  axis : ChartAxis,
  data_lo : Double?,
  data_hi : Double?,
  residual_pad : Double,
) -> (Double, Double) {
  let explicit = match (axis.min, axis.max) {
    (Some(lo), Some(hi)) =>
      if @c.r3_is_finite(lo) && @c.r3_is_finite(hi) && hi > lo {
        Some((lo, hi))
      } else {
        None
      }
    _ => None
  }
  match explicit {
    Some(r) => r
    None => {
      let auto = match (axis.auto_min, axis.auto_max) {
        (Some(lo), Some(hi)) =>
          if @c.r3_is_finite(lo) && @c.r3_is_finite(hi) && hi > lo {
            Some((lo, hi))
          } else {
            None
          }
        _ => None
      }
      match auto {
        Some(r) => r
        None =>
          match (data_lo, data_hi) {
            (Some(lo), Some(hi)) =>
              if @c.r3_is_finite(lo) && @c.r3_is_finite(hi) {
                let (l2, h2) = chart_expand_range(lo, hi)
                let pad = (h2 - l2) * residual_pad
                (l2 - pad, h2 + pad)
              } else {
                (0.0, 1.0)
              }
            _ => (0.0, 1.0)
          }
      }
    }
  }
}

///|
pub fn ChartDocument::resolved_domain(self : ChartDocument) -> ChartDomain {
  let mut xlo : Double? = None
  let mut xhi : Double? = None
  let mut ylo : Double? = None
  let mut yhi : Double? = None
  let add = fn(x : Double, y : Double) -> Unit {
    if @c.r3_is_finite(x) && @c.r3_is_finite(y) {
      xlo = match xlo {
        Some(v) => Some(v.min(x))
        None => Some(x)
      }
      xhi = match xhi {
        Some(v) => Some(v.max(x))
        None => Some(x)
      }
      ylo = match ylo {
        Some(v) => Some(v.min(y))
        None => Some(y)
      }
      yhi = match yhi {
        Some(v) => Some(v.max(y))
        None => Some(y)
      }
    }
  }
  for s in self.series {
    if s.hidden || s.state != "ok" {
      continue
    }
    for seg in s.segments {
      for p in seg.points {
        add(p.x, p.y)
      }
    }
  }
  match self.scatter {
    Some(s) =>
      for seg in s.segments {
        for p in seg.points {
          add(p.x, p.y)
        }
      }
    None => ()
  }
  let (xmin, xmax) = chart_domain_from_axis(self.x_axis, xlo, xhi, 0.04)
  let (ymin, ymax) = chart_domain_from_axis(self.y_axis, ylo, yhi, 0.06)
  { xmin, xmax, ymin, ymax }
}

///|
pub fn ChartDocument::residual_domain(self : ChartDocument) -> ChartDomain? {
  match self.residuals {
    None => None
    Some(res) => {
      let mut xlo = 0.0
      let mut xhi = 0.0
      let mut ylo = 0.0
      let mut yhi = 0.0
      let mut any = false
      for i in 0..<res.x_values.length() {
        let x = res.x_values[i]
        let y = res.residuals[i]
        if @c.r3_is_finite(x) && @c.r3_is_finite(y) {
          if !any {
            xlo = x
            xhi = x
            ylo = y
            yhi = y
            any = true
          } else {
            xlo = xlo.min(x)
            xhi = xhi.max(x)
            ylo = ylo.min(y)
            yhi = yhi.max(y)
          }
        }
      }
      if !any {
        None
      } else {
        let (ex0, ex1) = chart_expand_range(xlo, xhi)
        let (ey0, ey1) = chart_expand_range(ylo.min(0.0), yhi.max(0.0))
        let pad = (ey1 - ey0) * 0.1
        Some({ xmin: ex0, xmax: ex1, ymin: ey0 - pad, ymax: ey1 + pad })
      }
    }
  }
}

///|
/// Error bars as domain-space segments (x - xe, y)..(x + xe, y) and
/// (x, y - ye)..(x, y + ye).
pub fn ChartDocument::error_bar_segments(self : ChartDocument) -> Array[ChartSegment] {
  let out : Array[ChartSegment] = []
  for b in self.error_bars {
    if b.x_error > 0.0 {
      let pts = [
        { x: b.x - b.x_error, y: b.y, x_error: 0.0, y_error: 0.0, x_index: 0, row_key: "" },
        { x: b.x + b.x_error, y: b.y, x_error: 0.0, y_error: 0.0, x_index: 1, row_key: "" },
      ]
      out.push({ points: pts, break_reason: "" })
    }
    if b.y_error > 0.0 {
      let pts = [
        { x: b.x, y: b.y - b.y_error, x_error: 0.0, y_error: 0.0, x_index: 0, row_key: "" },
        { x: b.x, y: b.y + b.y_error, x_error: 0.0, y_error: 0.0, x_index: 1, row_key: "" },
      ]
      out.push({ points: pts, break_reason: "" })
    }
  }
  out
}
