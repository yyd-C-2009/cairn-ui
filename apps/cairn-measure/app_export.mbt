// R5 E06 chart/document exports: SVG (vector scene), figure_tikz and
// report_latex through the shared kernel export protocol.

///|
fn r5_hex_digit(v : UInt32) -> Char {
  let d = (v & 15U).to_int()
  if d < 10 {
    (48 + d).to_char().unwrap()
  } else {
    (97 + d - 10).to_char().unwrap()
  }
}

///|
fn r5_hex_color(argb : UInt32) -> String {
  let sb = StringBuilder()
  sb.write_char('#')
  sb.write_char(r5_hex_digit((argb >> 16) & 255U))
  sb.write_char(r5_hex_digit((argb >> 8) & 255U))
  sb.write_char(r5_hex_digit(argb & 255U))
  sb.to_string()
}

///|
fn r5_chart_palette_color(index : Int) -> String {
  let palette = [
    "#1f6feb", "#d97706", "#059669", "#7c3aed", "#db2777", "#0891b2",
  ]
  palette[index % palette.length()]
}

///|
fn r5_chart_export_points(seg : @chart_adapter.ChartSegment) -> Array[@json.Json]? {
  let out : Array[@json.Json] = []
  for p in seg.points {
    if p.x.is_finite() && p.y.is_finite() {
      let pm : Map[String, @json.Json] = Map([])
      pm["x"] = @json.Json::number(p.x)
      pm["y"] = @json.Json::number(p.y)
      out.push(@json.Json::object(pm))
    }
  }
  if out.length() >= 2 {
    Some(out)
  } else {
    None
  }
}

