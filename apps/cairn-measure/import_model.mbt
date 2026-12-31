// E05 CSV/TSV import preview model. Parsing only extracts cells/headers and
// drives the kernel `import_preview` protocol for dataset semantics. The
// preview supports delimiter detection/override, quoted fields with embedded
// newlines/quotes, BOM removal, numeric detection and missing counts.

///|
pub struct CsvPreview {
  pub format : String
  pub delimiter : String
  pub has_header : Bool
  pub headers : Array[String]
  pub header_names : Array[String]
  pub header_units : Array[String]
  pub rows : Array[Array[String]]
  pub numeric : Array[Bool]
  pub missing_counts : Array[Int]
  pub total_rows : Int
  pub body_offset : Int
  // Kernel preview metadata used by mapping, display and diagnostics.
  pub lines : Array[Int]
  pub warnings : Array[String]
  pub kinds : Array[String]
  pub samples : Array[Array[String]]
  pub row_missing : Array[Array[Bool]]
  pub row_numeric : Array[Array[Bool]]
}

///|
pub const IMPORT_PREVIEW_MAX_ROWS : Int = 64

///|
pub fn import_strip_bom(text : String) -> String {
  if text.length() > 0 && text[0].to_int() == 0xFEFF {
    text[1:].to_string()
  } else {
    text
  }
}

///|
pub fn import_detect_delimiter(text : String) -> String {
  let chars = import_strip_bom(text).to_array()
  let mut c_comma = 0
  let mut c_tab = 0
  let mut c_semi = 0
  let mut in_q = false
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c == '"' {
      in_q = !in_q
    } else if !in_q {
      if c == '\n' {
        break
      }
      if c == ',' {
        c_comma = c_comma + 1
      } else if c == '\t' {
        c_tab = c_tab + 1
      } else if c == ';' {
        c_semi = c_semi + 1
      }
    }
    i = i + 1
  }
  if c_tab > c_comma && c_tab >= c_semi {
    "\t"
  } else if c_semi > c_comma && c_semi > c_tab {
    ";"
  } else {
    ","
  }
}

///|
pub fn import_parse_records(text : String, delim : String) -> Array[Array[String]] {
  let chars = import_strip_bom(text).to_array()
  let d = if delim.length() > 0 {
    delim.to_array()[0]
  } else {
    ','
  }
  let rows : Array[Array[String]] = []
  let mut fields : Array[String] = []
  let mut sb = StringBuilder::new()
  let mut in_q = false
  let mut at_start = true
  let mut i = 0
  let n = chars.length()
  while i < n {
    let c = chars[i]
    if in_q {
      if c == '"' {
        if i + 1 < n && chars[i + 1] == '"' {
          sb.write_char('"')
          i = i + 2
        } else {
          in_q = false
          i = i + 1
        }
      } else {
        sb.write_char(c)
        i = i + 1
      }
    } else if c == '"' && at_start {
      in_q = true
      at_start = false
      i = i + 1
    } else if c == d {
      fields.push(sb.to_string())
      sb = StringBuilder::new()
      at_start = true
      i = i + 1
    } else if c == '\n' {
      fields.push(sb.to_string())
      let rec = fields.copy()
      let blank = rec.length() == 1 && rec[0].trim().to_owned() == ""
      if !blank {
        rows.push(rec)
      }
      fields = []
      sb = StringBuilder::new()
      at_start = true
      i = i + 1
    } else if c == '\r' {
      i = i + 1
    } else {
      sb.write_char(c)
      at_start = false
      i = i + 1
    }
  }
  let tail = sb.to_string()
  if fields.length() > 0 || tail != "" {
    fields.push(tail)
    let blank = fields.length() == 1 && fields[0].trim().to_owned() == ""
    if !blank {
      rows.push(fields.copy())
    }
  }
  rows
}

///|
fn import_parse_header(raw : String) -> (String, String) {
  let t = raw.trim().to_owned()
  match string_rfind(t, "[") {
    Some(idx) if t.has_suffix("]") => {
      let name = t.substring(start=0, end=idx).trim().to_owned()
      let unit = t.substring(start=idx + 1, end=t.length() - 1).trim().to_owned()
      (name, unit)
    }
    _ => (t, "")
  }
}

