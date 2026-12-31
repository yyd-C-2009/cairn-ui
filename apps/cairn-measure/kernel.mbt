// E01 kernel adapter: builds protocol requests from the real .cmeasure
// document model, calls the shared kernel `protocol.handle_request` and parses
// its response. No evaluation logic lives here.

///|
pub struct KernelCellError {
  pub code : String
  pub message : String
  pub hint : String
  pub line : Int
  pub col_start : Int
  pub col_end : Int
}

///|
pub struct KernelOutcome {
  pub ok : Bool
  pub results : Map[String, String]
  pub kinds : Map[String, String]
  pub raw : Map[String, @json.Json]
  pub errors : Map[String, Array[KernelCellError]]
  pub file_errors : Array[KernelCellError]
  pub raw_text : String
  pub request_doc_id : String
  pub request_version : Int64
}

///|
pub fn KernelCellError::format(self : KernelCellError) -> String {
  let mut loc = "第 " + self.line.to_string() + " 行"
  if self.col_start > 0 {
    loc = loc + " " + self.col_start.to_string() + "–" + self.col_end.to_string() + " 列"
  }
  let hint = if self.hint != "" {
    "（提示：" + self.hint + "）"
  } else {
    ""
  }
  "[" + self.code + "] " + loc + "：" + self.message + hint
}

///|
pub fn build_run_request(doc : DocModel) -> String {
  let live : Map[String, Bool] = Map([])
  for c in doc.cells {
    live[c.id] = true
  }
  let payload : Map[String, @json.Json] = Map([])
  payload["op"] = @json.Json::string("run")
  payload["language"] = @json.Json::string("0.1")
  payload["clientDocumentId"] = @json.Json::string(doc.id)
  payload["clientVersion"] = @json.Json::number(doc.version.to_double())
  let sampling : Map[String, @json.Json] = Map([])
  sampling["tolerance"] = @json.Json::number(0.000001)
  sampling["maxSamples"] = @json.Json::number(4096.0)
  payload["sampling"] = @json.Json::object(sampling)
  let cells_arr : Array[@json.Json] = []
  for c in doc.cells {
    if c.kind is CodeBlock && !c.source.trim().to_owned().is_empty() {
      let cm : Map[String, @json.Json] = Map([])
      cm["id"] = @json.Json::string(c.id)
      cm["source"] = @json.Json::string(c.source)
      cells_arr.push(@json.Json::object(cm))
    }
  }
  payload["cells"] = @json.Json::array(cells_arr)
  match doc.raw_get("labels") {
    Some(@json.Json::Array(arr)) => {
      let labels_arr : Array[@json.Json] = []
      for item in arr {
        match item {
          @json.Json::Object(lm) => {
            let origin = json_str_or(lm, "origin", "")
            if origin == "expr" {
              continue
            }
            match json_get_object(lm, "target") {
              Some(tm) => {
                let cell = json_str_or(tm, "cellId", "")
                if cell == "" || !live.contains(cell) {
                  continue
                }
                let name = json_str_or(lm, "name", "")
                let kind = match json_get_string(tm, "kind") {
                  Some(s) if s != "" => s
                  _ => "result"
                }
                let out : Map[String, @json.Json] = Map([])
                out["name"] = @json.Json::string(name)
                out["cell"] = @json.Json::string(cell)
                out["kind"] = @json.Json::string(kind)
                match json_get_string(tm, "layerId") {
                  Some(lid) =>
                    if lid != "" {
                      out["layerId"] = @json.Json::string(lid)
                    }
                  None => ()
                }
                labels_arr.push(@json.Json::object(out))
              }
              None => ()
            }
          }
          _ => ()
        }
      }
      if labels_arr.length() > 0 {
        payload["labels"] = @json.Json::array(labels_arr)
      }
    }
    _ => ()
  }
  match doc.raw_get("settings") {
    Some(@json.Json::Object(sm)) => {
      match sm.get("scatterUI") {
        Some(@json.Json::Object(sui)) => {
          let overlays : Map[String, @json.Json] = Map([])
          for cell_id, uiv in sui {
            match uiv {
              @json.Json::Object(ui) => {
                let mode = match json_get_string(ui, "mode") {
                  Some(s) if s != "" => s
                  _ => "formula"
                }
                if mode == "manual" || mode == "table" || !live.contains(cell_id) {
                  continue
                }
                match json_get_array(ui, "layers") {
                  Some(layers) => {
                    let out_layers : Array[@json.Json] = []
                    for lv in layers {
                      match lv {
                        @json.Json::Object(lm) => {
                          let id = match json_get_string(lm, "id") {
                            Some(s) if s != "" => s
                            _ => ""
                          }
                          if id == "" {
                            continue
                          }
                          let expr = json_str_or(lm, "expr", "")
                          let name = match json_get_string(lm, "name") {
                            Some(s) if s != "" => s
                            _ =>
                              if expr != "" {
                                expr
                              } else {
                                id
                              }
                          }
                          let color = json_str_or(lm, "color", "")
                          let style = json_str_or(lm, "style", "")
                          let hidden = match lm.get("hidden") {
                            Some(@json.Json::True) => true
                            _ => false
                          }
                          let lo : Map[String, @json.Json] = Map([])
                          lo["id"] = @json.Json::string(id)
                          lo["name"] = @json.Json::string(name)
                          lo["expr"] = @json.Json::string(expr)
                          lo["color"] = @json.Json::string(color)
                          lo["style"] = @json.Json::string(style)
                          lo["hidden"] = @json.Json::boolean(hidden)
                          out_layers.push(@json.Json::object(lo))
                        }
                        _ => ()
                      }
                    }
                    if out_layers.length() > 0 {
                      overlays[cell_id] = @json.Json::array(out_layers)
                    }
                  }
                  None => ()
                }
              }
              _ => ()
            }
          }
          if overlays.size() > 0 {
            payload["overlays"] = @json.Json::object(overlays)
          }
        }
        _ => ()
      }
      match sm.get("datasets") {
        Some(@json.Json::Object(dm)) =>
          if dm.size() > 0 {
            payload["datasets"] = @json.Json::object(dm)
          }
        _ => ()
      }
    }
    _ => ()
  }
  @json.Json::object(payload).stringify()
}