///|
fn r5_export_figure_model(
  doc : @chart_adapter.ChartDocument,
  hidden : Map[String, Bool],
  cell_id : String,
  caption : String,
  label_id : String,
  label_name : String,
  domain : @chart_adapter.ChartDomain,
  refs : @json.Json?,
) -> @json.Json {
  let doc2 = r5_chart_doc_with_hidden(doc, hidden)
  let root : Map[String, @json.Json] = Map([])
  match refs {
    Some(r) => root["refs"] = r
    None => ()
  }
  root["cellId"] = @json.Json::string(cell_id)
  root["title"] = @json.Json::string(doc2.title)
  if caption.trim().to_owned() != "" {
    root["caption"] = @json.Json::string(caption)
  }
  if label_id != "" {
    root["labelId"] = @json.Json::string(label_id)
  }
  if label_name != "" {
    root["labelName"] = @json.Json::string(label_name)
  }
  root["xLabel"] = @json.Json::string(doc2.x_axis.label)
  root["yLabel"] = @json.Json::string(doc2.y_axis.label)
  root["xUnit"] = @json.Json::string(doc2.x_axis.unit)
  root["yUnit"] = @json.Json::string(doc2.y_axis.unit)
  let mut xmin = domain.xmin
  let mut xmax = domain.xmax
  let mut ymin = domain.ymin
  let mut ymax = domain.ymax
  if !xmin.is_finite() || !xmax.is_finite() || xmin >= xmax {
    let d = doc2.resolved_domain()
    xmin = d.xmin
    xmax = d.xmax
  }
  if !ymin.is_finite() || !ymax.is_finite() || ymin >= ymax {
    let d = doc2.resolved_domain()
    ymin = d.ymin
    ymax = d.ymax
  }
  root["xMin"] = @json.Json::number(xmin)
  root["xMax"] = @json.Json::number(xmax)
  root["yMin"] = @json.Json::number(ymin)
  root["yMax"] = @json.Json::number(ymax)
  // Scatter points.
  let scatter_obj : Map[String, @json.Json] = Map([])
  let scatter_points : Array[@json.Json] = []
  let mut scatter_visible = false
  let mut scatter_legend = "Observed"
  let mut scatter_color = "#c0392b"
  match doc2.scatter {
    Some(sc) => {
      let l = if sc.legend != "" {
        sc.legend
      } else if sc.name != "" {
        sc.name
      } else {
        "Observed"
      }
      scatter_legend = l
      scatter_color = r5_hex_color(sc.color)
      if !sc.hidden && doc2.chart_kind != "plot" {
        for seg in sc.segments {
          for p in seg.points {
            if p.x.is_finite() && p.y.is_finite() {
              let pm : Map[String, @json.Json] = Map([])
              pm["x"] = @json.Json::number(p.x)
              pm["y"] = @json.Json::number(p.y)
              scatter_points.push(@json.Json::object(pm))
            }
          }
        }
        scatter_visible = scatter_points.length() > 0
      }
    }
    None => ()
  }
  scatter_obj["visible"] = @json.Json::boolean(scatter_visible)
  scatter_obj["legend"] = @json.Json::string(scatter_legend)
  scatter_obj["color"] = @json.Json::string(scatter_color)
  scatter_obj["marker"] = @json.Json::string("o")
  scatter_obj["points"] = @json.Json::array(scatter_points)
  root["scatter"] = @json.Json::object(scatter_obj)
  // Exportable curves.
  let curves_arr : Array[@json.Json] = []
  let mut ci = 0
  for s in doc2.series {
    ci = ci + 1
    if s.hidden || s.state != "ok" {
      continue
    }
    let segs_arr : Array[@json.Json] = []
    for seg in s.segments {
      match r5_chart_export_points(seg) {
        Some(pts) => segs_arr.push(@json.Json::array(pts))
        None => ()
      }
    }
    if segs_arr.length() == 0 {
      continue
    }
    let cm : Map[String, @json.Json] = Map([])
    cm["id"] = @json.Json::string(s.id)
    cm["name"] = @json.Json::string(
      if s.name != "" {
        s.name
      } else if s.expr != "" {
        s.expr
      } else {
        s.id
      },
    )
    cm["legend"] = @json.Json::string(
      if s.legend != "" {
        s.legend
      } else if s.name != "" {
        s.name
      } else {
        s.id
      },
    )
    let color = r5_hex_color(s.color)
    let safe_color = if color == "#000000" {
      r5_chart_palette_color(ci - 1)
    } else {
      color
    }
    cm["color"] = @json.Json::string(safe_color)
    let style = if s.style == "dashed" || s.style == "dotted" {
      s.style
    } else {
      "solid"
    }
    cm["style"] = @json.Json::string(style)
    cm["hidden"] = @json.Json::boolean(false)
    cm["segments"] = @json.Json::array(segs_arr)
    curves_arr.push(@json.Json::object(cm))
  }
  root["curves"] = @json.Json::array(curves_arr)
  @json.Json::object(root)
}

///|
fn r5_export_refs(doc : DocModel) -> @json.Json? {
  let labels = match doc.raw_get("labels") {
    Some(@json.Json::Array(arr)) => arr
    _ => return None
  }
  if labels.length() == 0 {
    return None
  }
  let out : Map[String, @json.Json] = Map([])
  for item in labels {
    match item {
      @json.Json::Object(lm) => {
        let name = json_str_or(lm, "name", "")
        if name == "" {
          continue
        }
        let id = json_str_or(lm, "id", "")
        let tm = match json_get_object(lm, "target") {
          Some(t) => t
          None => continue
        }
        let kind0 = json_str_or(tm, "kind", "")
        let cell_id = json_str_or(tm, "cellId", "")
        let layer_id = json_str_or(tm, "layerId", "")
        let kind = if kind0 == "chart" || kind0 == "layer" {
          "chart"
        } else if kind0 == "table" {
          "table"
        } else if kind0 == "row" || kind0 == "formula" || kind0 == "result" {
          kind0
        } else {
          "chart"
        }
        let seed = if cell_id != "" {
          cell_id
        } else if id != "" {
          id
        } else {
          name
        }
        let ref_seed = if id != "" { id } else { seed }
        let key = if kind == "chart" {
          "fig:" + seed
        } else if kind == "table" {
          "tab:" + seed
        } else {
          "ref:" + ref_seed
        }
        let rm : Map[String, @json.Json] = Map([])
        rm["kind"] = @json.Json::string(kind)
        rm["key"] = @json.Json::string(key)
        rm["text"] = @json.Json::string(json_str_or(lm, "display", name))
        rm["labelId"] = @json.Json::string(id)
        rm["cellId"] = @json.Json::string(cell_id)
        if layer_id != "" {
          rm["layerName"] = @json.Json::string(layer_id)
        }
        out[name] = @json.Json::object(rm)
      }
      _ => ()
    }
  }
  if out.is_empty() {
    None
  } else {
    Some(@json.Json::object(out))
  }
}