///|
fn import_is_missing(v : String) -> Bool {
  let t = v.trim().to_owned()
  t == "" || t == "NA" || t == "N/A" || t == "NaN" || t == "nan" ||
  t == "null" || t == "NULL" || t == "—" || t == "-"
}

///|
fn import_looks_numeric(v : String) -> Bool {
  let t = v.trim().to_owned()
  if import_is_missing(t) {
    return false
  }
  let _ = @string.parse_double(t) catch { _ => return false }
  true
}

///|
pub fn import_build_preview(
  text : String,
  delim : String,
  has_header : Bool,
) -> CsvPreview {
  let cleaned = import_strip_bom(text)
  let all = import_parse_records(cleaned, delim)
  let total_rows = all.length()
  let fmt = if delim == "\t" {
    "tsv"
  } else if delim == ";" {
    "csv"
  } else {
    "csv"
  }
  let headers : Array[String] = []
  let header_names : Array[String] = []
  let header_units : Array[String] = []
  let body_offset = if has_header && total_rows > 0 { 1 } else { 0 }
  let first = if total_rows > 0 {
    all[0]
  } else {
    []
  }
  let col_count = if first.length() > 0 {
    first.length()
  } else {
    let mut maxc = 0
    for r in all {
      if r.length() > maxc {
        maxc = r.length()
      }
    }
    maxc
  }
  for i in 0..<col_count {
    if has_header && total_rows > 0 {
      let raw = if i < first.length() { first[i] } else { "" }
      headers.push(raw)
      let (n, u) = import_parse_header(raw)
      header_names.push(if n == "" { "c" + (i + 1).to_string() } else { n })
      header_units.push(u)
    } else {
      let name = "c" + (i + 1).to_string()
      headers.push(name)
      header_names.push(name)
      header_units.push("")
    }
  }
  let numeric : Array[Bool] = []
  let missing_counts : Array[Int] = []
  for i in 0..<col_count {
    numeric.push(false)
    missing_counts.push(0)
  }
  let rows : Array[Array[String]] = []
  for r = body_offset; r < total_rows && rows.length() < IMPORT_PREVIEW_MAX_ROWS; r = r + 1 {
    let rec = all[r]
    let row : Array[String] = []
    for i in 0..<col_count {
      row.push(if i < rec.length() { rec[i] } else { "" })
    }
    rows.push(row)
  }
  for r = body_offset; r < total_rows; r = r + 1 {
    let rec = all[r]
    for i in 0..<col_count {
      let v = if i < rec.length() { rec[i] } else { "" }
      if import_is_missing(v) {
        missing_counts[i] = missing_counts[i] + 1
      }
    }
  }
  for i in 0..<col_count {
    let mut any_num = false
    let mut any_non_missing = false
    let mut all_numeric = true
    for r = body_offset; r < total_rows; r = r + 1 {
      let rec = all[r]
      let v = if i < rec.length() { rec[i] } else { "" }
      if !import_is_missing(v) {
        any_non_missing = true
        if import_looks_numeric(v) {
          any_num = true
        } else {
          all_numeric = false
        }
      }
    }
    let _ = all_numeric
   numeric[i] = any_num && any_non_missing
  }
  {
    format: fmt,
    delimiter: delim,
    has_header,
    headers,
    header_names,
    header_units,
    rows,
    numeric,
    missing_counts,
    total_rows,
    body_offset,
   lines: import_local_lines(rows.length(), body_offset),
   warnings: [],
   kinds: import_local_kinds(rows, numeric, missing_counts, col_count),
   samples: import_local_samples(rows, col_count),
   row_missing: import_local_row_flags(rows, col_count, false),
   row_numeric: import_local_row_flags(rows, col_count, true),
  }
}

///|
fn import_local_lines(row_count : Int, body_offset : Int) -> Array[Int] {
  let out : Array[Int] = []
  for i in 0..<row_count {
    out.push(body_offset + i + 1)
  }
  out
}