///|
fn kernel_parse_error_obj(j : @json.Json) -> (String, KernelCellError) {
  match j {
    @json.Json::Object(m) => {
      let code = json_str_or(m, "code", "error")
      let cell = json_str_or(m, "cell", "")
      let message = json_str_or(m, "message", "")
      let hint = json_str_or(m, "hint", "")
      let line = match json_get_number(m, "line") {
        Some(v) => if v < 1.0 { 1 } else { v.round().to_int() }
        None => 1
      }
      let c1 = match json_get_number(m, "col_start") {
        Some(v) => if v < 1.0 { 1 } else { v.round().to_int() }
        None => 1
      }
      let c2 = match json_get_number(m, "col_end") {
        Some(v) => if v < 1.0 { c1 } else { v.round().to_int() }
        None => c1
      }
      (cell, { code, message, hint, line, col_start: c1, col_end: c2 })
    }
    _ => (
      "",
      { code: "error", message: "无法解析错误对象", hint: "", line: 1, col_start: 1, col_end: 1 },
    )
  }
}

///|
fn summarize_scalar(r : @json.Json, digits : Int, notation : String) -> String {
  match r {
    @json.Json::Object(m) => summarize_result_object(m, digits, notation)
    @json.Json::String(s) => s
    @json.Json::Number(v, ..) => fmt_real(v, notation)
    _ => truncate_text(r.stringify(), 64)
  }
}

///|
fn summarize_result_object(m : Map[String, @json.Json], digits : Int, notation : String) -> String {
  let kind = json_str_or(m, "kind", "")
  match kind {
    "int" => json_str_or(m, "value", "0")
    "real" =>
      match json_get_number(m, "value") {
        Some(v) => fmt_real(v, notation)
        None => "—"
      }
    "measure" => {
      let v = json_num_or(m, "value", 0.0)
      let u = json_num_or(m, "uncertainty", 0.0)
      let unit = json_str_or(m, "unit", "")
      fmt_measure(v, u, unit, digits, notation)
    }
    "bool" =>
      match m.get("value") {
        Some(@json.Json::True) => "true"
        Some(@json.Json::False) => "false"
        _ => "?"
      }
    "missing" => "_"
    "declaration" => {
      let name = json_str_or(m, "name", "?")
      let assigned = json_bool_or(m, "assigned", true)
      let unit = json_str_or(m, "unit", "")
      let ut = if unit != "" { " @ " + unit } else { "" }
      "var " + name + ut + (if assigned { "" } else { "（未赋值）" })
    }
    "iterator" => {
      let variable = json_str_or(m, "variable", "?")
      let source = json_str_or(m, "source", "?")
      let n = match json_get_array(m, "items") {
        Some(a) => a.length()
        None => 0
      }
      variable + " in " + source + "（" + n.to_string() + " 项）"
    }
    "formula" => json_str_or(m, "signature", "公式")
    "sequence" => {
      let items = match json_get_array(m, "items") {
        Some(a) => a
        None => []
      }
      let parts : Array[String] = []
      let limit = if items.length() < 16 { items.length() } else { 16 }
      for i = 0; i < limit; i = i + 1 {
        parts.push(summarize_scalar(items[i], digits, notation))
      }
      let body = parts.join(", ")
      let suffix = if items.length() > limit { ", …" } else { "" }
      "{" + body + suffix + "}"
    }
    "table" => {
      let rows = match json_get_number(m, "rowCount") {
        Some(v) => v.round().to_int()
        None =>
          match json_get_array(m, "rowKeys") {
            Some(a) => a.length()
            None => 0
          }
      }
      let cols = match json_get_array(m, "columns") {
        Some(a) => a.length()
        None => 0
      }
      "表格 " + rows.to_string() + " 行 × " + cols.to_string() + " 列"
    }
    "scatter" => {
      let title = json_str_or(m, "title", "")
      let chart_kind = json_str_or(m, "chartKind", "")
      let points = match json_get_array(m, "points") {
        Some(a) => a.length()
        None => 0
      }
      let curves = match json_get_array(m, "curves") {
        Some(a) => a.length()
        None => 0
      }
      let head = if title != "" {
        title
      } else {
        let xl = json_str_or(m, "xLabel", "")
        let yl = json_str_or(m, "yLabel", "")
        xl + " 对 " + yl
      }
      let ck = if chart_kind == "" { "scatter" } else { chart_kind }
      let mut s = "图表：" + head + "（" + ck + "，" + points.to_string() + " 点，" + curves.to_string() + " 条曲线）"
      match m.get("fitnl") {
        Some(@json.Json::Object(fm)) => {
          let parts : Array[String] = []
          for p in match json_get_array(fm, "params") {
            Some(a) => a
            None => []
          } {
            match p {
              @json.Json::Object(pm) => {
                let name = json_str_or(pm, "name", "?")
                let v = match json_get_number(pm, "value") {
                  Some(x) => fmt_real(x, notation)
                  None => "—"
                }
                let se = match json_get_number(pm, "se") {
                  Some(x) => " ± " + fmt_real(x, notation)
                  None => ""
                }
                parts.push(name + "=" + v + se)
              }
              _ => ()
            }
          }
          s = s + "；拟合：" + parts.join("，")
        }
        _ => ()
      }
      match m.get("spectrum") {
        Some(@json.Json::Object(sp)) => {
          let peaks = match json_get_array(sp, "peaks") {
            Some(a) => a.length()
            None => 0
          }
          s = s + "；光谱：" + peaks.to_string() + " 峰"
        }
        _ => ()
      }
      s
    }
    "solution" => {
      let summary = json_str_or(m, "summary", "")
      if summary != "" {
        summary
      } else {
        let status = json_str_or(m, "status", "")
        if status != "" {
          "求解：" + status
        } else {
          "求解：" + truncate_text(m.get("id").map(fn(j) { j.stringify() }).unwrap_or("—"), 160)
        }
      }
    }
    _ => truncate_text(@json.Json::object(m).stringify(), 200)
  }
}