///|
fn r5_export_cell_meta(doc : DocModel, cell_id : String) -> (String, String, String) {
  let caption = match doc.raw_get("captions") {
    Some(@json.Json::Object(cm)) => json_str_or(cm, cell_id, "")
    _ => ""
  }
  let mut label_id = ""
  let mut label_name = ""
  match doc.raw_get("labels") {
    Some(@json.Json::Array(arr)) =>
      for item in arr {
        match item {
          @json.Json::Object(lm) =>
            match json_get_object(lm, "target") {
              Some(tm) =>
                if json_str_or(tm, "cellId", "") == cell_id {
                  label_id = json_str_or(lm, "id", "")
                  label_name = json_str_or(lm, "name", "")
                }
              None => ()
            }
          _ => ()
        }
      }
    _ => ()
  }
  (caption, label_id, label_name)
}

///|
fn AppRuntime::ensure_chart_doc_for(self : AppRuntime, cell_id : String) -> @chart_adapter.ChartDocument? {
  let rt = match self.model.cells.get(cell_id) {
    Some(r) => r
    None => return None
  }
  if rt.result_kind != "scatter" {
    return None
  }
  match rt.chart_doc {
    Some(d) => Some(d)
    None => {
      match rt.raw_result {
        Some(raw) =>
          match @chart_adapter.chart_document_from_json(raw.stringify()) {
            Ok(d) => {
              rt.chart_doc = Some(d)
              Some(d)
            }
            Err(_) => None
          }
        None => None
      }
    }
  }
}

///|
pub fn AppRuntime::primary_chart_cell(self : AppRuntime) -> String? {
  match self.model.focus_id {
    Some(fid) =>
      if self.ensure_chart_doc_for(fid) is Some(_) {
        return Some(fid)
      }
    None => ()
  }
  for cell in self.model.doc.cells {
    if self.ensure_chart_doc_for(cell.id) is Some(_) {
      return Some(cell.id)
    }
  }
  None
}

///|
pub fn AppRuntime::export_chart_svg_to(
  self : AppRuntime,
  cell_id : String,
  path : String,
) -> Result[String, String] {
  let cid = if cell_id != "" {
    cell_id
  } else {
    match self.primary_chart_cell() {
      Some(v) => v
      None => return Err("没有可导出的图表单元格")
    }
  }
  let doc = match self.ensure_chart_doc_for(cid) {
    Some(d) => d
    None => return Err("单元 " + cid + " 没有图表数据")
  }
  let rt = match self.model.cells.get(cid) {
    Some(r) => r
    None => return Err("缺少单元状态: " + cid)
  }
  let doc2 = r5_chart_doc_with_hidden(doc, rt.chart_hidden)
  let dark = self.model.settings.dark
  let theme = if dark {
    @vg.VectorThemeColors::dark()
  } else {
    @vg.VectorThemeColors::light()
  }
  let base = @chart_adapter.ChartSceneOptions::default()
  let opts = {
    ..base,
    width: 800.0,
    height: 480.0,
    theme,
    show_axes: true,
    show_grid: true,
    show_legend: true,
    show_residual: rt.chart_show_residual,
    font_size: 13.0,
    domain_override: rt.chart_domain,
  }
  let measure = self.host.as_measure()
  let scene_res = match doc2.build_scene(opts, measure) {
    Ok(r) => r
    Err(e) => return Err("图表场景生成失败: " + e)
  }
  let svg_opts = {
    ..@vg.VectorSvgOptions::default(),
    include_background: true,
    theme,
    precision: 3,
    title: doc2.title,
  }
  let svg = scene_res.scene.to_svg(svg_opts)
  if !svg.contains("<svg") || !svg.contains("</svg>") {
    return Err("SVG 输出格式无效")
  }
  match @runtime.r4_write_document_file(path, svg, false, false) {
    Err(e) => Err("写入 SVG 失败: " + e)
    Ok(_) => Ok("svg " + svg.length().to_string() + " 字节")
  }
}