///|
fn import_local_kinds(
  rows : Array[Array[String]],
  numeric : Array[Bool],
  missing_counts : Array[Int],
  col_count : Int,
) -> Array[String] {
  let out : Array[String] = []
  for i in 0..<col_count {
    let mut all_numeric = true
    let mut any_non_missing = false
    for row in rows {
      let v = if i < row.length() { row[i] } else { "" }
      if !import_is_missing(v) {
        any_non_missing = true
        if !import_looks_numeric(v) {
          all_numeric = false
        }
      }
    }
    let _ = missing_counts
    if i < numeric.length() && numeric[i] {
      out.push(if all_numeric { "number" } else { "mixed" })
    } else if any_non_missing {
      out.push("text")
    } else {
      out.push("empty")
    }
  }
  out
}

///|
fn import_local_samples(
  rows : Array[Array[String]],
  col_count : Int,
) -> Array[Array[String]] {
  let out : Array[Array[String]] = []
  for i in 0..<col_count {
    let s : Array[String] = []
    for row in rows {
      if s.length() >= 3 {
        break
      }
      let v = if i < row.length() { row[i] } else { "" }
      if !import_is_missing(v) {
        s.push(v)
      }
    }
    out.push(s)
  }
  out
}

///|
fn import_local_row_flags(
  rows : Array[Array[String]],
  col_count : Int,
  numeric : Bool,
) -> Array[Array[Bool]] {
  let out : Array[Array[Bool]] = []
  for row in rows {
    let flags : Array[Bool] = []
    for c in 0..<col_count {
      let v = if c < row.length() { row[c] } else { "" }
      flags.push(if numeric {
        import_looks_numeric(v)
      } else {
        import_is_missing(v)
      })
    }
    out.push(flags)
  }
  out
}

///|
/// Validates a preview cell value for an expected numeric column, returning an
/// explicit location so invalid data can be located by row/column.
pub fn import_invalid_cell_location(preview : CsvPreview, col : Int, row : Int) -> String? {
  if col < 0 || col >= preview.numeric.length() || !preview.numeric[col] {
    return None
  }
  if row < 0 || row >= preview.rows.length() {
    return None
  }
  let v = if col < preview.rows[row].length() {
    preview.rows[row][col]
  } else {
    ""
  }
  let missing = if row < preview.row_missing.length() && col < preview.row_missing[row].length() {
    preview.row_missing[row][col]
  } else {
    import_is_missing(v)
  }
  let numeric = if row < preview.row_numeric.length() && col < preview.row_numeric[row].length() {
    preview.row_numeric[row][col]
  } else {
    import_looks_numeric(v)
  }
  if missing || numeric {
    None
  } else {
    let line_no = if row < preview.lines.length() && preview.lines[row] > 0 {
      preview.lines[row]
    } else {
      row + preview.body_offset + 1
    }
    Some("第 " + line_no.to_string() + " 行第 " + (col + 1).to_string() + " 列数据非法: " + v)
  }
}

///|
pub fn build_import_preview_request(text : String, delim : String) -> String {
  let m : Map[String, @json.Json] = Map([])
  m["op"] = @json.Json::string("import_preview")
  m["language"] = @json.Json::string("0.1")
  m["format"] = @json.Json::string(if delim == "\t" { "tsv" } else { "csv" })
  m["delimiter"] = @json.Json::string(delim)
  m["hasHeader"] = @json.Json::boolean(true)
  m["text"] = @json.Json::string(text)
  @json.Json::object(m).stringify()
}

///|
/// Dataset column mapping state persisted into settings.datasets[name].
pub fn build_dataset_spec(
  preview : CsvPreview,
  name : String,
  overrides : Array[(String, String, String, String, Bool)],
  text : String,
) -> @json.Json {
  let cols : Array[@json.Json] = []
  for i in 0..<preview.header_names.length() {
    let source_col = if i < preview.headers.length() {
      preview.headers[i]
    } else {
      ""
    }
    let mut cname = preview.header_names[i]
    let mut cunit = preview.header_units[i]
    let mut err_of = ""
    let mut ignored = false
    if i < overrides.length() {
      cname = overrides[i].0
      cunit = overrides[i].1
      err_of = overrides[i].2
      ignored = overrides[i].4
    }
    let cm : Map[String, @json.Json] = Map([])
    cm["source"] = @json.Json::string(source_col)
    cm["name"] = @json.Json::string(cname)
    cm["unit"] = @json.Json::string(cunit)
    cm["errorOf"] = @json.Json::string(err_of)
    cm["ignore"] = @json.Json::boolean(ignored)
    cols.push(@json.Json::object(cm))
  }
  let spec : Map[String, @json.Json] = Map([])
  spec["format"] = @json.Json::string(preview.format)
  spec["delimiter"] = @json.Json::string(preview.delimiter)
  spec["hasHeader"] = @json.Json::boolean(preview.has_header)
  spec["missing"] = @json.Json::array([])
  spec["columns"] = @json.Json::array(cols)
  spec["text"] = @json.Json::string(text)
  let _ = name
  @json.Json::object(spec)
}