///|
pub fn summarize_result(r : @json.Json, digits : Int, notation : String) -> String {
  match r {
    @json.Json::Object(m) => summarize_result_object(m, digits, notation)
    _ => truncate_text(r.stringify(), 200)
  }
}

///|
pub fn parse_kernel_response(
  text : String,
  digits : Int,
  notation : String,
  doc_id : String,
  version : Int64,
) -> Result[KernelOutcome, String] {
  let cleaned = if text.length() > 0 && text[0].to_int() == 0xFEFF {
    text[1:].to_string()
  } else {
    text
  }
  let parsed = @json.parse(cleaned) catch {
    e => return Err("内核响应不是合法 JSON: " + e.to_string())
  }
  let m = match parsed {
    @json.Json::Object(o) => o
    _ => return Err("内核响应顶层不是 JSON 对象")
  }
  let ok = match m.get("ok") {
    Some(@json.Json::True) => true
    _ => false
  }
  let results : Map[String, String] = Map([])
  let kinds : Map[String, String] = Map([])
  let raws : Map[String, @json.Json] = Map([])
  match json_get_array(m, "results") {
    Some(arr) =>
      for r in arr {
        match r {
          @json.Json::Object(rm) => {
            let id = json_str_or(rm, "id", "")
            if id != "" {
              let kind = json_str_or(rm, "kind", "")
              results[id] = summarize_result(r, digits, notation)
              kinds[id] = kind
              raws[id] = r
            }
          }
          _ => ()
        }
      }
    None => ()
  }
  let errors : Map[String, Array[KernelCellError]] = Map([])
  let file_errors : Array[KernelCellError] = []
  match json_get_array(m, "errors") {
    Some(arr) =>
      for e in arr {
        match e {
          @json.Json::Object(_) => {
            let (cell, info) = kernel_parse_error_obj(e)
            if cell == "" {
              file_errors.push(info)
            } else {
              match errors.get(cell) {
                Some(list) => list.push(info)
                None => errors[cell] = [info]
              }
            }
          }
          _ => ()
        }
      }
    None => ()
  }
  Ok({
    ok,
    results,
    kinds,
    raw: raws,
    errors,
    file_errors,
    raw_text: text,
    request_doc_id: doc_id,
    request_version: version,
  })
}

///|
/// Runs the kernel directly through the linked shared protocol package. The
/// response carries the request's document id/version so callers can reject
/// stale results before applying them.
pub fn run_kernel_direct(doc : DocModel) -> Result[KernelOutcome, String] {
  let req = build_run_request(doc)
  let resp = @protocol.handle_request(req)
  let (digits, notation) = doc.display_options()
  parse_kernel_response(resp, digits, notation, doc.id, doc.version)
}

///|
/// Runs an arbitrary protocol request through the linked kernel (used for
/// import_preview / export requests).
pub fn kernel_request(req_json : String) -> String {
  @protocol.handle_request(req_json)
}