///|
pub fn AppRuntime::export_tikz_to(
  self : AppRuntime,
  cell_id : String,
  path : String,
) -> Result[String, String] {
  let cid = if cell_id != "" {
    cell_id
  } else {
    match self.primary_chart_cell() {
      Some(v) => v
      None => return Err("没有可导出的图表单元格")
    }
  }
  let doc = match self.ensure_chart_doc_for(cid) {
    Some(d) => d
    None => return Err("单元 " + cid + " 没有图表数据")
  }
  let rt = match self.model.cells.get(cid) {
    Some(r) => r
    None => return Err("缺少单元状态: " + cid)
  }
  let domain = match rt.chart_domain {
    Some(d) => d
    None => doc.resolved_domain()
  }
  let (caption, label_id, label_name) = r5_export_cell_meta(self.model.doc, cid)
  let refs = r5_export_refs(self.model.doc)
  let model = r5_export_figure_model(
    doc, rt.chart_hidden, cid, caption, label_id, label_name, domain, refs,
  )
  let req : Map[String, @json.Json] = Map([])
  req["op"] = @json.Json::string("figure_tikz")
  req["language"] = @json.Json::string("0.1")
  req["mode"] = @json.Json::string("standalone")
  req["model"] = model
  let resp = kernel_request(@json.Json::object(req).stringify())
  let parsed = @json.parse(resp) catch {
    _ => return Err("figure_tikz 响应不是合法 JSON")
  }
  let rm = match parsed {
    @json.Json::Object(m) => m
    _ => return Err("figure_tikz 响应不是对象")
  }
  if !json_bool_or(rm, "ok", false) {
    let msg = match json_get_array(rm, "errors") {
      Some(arr) =>
        arr.map(fn(e) {
          match e {
            @json.Json::Object(em) => json_str_or(em, "message", "")
            _ => ""
          }
        }).join("; ")
      None => ""
    }
    return Err("figure_tikz 失败: " + msg)
  }
  let tex = if json_str_or(rm, "standalone", "") != "" {
    json_str_or(rm, "standalone", "")
  } else {
    json_str_or(rm, "tikz", "")
  }
  if !tex.contains("\\begin{tikzpicture}") {
    return Err("figure_tikz 输出缺少 tikzpicture")
  }
  match @runtime.r4_write_document_file(path, tex, false, false) {
    Err(e) => Err("写入 TikZ 失败: " + e)
    Ok(_) => Ok("tikz " + tex.length().to_string() + " 字节")
  }
}