///|
pub struct ImportColumnMapping {
  pub mut include : Bool
  pub mut name : String
  pub mut unit : String
  pub mut error_of : String
  pub source : String
  pub source_key : String
}

///|
fn import_json_int(m : Map[String, @json.Json], key : String, dflt : Int) -> Int {
  match json_get_number(m, key) {
    Some(v) if v.is_finite() => v.round().to_int()
    _ => dflt
  }
}

///|
pub fn import_parse_missing_tokens(text : String) -> Array[String] {
  let out : Array[String] = []
  let norm = text.replace_all(old="，", new=",")
  for part in norm.split(",") {
    let t = part.trim().to_owned()
    if t != "" {
      out.push(t)
    }
  }
  out
}

///|
pub fn build_import_preview_request_full(
  text : String,
  format : String,
  delimiter : String,
  has_header : Bool,
  missing : Array[String],
  max_rows : Int,
) -> String {
  let m : Map[String, @json.Json] = Map([])
  m["op"] = @json.Json::string("import_preview")
  m["language"] = @json.Json::string("0.1")
  m["format"] = @json.Json::string(format)
  m["delimiter"] = @json.Json::string(delimiter)
  m["hasHeader"] = @json.Json::boolean(has_header)
  m["maxRows"] = @json.Json::number(max_rows.to_double())
  if missing.length() > 0 {
    let arr : Array[@json.Json] = []
    for t in missing {
      arr.push(@json.Json::string(t))
    }
    m["missing"] = @json.Json::array(arr)
  }
  m["text"] = @json.Json::string(text)
  @json.Json::object(m).stringify()
}

