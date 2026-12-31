// R5 phase 2 native table model: parses kernel table results into typed
// display rows, mirrors the Web table formatting/tableUI contract for native
// rendering and builds kernel `table_latex` requests/exports.

///|
pub struct TableColumnUI {
  pub mut hidden : Bool
  pub mut title : String
  pub mut format : String
  pub mut align : String
}

///|
pub fn TableColumnUI::make() -> TableColumnUI {
  { hidden: false, title: "", format: "auto", align: "auto" }
}

///|
pub struct TableUI {
  pub mut title : String
  pub columns : Map[String, TableColumnUI]
}

///|
pub fn TableUI::make() -> TableUI {
  { title: "", columns: Map([]) }
}

///|
pub fn TableUI::column(self : TableUI, key : String) -> TableColumnUI {
  match self.columns.get(key) {
    Some(c) => c
    None => TableColumnUI::make()
  }
}

///|
pub struct TableDisplayCell {
  pub text : String
  pub state : String
}

///|
pub struct TableDisplayColumn {
  pub key : String
  pub title : String
  pub unit : String
  pub format : String
  pub align : String
  pub cells : Array[TableDisplayCell]
}

///|
pub struct TableDisplay {
  pub cell_id : String
  pub title : String
  pub domain : String
  pub row_keys : Array[String]
  pub row_count : Int
  pub columns : Array[TableDisplayColumn]
  pub hidden_column_count : Int
  pub total_column_count : Int
}

///|
pub fn TableDisplay::has_visible_columns(self : TableDisplay) -> Bool {
  self.columns.length() > 0
}

///|
pub fn TableDisplay::header_text(self : TableDisplay, col_idx : Int) -> String {
  if col_idx < 0 || col_idx >= self.columns.length() {
    return ""
  }
  let col = self.columns[col_idx]
  if col.unit == "" {
    col.title
  } else {
    col.title + " (" + col.unit + ")"
  }
}