///|
pub fn AppRuntime::export_report_legacy_to(
  self : AppRuntime,
  path : String,
) -> Result[String, String] {
  let blocks : Array[@json.Json] = []
  let refs_global = r5_export_refs(self.model.doc)
  for cell in self.model.doc.cells {
    match cell.kind {
      TextBlock => {
        let bm : Map[String, @json.Json] = Map([])
        bm["type"] = @json.Json::string("paragraph")
        bm["text"] = @json.Json::string(cell.source)
        blocks.push(@json.Json::object(bm))
      }
      FormulaBlock => {
        let bm : Map[String, @json.Json] = Map([])
        bm["type"] = @json.Json::string("paragraph")
        bm["text"] = @json.Json::string("公式: " + cell.source)
        blocks.push(@json.Json::object(bm))
      }
      CodeBlock =>
        if self.ensure_chart_doc_for(cell.id) is Some(doc) {
          let rt = self.model.cells.get(cell.id).unwrap()
          let domain = match rt.chart_domain {
            Some(d) => d
            None => doc.resolved_domain()
          }
          let (caption, label_id, label_name) = r5_export_cell_meta(
            self.model.doc, cell.id,
          )
          let model = r5_export_figure_model(
            doc, rt.chart_hidden, cell.id, caption, label_id, label_name, domain,
            refs_global,
          )
          let fm : Map[String, @json.Json] = Map([])
          fm["type"] = @json.Json::string("figure")
          fm["model"] = model
          blocks.push(@json.Json::object(fm))
        } else {
          let rt = self.model.cells.get(cell.id)
          let result_txt = match rt {
            Some(r) => r.result_text
            None => ""
          }
          let txt = if result_txt != "" {
            cell.source + "\n结果: " + result_txt
          } else {
            cell.source
          }
          let bm : Map[String, @json.Json] = Map([])
          bm["type"] = @json.Json::string("paragraph")
          bm["text"] = @json.Json::string(txt)
          blocks.push(@json.Json::object(bm))
        }
    }
  }
  let report : Map[String, @json.Json] = Map([])
  report["title"] = @json.Json::string(self.model.doc.title)
  report["toc"] = @json.Json::boolean(true)
  report["blocks"] = @json.Json::array(blocks)
  match refs_global {
    Some(r) => report["refs"] = r
    None => ()
  }
  let req : Map[String, @json.Json] = Map([])
  req["op"] = @json.Json::string("report_latex")
  req["language"] = @json.Json::string("0.1")
  req["report"] = @json.Json::object(report)
  let resp = kernel_request(@json.Json::object(req).stringify())
  let parsed = @json.parse(resp) catch {
    _ => return Err("report_latex 响应不是合法 JSON")
  }
  let rm = match parsed {
    @json.Json::Object(m) => m
    _ => return Err("report_latex 响应不是对象")
  }
  if !json_bool_or(rm, "ok", false) {
    let msg = match json_get_array(rm, "errors") {
      Some(arr) =>
        arr.map(fn(e) {
          match e {
            @json.Json::Object(em) => json_str_or(em, "message", "")
            _ => ""
          }
        }).join("; ")
      None => ""
    }
    return Err("report_latex 失败: " + msg)
  }
  let tex = json_str_or(rm, "tex", "")
  if !tex.contains("\\begin{document}") || !tex.contains("\\end{document}") {
    return Err("report_latex 输出缺少 document 环境")
  }
  match @runtime.r4_write_document_file(path, tex, false, false) {
    Err(e) => Err("写入报告失败: " + e)
    Ok(_) => Ok("report " + tex.length().to_string() + " 字节")
  }
}

///|
pub fn AppRuntime::export_with_dialog(
  self : AppRuntime,
  kind : String,
) -> Unit {
  let title = if kind == "svg" {
    "导出图表 SVG"
  } else if kind == "tikz" {
    "导出图表 TikZ"
  } else if kind == "table" {
    "导出表格 LaTeX"
  } else {
    "导出 LaTeX 报告"
  }
  let path = if self.suppress_dialogs {
    match self.test_save_path {
      Some(p) => p
      None => {
        self.set_status("导出已取消")
        return
      }
    }
  } else {
    match self.host.save_file(title) {
      Ok(res) =>
        if res.cancelled || res.paths.length() == 0 {
          self.set_status("导出已取消")
          return
        } else {
          res.paths[0]
        }
      Err(e) => {
        self.set_status("导出失败: " + e)
        return
      }
    }
  }
  let res = if kind == "svg" {
    self.export_chart_svg_to("", path)
  } else if kind == "tikz" {
    self.export_tikz_to("", path)
  } else if kind == "table" {
    self.export_table_latex_to("", path)
  } else {
    self.export_report_to(path)
  }
  match res {
    Ok(info) => self.set_status("已导出 " + path + "（" + info + "）")
    Err(e) => {
      self.set_banner("导出失败: " + e)
      self.set_status("导出失败")
    }
  }
  self.dirty = true
}