///|
/// Parses the shared kernel `import_preview` response into the app preview
/// model. All CSV/TSV semantics (BOM, quotes, delimiter, units, missing
/// tokens, row line numbers) come from the kernel response.
pub fn parse_kernel_import_preview(resp : String) -> Result[CsvPreview, String] {
  let root = @json.parse(resp) catch {
    _ => return Err("import_preview 响应不是合法 JSON")
  }
  let top = match root {
    @json.Json::Object(m) => m
    _ => return Err("import_preview 响应不是对象")
  }
  if !json_bool_or(top, "ok", false) {
    let errs = match json_get_array(top, "errors") {
      Some(a) => a
      None => []
    }
    let msgs : Array[String] = []
    for e in errs {
      match e {
        @json.Json::Object(em) => {
          let msg = json_str_or(em, "message", "")
          let hint = json_str_or(em, "hint", "")
          if msg != "" {
            msgs.push(if hint != "" { msg + "（" + hint + "）" } else { msg })
          }
        }
        _ => ()
      }
    }
    let joined = if msgs.length() > 0 {
      msgs.join("; ")
    } else {
      "import_preview 失败"
    }
    return Err(joined)
  }
  let pv = match json_get_object(top, "preview") {
    Some(p) => p
    None => return Err("import_preview 响应缺少 preview 对象")
  }
  let format = json_str_or(pv, "format", "csv")
  let delimiter = json_str_or(pv, "delimiter", ",")
  let has_header = true
  let headers : Array[String] = []
  match json_get_array(pv, "header") {
    Some(arr) =>
      for h in arr {
        match h {
          @json.Json::String(s) => headers.push(s)
          _ => headers.push("")
        }
      }
    None => ()
  }
  let header_names : Array[String] = []
  let header_units : Array[String] = []
  let missing_counts : Array[Int] = []
  let numeric : Array[Bool] = []
  let kinds : Array[String] = []
  let samples : Array[Array[String]] = []
  let col_objs = match json_get_array(pv, "columns") {
    Some(a) => a
    None => []
  }
  for c in col_objs {
    match c {
      @json.Json::Object(cm) => {
        let name = json_str_or(cm, "name", "")
        let fallback_name = "c" + (header_names.length() + 1).to_string()
        header_names.push(if name != "" { name } else { fallback_name })
        header_units.push(json_str_or(cm, "headerUnit", ""))
        missing_counts.push(import_json_int(cm, "missing", 0))
        let kind = json_str_or(cm, "kind", "")
        kinds.push(kind)
        let is_num = kind == "number" || kind == "mixed" ||
          import_json_int(cm, "numeric", 0) > 0
        numeric.push(is_num)
        let smp : Array[String] = []
        match json_get_array(cm, "samples") {
          Some(a) =>
            for s in a {
              match s {
                @json.Json::String(t) => smp.push(t)
                _ => ()
              }
            }
          None => ()
        }
        samples.push(smp)
        if headers.length() <= header_names.length() - 1 {
          let hdr = json_str_or(cm, "header", "")
          headers.push(if hdr != "" { hdr } else { json_str_or(cm, "headerName", "") })
        }
      }
      _ => ()
    }
  }
  // Ensure headers align with columns even when the kernel omits `header`.
  while headers.length() < header_names.length() {
    headers.push(header_names[headers.length()])
  }
  let rows : Array[Array[String]] = []
  let lines : Array[Int] = []
  let row_missing : Array[Array[Bool]] = []
  let row_numeric : Array[Array[Bool]] = []
  let col_count = header_names.length()
  match json_get_array(pv, "rows") {
    Some(arr) =>
      for r in arr {
        match r {
          @json.Json::Object(rm) => {
            lines.push(import_json_int(rm, "line", rows.length() + 1))
            let raw_row : Array[String] = []
            let miss_row : Array[Bool] = []
            let num_row : Array[Bool] = []
            let cells = match json_get_array(rm, "cells") {
              Some(a) => a
              None => []
            }
            for ci in 0..<col_count {
              if ci < cells.length() {
                match cells[ci] {
                  @json.Json::Object(cm) => {
                    raw_row.push(json_str_or(cm, "raw", ""))
                    miss_row.push(json_bool_or(cm, "missing", false))
                    num_row.push(json_bool_or(cm, "numeric", false))
                  }
                  _ => {
                    raw_row.push("")
                    miss_row.push(true)
                    num_row.push(false)
                  }
                }
              } else {
                raw_row.push("")
                miss_row.push(true)
                num_row.push(false)
              }
            }
            rows.push(raw_row)
            row_missing.push(miss_row)
            row_numeric.push(num_row)
          }
          _ => ()
        }
      }
    None => ()
  }
  let warnings : Array[String] = []
  match json_get_array(pv, "warnings") {
    Some(arr) =>
      for w in arr {
        match w {
          @json.Json::String(s) => warnings.push(s)
          _ => ()
        }
      }
    None => ()
  }
  let total_rows = import_json_int(pv, "dataRows", rows.length())
  Ok({
    format,
    delimiter,
    has_header,
    headers,
    header_names,
    header_units,
    rows,
    numeric,
    missing_counts,
    total_rows,
    body_offset: if has_header { 1 } else { 0 },
    lines,
    warnings,
    kinds,
    samples,
    row_missing,
    row_numeric,
  })
}

///|
pub fn import_default_mapping(preview : CsvPreview) -> Array[ImportColumnMapping] {
  let out : Array[ImportColumnMapping] = []
  for i in 0..<preview.header_names.length() {
    let source = if i < preview.headers.length() && preview.headers[i] != "" {
      preview.headers[i]
    } else if i < preview.header_names.length() {
      preview.header_names[i]
    } else {
      "c" + (i + 1).to_string()
    }
    out.push({
      include: true,
      name: if i < preview.header_names.length() {
        preview.header_names[i]
      } else {
        "c" + (i + 1).to_string()
      },
      unit: if i < preview.header_units.length() {
        preview.header_units[i]
      } else {
        ""
      },
      error_of: "",
      source,
      source_key: if i < preview.header_names.length() {
        preview.header_names[i]
      } else {
        "col" + (i + 1).to_string()
      },
    })
  }
  out
}