///|
fn r5_table_clamp_int(v : Int, lo : Int, hi : Int, dflt : Int) -> Int {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
fn r5_table_format_spec_int(
  s : String,
  lo : Int,
  hi : Int,
  dflt : Int,
) -> Int {
  let parsed = @string.parse_int(s) catch { _ => dflt }
  r5_table_clamp_int(parsed, lo, hi, dflt)
}

///|
fn r5_table_trim_mantissa(s : String) -> String {
  if !s.contains(".") {
    return s
  }
  let mut out = s
  while out.has_suffix("0") {
    out = out.substring(start=0, end=out.length() - 1)
  }
  if out.has_suffix(".") {
    out = out.substring(start=0, end=out.length() - 1)
  }
  if out == "" || out == "-" {
    "0"
  } else {
    out
  }
}

///|
fn r5_table_fmt_fixed(v : Double, d : Int) -> String {
  fmt_fixed(v, r5_table_clamp_int(d, 0, 12, 2))
}

///|
fn r5_table_sig_round(x : Double, digits : Int) -> (Double, Int, String) {
  if !x.is_finite() {
    return (x, 0, "—")
  }
  if x == 0.0 {
    return (0.0, 0, "0")
  }
  let n = r5_table_clamp_int(digits, 1, 12, 3)
  let exp = @math.log10(abs_d(x)).floor().to_int()
  let mut decimals = n - 1 - exp
  let mut value = round_to(x, decimals)
  let exp2 = if value == 0.0 {
    exp
  } else {
    @math.log10(abs_d(value)).floor().to_int()
  }
  if exp2 != exp {
    decimals = n - 1 - exp2
    value = round_to(x, decimals)
  }
  (value, decimals, r5_table_fmt_fixed(value, decimals))
}

///|
pub fn r5_table_format_sci(v : Double, digits : Int) -> String {
  if !v.is_finite() {
    return "—"
  }
  if v == 0.0 {
    return "0"
  }
  let n = r5_table_clamp_int(digits, 1, 12, 6)
  let k = @math.log10(abs_d(v)).floor().to_int()
  let mant = v / pow10i(k)
  let ms = r5_table_trim_mantissa(fmt_fixed(mant, n - 1))
  ms + "×10^" + k.to_string()
}

///|
pub fn r5_table_fmt_real_plain(v : Double) -> String {
  if !v.is_finite() {
    return "—"
  }
  let e = if v == 0.0 {
    0
  } else {
    @math.log10(abs_d(v)).floor().to_int()
  }
  if v != 0.0 && (e < -6 || e >= 7) {
    return r5_table_format_sci(v, 6)
  }
  if v == v.floor() && abs_d(v) < 1.0e15 {
    let iv = v.round()
    if iv == 0.0 {
      "0"
    } else {
      iv.to_string()
    }
  } else {
    let dec = (9 - e).max(0).min(12)
    r5_table_trim_mantissa(fmt_fixed(v, dec))
  }
}

///|
pub fn r5_table_format_real(
  v : Double,
  format : String,
  digits : Int,
  notation : String,
) -> String {
  if !v.is_finite() {
    return "—"
  }
  let f = if format == "" { "auto" } else { format }
  if f.has_prefix("fixed:") {
    let d = r5_table_format_spec_int(f[6:].to_owned(), 0, 12, 2)
    return fmt_fixed(v, d)
  }
  if f.has_prefix("sig:") {
    let n = r5_table_format_spec_int(f[4:].to_owned(), 1, 12, 3)
    let (_, _, text) = r5_table_sig_round(v, n)
    return text
  }
  if f == "sci" {
    return r5_table_format_sci(v, 6)
  }
  if notation == "sci" || (notation == "auto" && needs_sci(v)) {
    return r5_table_format_sci(v, 6)
  }
  r5_table_fmt_real_plain(v)
}

///|
pub fn r5_table_format_measure(
  value : Double,
  uncertainty : Double,
  unit : String,
  format : String,
  digits : Int,
  notation : String,
) -> String {
  if !value.is_finite() {
    return "—"
  }
  let u = if uncertainty.is_finite() { uncertainty } else { 0.0 }
  let f = if format == "" { "auto" } else { format }
  let unit_text = if unit == "" { "" } else { " " + unit }
  let ud = r5_table_clamp_int(digits, 1, 3, 2)
  if f.has_prefix("fixed:") {
    let d = r5_table_format_spec_int(f[6:].to_owned(), 0, 12, 2)
    return "(" +
      fmt_fixed(value, d) +
      " ± " +
      fmt_fixed(u, d) +
      ")" +
      unit_text
  }
  if f.has_prefix("sig:") {
    let n = r5_table_format_spec_int(f[4:].to_owned(), 1, 12, 3)
    let e = if u > 0.0 {
      @math.log10(u).floor().to_int()
    } else {
      0
    }
    let dec = (n - 1 - e).max(0)
    return "(" +
      r5_table_fmt_fixed(value, dec) +
      " ± " +
      r5_table_fmt_fixed(u, dec) +
      ")" +
      unit_text
  }
  if f == "sci" || notation == "sci" || (notation == "auto" && needs_sci(value)) {
    let k = if value == 0.0 {
      0
    } else {
      @math.log10(abs_d(value)).floor().to_int()
    }
    let scale = pow10i(k)
    let cm = value / scale
    let um = u / scale
    let (_, ur_dec, ur_text) = r5_table_sig_round(um, ud)
    let cm_text = r5_table_fmt_fixed(cm, ur_dec.max(-20))
    return "(" +
      cm_text +
      " ± " +
      ur_text +
      ")×10^" +
      k.to_string() +
      unit_text
  }
  if u > 0.0 {
    let (_, ur_dec, ur_text) = r5_table_sig_round(u, ud)
    let c_text = r5_table_fmt_fixed(value, ur_dec.max(-20))
    return "(" + c_text + " ± " + ur_text + ")" + unit_text
  }
  r5_table_fmt_real_plain(value) + unit_text
}

///|
fn r5_table_scalar_text(j : @json.Json) -> String {
  match j {
    @json.Json::String(s) => s
    @json.Json::Number(v, ..) => r5_table_fmt_real_plain(v)
    @json.Json::True => "true"
    @json.Json::False => "false"
    _ => "—"
  }
}

///|
pub fn r5_table_format_cell_value(
  value : @json.Json?,
  format : String,
  digits : Int,
  notation : String,
) -> String {
  match value {
    None => ""
    Some(v) =>
      match v {
        @json.Json::Object(m) =>
          match json_str_or(m, "kind", "") {
            "int" => json_scalar_text(m, "value", "—")
            "real" =>
              match json_get_number(m, "value") {
                Some(x) => r5_table_format_real(x, format, digits, notation)
                None => "—"
              }
            "measure" =>
              match json_get_number(m, "value") {
                Some(x) => {
                  let u = json_num_or(m, "uncertainty", 0.0)
                  let unit = json_str_or(m, "unit", "")
                  r5_table_format_measure(x, u, unit, format, digits, notation)
                }
                None => "—"
              }
            "bool" =>
              match json_get_bool(m, "value") {
                Some(b) => if b { "true" } else { "false" }
                None => json_scalar_text(m, "value", "—")
              }
            "string" => json_scalar_text(m, "value", "")
            "sequence" =>
              match json_get_array(m, "items") {
                Some(items) =>
                  items.map(fn(item) { r5_table_scalar_text(item) }).join(", ")
                None => "—"
              }
            "" => ""
            _ => "—"
          }
        _ => r5_table_scalar_text(v)
      }
  }
}

///|
pub fn r5_table_ui_parse(raw : @json.Json?) -> TableUI {
  let ui = TableUI::make()
  match raw {
    Some(@json.Json::Object(m)) => {
      let title = json_str_or(m, "title", "")
      if title != "" {
        ui.title = title
      }
      match json_get_object(m, "columns") {
        Some(cols) =>
          for key, cv in cols {
            match cv {
              @json.Json::Object(cm) => {
                let cu = TableColumnUI::make()
                let mut any = false
                if json_bool_or(cm, "hidden", false) {
                  cu.hidden = true
                  any = true
                }
                let t = json_str_or(cm, "title", "")
                if t.trim().to_owned() != "" {
                  cu.title = t
                  any = true
                }
                let f = json_str_or(cm, "format", "")
                if f != "" && f != "auto" {
                  cu.format = f
                  any = true
                }
                let a = json_str_or(cm, "align", "")
                if a != "" && a != "auto" {
                  cu.align = a
                  any = true
                }
                if any {
                  ui.columns.set(key, cu)
                }
              }
              _ => ()
            }
          }
        None => ()
      }
    }
    _ => ()
  }
  ui
}

///|
pub fn DocModel::table_ui_for(self : DocModel, cell_id : String) -> TableUI {
  let sm = self.settings_map()
  match sm.get("tableUI") {
    Some(@json.Json::Object(all)) =>
      match all.get(cell_id) {
        Some(raw) => r5_table_ui_parse(Some(raw))
        None => TableUI::make()
      }
    _ => TableUI::make()
  }
}

///|
pub fn DocModel::table_ui_settings_map(self : DocModel) -> Map[String, @json.Json] {
  let sm = self.settings_map()
  match sm.get("tableUI") {
    Some(@json.Json::Object(all)) => all
    _ => Map([])
  }
}

///|
/// Store a normalized table UI back into settings.tableUI preserving all other
/// document settings and unknown fields. The cell entry is rebuilt from the
/// normalized UI (non-empty columns/title only).
pub fn DocModel::set_table_ui(
  self : DocModel,
  cell_id : String,
  ui : TableUI,
) -> Unit {
  let all = json_copy_map(self.table_ui_settings_map())
  let entry : Map[String, @json.Json] = Map([])
  if ui.title != "" {
    entry["title"] = @json.Json::string(ui.title)
  }
  let cols : Map[String, @json.Json] = Map([])
  for key, cu in ui.columns {
    let cm : Map[String, @json.Json] = Map([])
    if cu.hidden {
      cm["hidden"] = @json.Json::boolean(true)
    }
    if cu.title.trim().to_owned() != "" {
      cm["title"] = @json.Json::string(cu.title)
    }
    if cu.format != "" && cu.format != "auto" {
      cm["format"] = @json.Json::string(cu.format)
    }
    if cu.align != "" && cu.align != "auto" {
      cm["align"] = @json.Json::string(cu.align)
    }
    if !cm.is_empty() {
      cols[key] = @json.Json::object(cm)
    }
  }
  if !cols.is_empty() {
    entry["columns"] = @json.Json::object(cols)
  }
  if entry.is_empty() {
    ignore(all.remove(cell_id))
  } else {
    all[cell_id] = @json.Json::object(entry)
  }
  self.set_setting("tableUI", @json.Json::object(all))
}

///|
fn r5_table_col_ui(ui : TableUI, key : String) -> TableColumnUI {
  match ui.columns.get(key) {
    Some(c) => c
    None => TableColumnUI::make()
  }
}

///|
/// Parse a kernel table result (raw result JSON) into display rows using the
/// document's tableUI overrides and effective display precision.
pub fn r5_table_view_parse(
  cell_id : String,
  raw : @json.Json,
  ui : TableUI,
  digits : Int,
  notation : String,
) -> TableDisplay {
  let empty : TableDisplay = {
    cell_id,
    title: "",
    domain: "",
    row_keys: [],
    row_count: 0,
    columns: [],
    hidden_column_count: 0,
    total_column_count: 0,
  }
  let m = match raw {
    @json.Json::Object(m) => m
    _ => return empty
  }
  let has_cols = json_get_array(m, "columns") is Some(_)
  if json_str_or(m, "kind", "") != "table" && !has_cols {
    return empty
  }
  let title = json_str_or(m, "title", "")
  let domain = json_str_or(m, "domain", "")
  let row_keys : Array[String] = []
  match json_get_array(m, "rowKeys") {
    Some(arr) =>
      for item in arr {
        row_keys.push(r5_table_scalar_text(item))
      }
    None => ()
  }
  let cols_json = match json_get_array(m, "columns") {
    Some(a) => a
    None => []
  }
  let mut row_count = match json_get_number(m, "rowCount") {
    Some(v) => v.round().to_int().max(0)
    None => row_keys.length()
  }
  let mut max_cells = 0
  for cj in cols_json {
    match cj {
      @json.Json::Object(cm) =>
        match json_get_array(cm, "cells") {
          Some(cells) =>
            if cells.length() > max_cells {
              max_cells = cells.length()
            }
          None => ()
        }
      _ => ()
    }
  }
  if row_count < max_cells {
    row_count = max_cells
  }
  if row_keys.length() < row_count {
    let start = row_keys.length()
    for i = start; i < row_count; i = i + 1 {
      row_keys.push((i + 1).to_string())
    }
  }
  let display_cols : Array[TableDisplayColumn] = []
  let mut hidden_count = 0
  let mut total_cols = 0
  for cj in cols_json {
    match cj {
      @json.Json::Object(cm) => {
        total_cols = total_cols + 1
        let key = json_str_or(cm, "key", "")
        let col_hidden = json_bool_or(cm, "hidden", false)
        let cu = r5_table_col_ui(ui, key)
        let hidden = col_hidden || cu.hidden
        if hidden {
          hidden_count = hidden_count + 1
          continue
        }
        let col_title_raw = json_str_or(cm, "title", "")
        let col_name = json_str_or(cm, "name", "")
        let title0 = if cu.title != "" {
          cu.title
        } else if col_title_raw.trim().to_owned() != "" {
          col_title_raw
        } else if col_name != "" {
          col_name
        } else {
          key
        }
        let col_format = json_str_or(cm, "format", "auto")
        let col_align = json_str_or(cm, "align", "auto")
        let format = if cu.format != "" && cu.format != "auto" {
          cu.format
        } else {
          col_format
        }
        let align = if cu.align != "" && cu.align != "auto" {
          cu.align
        } else {
          col_align
        }
        let unit = json_str_or(cm, "unit", "")
        let cells_json = match json_get_array(cm, "cells") {
          Some(a) => a
          None => []
        }
        let cells : Array[TableDisplayCell] = []
        for r = 0; r < row_count; r = r + 1 {
          if r >= cells_json.length() {
            cells.push({ text: "—", state: "missing" })
          } else {
            match cells_json[r] {
              @json.Json::Object(cellm) => {
                let raw_state = json_str_or(cellm, "state", "missing")
                let state = if col_hidden {
                  "hidden"
                } else if raw_state == "valid" || raw_state == "missing" ||
                  raw_state == "unselected" || raw_state == "hidden" {
                  raw_state
                } else {
                  "missing"
                }
                let value = cellm.get("value")
                if state == "missing" {
                  cells.push({ text: "—", state })
                } else if state == "unselected" {
                  let vt = r5_table_format_cell_value(
                    value, format, digits, notation,
                  )
                  cells.push({ text: vt + " ⊘", state })
                } else if state == "hidden" {
                  cells.push({ text: "", state })
                } else {
                  let vt = r5_table_format_cell_value(
                    value, format, digits, notation,
                  )
                  cells.push({ text: vt, state })
                }
              }
              _ => cells.push({ text: "—", state: "missing" })
            }
          }
        }
        display_cols.push({
          key,
          title: title0,
          unit,
          format,
          align,
          cells,
        })
      }
      _ => ()
    }
  }
  {
    cell_id,
    title,
    domain,
    row_keys,
    row_count,
    columns: display_cols,
    hidden_column_count: hidden_count,
    total_column_count: total_cols,
  }
}

///|
pub fn r5_table_view_for(
  doc : DocModel,
  cell_id : String,
  raw : @json.Json,
) -> TableDisplay {
  let ui = doc.table_ui_for(cell_id)
  let (digits, notation) = doc.display_options()
  r5_table_view_parse(cell_id, raw, ui, digits, notation)
}

///|
/// Build the `options` object passed to kernel `table_latex` from tableUI and
/// effective display settings (mirrors Web buildTableLatexOptions).
pub fn r5_table_latex_options(
  doc : DocModel,
  cell_id : String,
  raw : @json.Json,
) -> @json.Json {
  let ui = doc.table_ui_for(cell_id)
  let (digits, notation) = doc.display_options()
  let hidden : Array[@json.Json] = []
  let titles : Map[String, @json.Json] = Map([])
  let formats : Map[String, @json.Json] = Map([])
  let align : Map[String, @json.Json] = Map([])
  let raw_m = match raw {
    @json.Json::Object(m) => m
    _ => Map([])
  }
  match json_get_array(raw_m, "columns") {
    Some(cols) =>
      for cj in cols {
        match cj {
          @json.Json::Object(cm) => {
            let key = json_str_or(cm, "key", "")
            if key == "" {
              continue
            }
            let cu = r5_table_col_ui(ui, key)
            let col_hidden = json_bool_or(cm, "hidden", false)
            if cu.hidden || col_hidden {
              hidden.push(@json.Json::string(key))
            }
            if cu.title != "" {
              titles[key] = @json.Json::string(cu.title)
            }
            if cu.format != "" && cu.format != "auto" {
              formats[key] = @json.Json::string(cu.format)
            }
            if cu.align != "" && cu.align != "auto" {
              align[key] = @json.Json::string(cu.align)
            }
          }
          _ => ()
        }
      }
    None => ()
  }
  let opts : Map[String, @json.Json] = Map([])
  opts["hidden"] = @json.Json::array(hidden)
  opts["titles"] = @json.Json::object(titles)
  opts["formats"] = @json.Json::object(formats)
  opts["align"] = @json.Json::object(align)
  opts["uncertaintyDigits"] = @json.Json::number(digits.to_double())
  opts["notation"] = @json.Json::string(notation)
  @json.Json::object(opts)
}

///|
/// Build a kernel `table_latex` request for one table cell. Replays the
/// document cells so the kernel resolves dependencies and formats the table
/// using the shared r2_table_latex implementation.
pub fn r5_table_latex_request_json(
  doc : DocModel,
  cell_id : String,
  raw : @json.Json,
) -> String {
  let cells : Array[@json.Json] = []
  for cell in doc.cells {
    if cell.kind is CodeBlock {
      let m : Map[String, @json.Json] = Map([])
      m["id"] = @json.Json::string(cell.id)
      m["source"] = @json.Json::string(cell.source)
      cells.push(@json.Json::object(m))
    }
  }
  let req : Map[String, @json.Json] = Map([])
  req["op"] = @json.Json::string("table_latex")
  req["language"] = @json.Json::string("0.1")
  req["cells"] = @json.Json::array(cells)
  req["tableId"] = @json.Json::string(cell_id)
  req["options"] = r5_table_latex_options(doc, cell_id, raw)
  @json.Json::object(req).stringify()
}

///|
pub fn r5_table_latex_response_parse(resp : String) -> Result[String, String] {
  let parsed = @json.parse(resp) catch {
    _ => return Err("table_latex 响应不是合法 JSON")
  }
  let rm = match parsed {
    @json.Json::Object(m) => m
    _ => return Err("table_latex 响应不是对象")
  }
  if !json_bool_or(rm, "ok", false) {
    let msg = match json_get_array(rm, "errors") {
      Some(arr) =>
        arr.map(fn(e) {
          match e {
            @json.Json::Object(em) =>
              json_str_or(em, "message", "") +
              (match json_get_string(em, "hint") {
                Some(h) if h != "" => "（" + h + "）"
                _ => ""
              })
            _ => ""
          }
        }).join("; ")
      None => ""
    }
    return Err("table_latex 失败: " + (if msg != "" { msg } else { "未知错误" }))
  }
  let latex = json_str_or(rm, "latex", "")
  if latex.trim().to_owned() == "" {
    return Err("table_latex 输出为空")
  }
  Ok(latex)
}

///|
pub fn r5_table_latex_for(
  doc : DocModel,
  cell_id : String,
  raw : @json.Json,
) -> Result[String, String] {
  let req = r5_table_latex_request_json(doc, cell_id, raw)
  let resp = kernel_request(req)
  r5_table_latex_response_parse(resp)
}