///|
fn import_is_ident(s : String) -> Bool {
  let t = s.trim().to_owned()
  if t == "" {
    return false
  }
  let chars = t.to_array()
  let first = chars[0].to_int()
  let ok_first = (first >= 65 && first <= 90) || (first >= 97 && first <= 122) ||
    first == 95 || first >= 0x80
  if !ok_first {
    return false
  }
  for i in 1..<chars.length() {
    let cp = chars[i].to_int()
    let ok = (cp >= 65 && cp <= 90) || (cp >= 97 && cp <= 122) ||
      (cp >= 48 && cp <= 57) || cp == 95 || cp >= 0x80
    if !ok {
      return false
    }
  }
  true
}

///|
/// Validates the dataset name and column mapping before persisting a dataset.
/// Mirrors the web import dialog rules; kernel remains the final authority for
/// unit parsing and dataset construction.
pub fn import_validate_mapping(
  preview : CsvPreview,
  mapping : Array[ImportColumnMapping],
  dataset_name : String,
) -> String {
  let _ = preview
  if dataset_name.trim().to_owned() == "" {
    return "数据集名称不能为空"
  }
  let included_names : Array[String] = []
  let mut included = 0
  for m in mapping {
    if !m.include {
      continue
    }
    included = included + 1
    let nm = m.name.trim().to_owned()
    if !import_is_ident(nm) {
      return "目标列名必须是合法标识符(字母/中文/数字/下划线,不以数字开头):" + nm
    }
    included_names.push(nm)
  }
  if included == 0 {
    return "至少保留一列"
  }
  for m in mapping {
    if !m.include {
      continue
    }
    let eo = m.error_of.trim().to_owned()
    if eo == "" {
      continue
    }
    let nm = m.name.trim().to_owned()
    if eo == nm {
      return "列 " + nm + " 不能作为自身的误差列"
    }
    if !included_names.contains(eo) {
      return "误差列 " + nm + " 的目标列 " + eo + " 不存在或未导入"
    }
  }
  ""
}

///|
/// Builds the kernel DatasetSpec JSON from preview + current mapping.
/// Columns excluded from import are omitted (matching web makeDatasetSpec).
pub fn build_dataset_spec_mapped(
  preview : CsvPreview,
  name : String,
  mapping : Array[ImportColumnMapping],
  text : String,
  missing_tokens : Array[String],
) -> @json.Json {
  let header_counts : Map[String, Int] = Map([])
  for h in preview.headers {
    let k = h.trim().to_owned()
    let prev = header_counts.get(k).unwrap_or(0)
    header_counts.set(k, prev + 1)
  }
  let cols : Array[@json.Json] = []
  for m in mapping {
    if !m.include {
      continue
    }
    let mut source = m.source.trim().to_owned()
    if source == "" {
      source = m.source_key.trim().to_owned()
    }
    if source != "" && header_counts.get(source).unwrap_or(0) > 1 &&
      m.source_key != "" {
      source = m.source_key
    }
    let cm : Map[String, @json.Json] = Map([])
    cm["source"] = @json.Json::string(source)
    cm["name"] = @json.Json::string(m.name.trim().to_owned())
    cm["unit"] = @json.Json::string(m.unit.trim().to_owned())
    cm["errorOf"] = @json.Json::string(m.error_of.trim().to_owned())
    cm["ignore"] = @json.Json::boolean(false)
    cols.push(@json.Json::object(cm))
  }
  let miss : Array[@json.Json] = []
  for t in missing_tokens {
    let tt = t.trim().to_owned()
    if tt != "" {
      miss.push(@json.Json::string(tt))
    }
  }
  let spec : Map[String, @json.Json] = Map([])
  spec["format"] = @json.Json::string(preview.format)
  spec["delimiter"] = @json.Json::string(preview.delimiter)
  spec["hasHeader"] = @json.Json::boolean(preview.has_header)
  spec["missing"] = @json.Json::array(miss)
  spec["columns"] = @json.Json::array(cols)
  spec["text"] = @json.Json::string(text)
  let _ = name
  @json.Json::object(spec)
}
