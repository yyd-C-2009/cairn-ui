// R5 phase 2 full LaTeX report export:
// - documents are classified per block (text, formula, code expression/comments,
//   table, figure, unsupported List/Dict);
// - calculation expressions reuse the kernel `latex` parser and convert
//   matched parentheses to \left( / \right);
// - comments become escaped paragraphs (never LaTeX % comments); List/Dict get
//   % TODO comments preserving variable/cell identifiers;
// - tables reuse kernel `table_latex`; figures are external assets
//   (vector PDF via XeLaTeX when available, otherwise high-res PNG) referenced
//   by relative \includegraphics paths.

///|
fn r5_report_sanitize_key(raw : String, prefix : String) -> String {
  let sb = StringBuilder()
  for c in raw {
    let code = c.to_int()
    let ok = (code >= 48 && code <= 57) || (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) || code == 95 || code == 58 || code == 45
    if ok {
      sb.write_char(c)
    } else {
      sb.write_char('_')
    }
  }
  let s = sb.to_string()
  if s == "" || s == ":" {
    prefix + "item"
  } else if s.has_prefix(":") {
    prefix + "x" + s
  } else {
    s
  }
}

///|
fn r5_report_unique_key(base : String, used : Map[String, Bool]) -> String {
  if !used.contains(base) {
    used[base] = true
    return base
  }
  let mut n = 2
  while true {
    let k = base + "_" + n.to_string()
    if !used.contains(k) {
      used[k] = true
      return k
    }
    n = n + 1
  }
  base
}

///|
fn r5_report_has_non_ascii(text : String) -> Bool {
  for c in text {
    if c.to_int() > 127 {
      return true
    }
  }
  false
}

///|
fn r5_latex_escape_special(c : Char, sb : StringBuilder) -> Unit {
  match c.to_int() {
    0x25 => sb.write_string("\\%")
    0x23 => sb.write_string("\\#")
    0x26 => sb.write_string("\\&")
    0x5F => sb.write_string("\\_")
    0x7B => sb.write_string("\\{")
    0x7D => sb.write_string("\\}")
    0x24 => sb.write_string("\\$")
    0x7E => sb.write_string("\\textasciitilde{}")
    0x5E => sb.write_string("\\textasciicircum{}")
    0x5C => sb.write_string("\\textbackslash{}")
    _ => sb.write_char(c)
  }
}

///|
/// Escape plain text for LaTeX while resolving `ref["name"]` tokens to
/// `\protect\ref{key}` (unknown refs stay as plain escaped text).
pub fn r5_latex_render_text(
  text : String,
  refs : Map[String, String],
) -> String {
  let chars = text.to_array()
  let n = chars.length()
  let sb = StringBuilder()
  let mut i = 0
  while i < n {
    let mut handled = false
    if i + 4 < n && chars[i] == 'r' && chars[i + 1] == 'e' &&
      chars[i + 2] == 'f' && chars[i + 3] == '[' {
      let mut j = i + 4
      while j < n && (chars[j] == ' ' || chars[j] == '\t') {
        j = j + 1
      }
      if j < n && (chars[j] == '"' || chars[j] == '\'') {
        let quote = chars[j].to_int()
        j = j + 1
        let start = j
        while j < n && chars[j].to_int() != quote {
          j = j + 1
        }
        if j < n && chars[j].to_int() == quote {
          let name = String::from_array(chars[start:j].to_array())
          let mut k = j + 1
          while k < n && (chars[k] == ' ' || chars[k] == '\t') {
            k = k + 1
          }
          if k < n && chars[k] == ']' {
            match refs.get(name) {
              Some(key) => {
                sb.write_string("\\protect\\ref{" + key + "}")
                i = k + 1
                handled = true
              }
              None => ()
            }
          }
        }
      }
    }
    if !handled {
      r5_latex_escape_special(chars[i], sb)
      i = i + 1
    }
  }
  sb.to_string()
}

///|
/// Convert matched parentheses in a math/LaTeX expression to \left( / \right),
/// skipping \text{...} class groups and escapes so strings/text are preserved.
pub fn r5_latex_convert_parens(input : String) -> String {
  let chars = input.to_array()
  let n = chars.length()
  let protected : FixedArray[Bool] = FixedArray::make(n, false)
  let mut i = 0
  while i < n {
    if chars[i] == '\\' {
      var j = i + 1
      while j < n &&
        ((chars[j].to_int() >= 65 && chars[j].to_int() <= 90) ||
        (chars[j].to_int() >= 97 && chars[j].to_int() <= 122)) {
        j = j + 1
      }
      let cmd = String::from_array(chars[i + 1:j].to_array())
      let is_text = cmd == "text" || cmd == "mathrm" || cmd == "mathtt" ||
        cmd == "operatorname" || cmd == "textbf" || cmd == "textit" ||
        cmd == "mbox"
      if is_text && j < n && chars[j] == '{' {
        let mut depth = 0
        let mut k = j
        while k < n {
          if chars[k] == '\\' && k + 1 < n {
            protected[k] = true
            protected[k + 1] = true
            k = k + 2
            continue
          }
          if chars[k] == '{' {
            depth = depth - 1 + 2
            protected[k] = true
          } else if chars[k] == '}' {
            depth = depth - 1
            protected[k] = true
            if depth <= 0 {
              k = k + 1
              break
            }
          } else {
            protected[k] = true
          }
          k = k + 1
        }
        i = k
        continue
      } else {
        i = if j > i + 1 { j } else { (i + 2).min(n) }
        continue
      }
    }
    i = i + 1
  }
  let open_pos : Array[Int] = []
  let matched : FixedArray[Bool] = FixedArray::make(n, false)
  for idx = 0; idx < n; idx = idx + 1 {
    if protected[idx] {
      continue
    }
    if chars[idx] == '(' {
      open_pos.push(idx)
    } else if chars[idx] == ')' {
      if open_pos.length() > 0 {
        let o = open_pos.pop()
        match o {
          Some(oi) => {
            matched[oi] = true
            matched[idx] = true
          }
          None => ()
        }
      }
    }
  }
  let sb = StringBuilder()
  let mut k = 0
  while k < n {
    if matched[k] && (chars[k] == '(' || chars[k] == ')') {
      // Detect an existing \left / \right command in the original input prefix.
      let mut already = false
      if k >= 5 {
        let seg = String::from_array(chars[k - 5:k].to_array())
        if seg == "\\left" {
          already = true
        }
      }
      if !already && k >= 6 {
        let seg = String::from_array(chars[k - 6:k].to_array())
        if seg == "\\right" {
          already = true
        }
      }
      if already {
        sb.write_char(chars[k])
      } else if chars[k] == '(' {
        sb.write_string("\\left(")
      } else {
        sb.write_string("\\right)")
      }
    } else {
      sb.write_char(chars[k])
    }
    k = k + 1
  }
  sb.to_string()
}

///|
/// Split a source line into code and trailing `#` comment while ignoring `#`
/// inside double-quoted strings (honoring backslash escapes).
pub fn r5_latex_split_comment(line : String) -> (String, String, Bool) {
  let chars = line.to_array()
  let mut in_str = false
  let mut escape = false
  let mut cut = -1
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if in_str {
      if escape {
        escape = false
      } else if c == '\\' {
        escape = true
      } else if c == '"' {
        in_str = false
      }
    } else if c == '"' {
      in_str = true
    } else if c == '#' {
      cut = i
      break
    }
    i = i + 1
  }
  if cut < 0 {
    (line, "", false)
  } else {
    let code = String::from_array(chars[:cut].to_array())
    let mut j = cut + 1
    if j < chars.length() && chars[j] == ' ' {
      j = j + 1
    }
    let comment = String::from_array(chars[j:].to_array())
    (code, comment, true)
  }
}

///|
fn r5_report_extract_var_name(source : String) -> String {
  let trimmed = source.trim().to_owned()
  let chars = trimmed.to_array()
  let sb = StringBuilder()
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    let code = c.to_int()
    let ok = (code >= 48 && code <= 57) || (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) || code == 95
    if ok {
      sb.write_char(c)
      i = i + 1
    } else {
      break
    }
  }
  let name = sb.to_string()
  if name == "" || name == "table" || name == "label" || name == "fit" {
    ""
  } else {
    name
  }
}

///|
fn r5_report_kernel_latex(cell_id : String, source : String) -> String? {
  let cells : Array[@json.Json] = []
  let cm : Map[String, @json.Json] = Map([])
  cm["id"] = @json.Json::string(cell_id)
  cm["source"] = @json.Json::string(source)
  cells.push(@json.Json::object(cm))
  let req : Map[String, @json.Json] = Map([])
  req["op"] = @json.Json::string("latex")
  req["language"] = @json.Json::string("0.1")
  req["cells"] = @json.Json::array(cells)
  let resp = kernel_request(@json.Json::object(req).stringify())
  let parsed = @json.parse(resp) catch { _ => return None }
  let rm = match parsed {
    @json.Json::Object(m) => m
    _ => return None
  }
  if !json_bool_or(rm, "ok", false) {
    return None
  }
  let arr = match json_get_array(rm, "latex") {
    Some(a) => a
    None => return None
  }
  for item in arr {
    match item {
      @json.Json::Object(im) => {
        let latex = json_str_or(im, "latex", "")
        if latex != "" {
          return Some(latex)
        }
        return None
      }
      _ => ()
    }
  }
  None
}

///|
fn r5_report_code_math(cell_id : String, code : String) -> String {
  let src = code.trim().to_owned()
  if src == "" {
    return ""
  }
  match r5_report_kernel_latex(cell_id, src) {
    Some(latex) =>
      if latex.trim().to_owned() != "" {
        "\\[\n" + r5_latex_convert_parens(latex) + "\n\\]"
      } else {
        ""
      }
    None => {
      let lines = src.split("\n").to_array()
      let out : Array[String] = []
      let mut all_ok = true
      for raw in lines {
        let l = raw.trim().to_owned()
        if l == "" {
          continue
        }
        match r5_report_kernel_latex(cell_id, l) {
          Some(latex) if latex.trim().to_owned() != "" =>
            out.push("\\[\n" + r5_latex_convert_parens(latex) + "\n\\]")
          _ => {
            all_ok = false
            break
          }
        }
      }
      if all_ok && out.length() > 0 {
        out.join("\n\n")
      } else {
        "\\begin{verbatim}\n" + src + "\n\\end{verbatim}"
      }
    }
  }
}

///|
fn AppRuntime::r5_report_cell_kind(self : AppRuntime, cell : DocCell) -> String {
  let rt = match self.model.cells.get(cell.id) {
    Some(r) => r
    None => return "code"
  }
  if cell.kind is TextBlock {
    return "text"
  }
  if cell.kind is FormulaBlock {
    return "formula"
  }
  if rt.result_kind == "table" && rt.raw_result is Some(_) {
    return "table"
  }
  if rt.result_kind == "scatter" && self.ensure_chart_doc_for(cell.id) is Some(_) {
    return "figure"
  }
  if rt.result_kind == "sequence" {
    return "list"
  }
  if rt.result_kind == "dict" {
    return "dict"
  }
  "code"
}

///|
fn r5_report_build_keys(
  self : AppRuntime,
) -> (Map[String, String], Map[String, String]) {
  let cell_keys : Map[String, String] = Map([])
  let name_keys : Map[String, String] = Map([])
  let used : Map[String, Bool] = Map([])
  let raw_refs = r5_export_refs(self.model.doc)
  let name_cell : Map[String, String] = Map([])
  let name_kind : Map[String, String] = Map([])
  let name_raw_key : Map[String, String] = Map([])
  match raw_refs {
    Some(@json.Json::Object(rm)) =>
      for name, v in rm {
        match v {
          @json.Json::Object(im) => {
            let kind = json_str_or(im, "kind", "")
            if kind == "chart" || kind == "table" {
              name_kind[name] = kind
              name_cell[name] = json_str_or(im, "cellId", "")
              name_raw_key[name] = json_str_or(im, "key", "")
            }
          }
          _ => ()
        }
      }
    _ => ()
  }
  let cell_name : Map[String, String] = Map([])
  for name, cid in name_cell {
    if cid != "" && !cell_name.contains(cid) {
      cell_name[cid] = name
    }
  }
  for cell in self.model.doc.cells {
    let kind = self.r5_report_cell_kind(cell)
    if kind != "table" && kind != "figure" {
      continue
    }
    let prefix = if kind == "table" { "tab:" } else { "fig:" }
    let mut requested = ""
    match cell_name.get(cell.id) {
      Some(name) =>
        match name_raw_key.get(name) {
          Some(k) =>
            if k != "" {
              requested = k
            }
          None => ()
        }
      None => ()
    }
    if requested == "" {
      requested = prefix + cell.id
    }
    let key = r5_report_unique_key(
      r5_report_sanitize_key(requested, prefix), used,
    )
    cell_keys[cell.id] = key
  }
  for name, kind in name_kind {
    let cid = name_cell.get(name).unwrap_or("")
    if cid != "" {
      match cell_keys.get(cid) {
        Some(k) => name_keys[name] = k
        None => {
          let prefix = if kind == "table" { "tab:" } else { "fig:" }
          let requested = match name_raw_key.get(name) {
            Some(k) =>
              if k != "" {
                k
              } else {
                prefix + cid
              }
            None => prefix + cid
          }
          let key = r5_report_unique_key(
            r5_report_sanitize_key(requested, prefix), used,
          )
          cell_keys[cid] = key
          name_keys[name] = key
        }
      }
    }
  }
  (cell_keys, name_keys)
}

///|
fn r5_report_join_dir(path : String) -> String {
  match string_rfind(path, "\\") {
    Some(i) => path.substring(start=0, end=i).to_string()
    None =>
      match string_rfind(path, "/") {
        Some(i) => path.substring(start=0, end=i).to_string()
        None => ""
      }
  }
}

///|
fn r5_report_join_path(dir : String, name : String) -> String {
  if dir == "" || dir == "." {
    name
  } else if dir.has_suffix("\\") || dir.has_suffix("/") {
    dir + name
  } else {
    dir + "\\" + name
  }
}

///|
fn r5_report_tex_path(path : String) -> String {
  let sb = StringBuilder()
  for c in path {
    if c == '\\' {
      sb.write_char('/')
    } else {
      sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
fn r5_report_figure_model(
  self : AppRuntime,
  cell_id : String,
  doc : @chart_adapter.ChartDocument,
  refs : @json.Json?,
) -> @json.Json {
  let rt = self.model.cells.get(cell_id).unwrap()
  let domain = match rt.chart_domain {
    Some(d) => d
    None => doc.resolved_domain()
  }
  let (caption, label_id, label_name) = r5_export_cell_meta(
    self.model.doc, cell_id,
  )
  r5_export_figure_model(
    doc, rt.chart_hidden, cell_id, caption, label_id, label_name, domain, refs,
  )
}

///|
fn AppRuntime::r5_report_generate_figure(
  self : AppRuntime,
  cell_id : String,
  chart : @chart_adapter.ChartDocument,
  assets_abs : String,
  base_name : String,
) -> Result[(String, String), String] {
  let rt = self.model.cells.get(cell_id).unwrap()
  let domain = match rt.chart_domain {
    Some(d) => d
    None => chart.resolved_domain()
  }
  let refs = r5_export_refs(self.model.doc)
  let model = r5_report_figure_model(self, cell_id, chart, refs)
  let mut pdf_error = ""
  let mut pdf_ok = false
  let req : Map[String, @json.Json] = Map([])
  req["op"] = @json.Json::string("figure_tikz")
  req["language"] = @json.Json::string("0.1")
  req["mode"] = @json.Json::string("standalone")
  req["model"] = model
  let resp = kernel_request(@json.Json::object(req).stringify())
  let parsed = @json.parse(resp) catch { _ => null }
  let mut standalone = ""
  let mut tikz_error = ""
  match parsed {
    @json.Json::Object(rm) =>
      if !json_bool_or(rm, "ok", false) {
        tikz_error = match json_get_array(rm, "errors") {
          Some(arr) =>
            arr.map(fn(e) {
              match e {
                @json.Json::Object(em) => json_str_or(em, "message", "")
                _ => ""
              }
            }).join("; ")
          None => ""
        }
      } else {
        standalone = if json_str_or(rm, "standalone", "") != "" {
          json_str_or(rm, "standalone", "")
        } else {
          json_str_or(rm, "tikz", "")
        }
      }
    _ => tikz_error = "figure_tikz 响应不是合法 JSON 对象"
  }
  if standalone != "" && standalone.contains("\\begin{tikzpicture}") {
    let temp_dir = r5_temp_dir()
    let tex_abs = r5_report_join_path(temp_dir, base_name + ".tex")
    let pdf_abs = r5_report_join_path(assets_abs, base_name + ".pdf")
    let tex_arg = base_name + ".tex"
    let out_arg = r5_report_tex_path(assets_abs)
    ignore(r5_remove_file(pdf_abs))
    ignore(r5_remove_file(r5_report_join_path(assets_abs, "texput.log")))
    match @runtime.r4_write_document_file(tex_abs, standalone, false, false) {
      Err(e) => pdf_error = "写入临时 TikZ 失败: " + e
      Ok(_) => {
        let args = "-interaction=nonstopmode -halt-on-error -output-directory=\"" +
          out_arg +
          "\" \"" +
          tex_arg +
          "\""
        let engines = ["xelatex", "lualatex", "pdflatex"]
        let mut last_msg = ""
        for eng in engines {
          let code = r5_run_program(eng, args, temp_dir, 30000)
          if code == 0 && r5_file_size(pdf_abs) > 100L {
            pdf_ok = true
            break
          } else if code == -1 {
            last_msg = eng + " 不可用"
          } else if code == -2 {
            last_msg = eng + " 超时"
          } else {
            last_msg = eng + " 退出码 " + code.to_string()
          }
        }
        if !pdf_ok {
          pdf_error = if last_msg != "" { last_msg } else { "TeX 引擎编译失败" }
        }
        let _ = r5_remove_file(tex_abs)
        let _ = r5_remove_file(r5_report_join_path(assets_abs, base_name + ".aux"))
        let _ = r5_remove_file(r5_report_join_path(assets_abs, base_name + ".log"))
      }
    }
    if pdf_ok {
      return Ok(("assets/" + base_name + ".pdf", "pdf"))
    }
  } else {
    pdf_error = if tikz_error != "" {
      "figure_tikz 失败: " + tikz_error
    } else {
      "figure_tikz 输出缺少 tikzpicture"
    }
  }
  let png_abs = r5_report_join_path(assets_abs, base_name + ".png")
  let bytes = r5_chart_png_bytes(chart, domain, 1600, 960)
  if r5_write_bytes(png_abs, bytes) && r5_file_size(png_abs) > 100L {
    return Ok(("assets/" + base_name + ".png", "png"))
  }
  Err(
    "图形 " +
    cell_id +
    " 生成失败: PDF(" +
    pdf_error +
    ")，PNG 回退也失败",
  )
}

///|
fn r5_report_table_block_tex(
  self : AppRuntime,
  cell_id : String,
  caption_tex : String,
  label_key : String,
) -> Result[String, String] {
  let rt = match self.model.cells.get(cell_id) {
    Some(r) => r
    None => return Err("缺少单元状态: " + cell_id)
  }
  let raw = match rt.raw_result {
    Some(r) => r
    None => return Err("表格 " + cell_id + " 没有结果")
  }
  let tabular = match r5_table_latex_for(self.model.doc, cell_id, raw) {
    Ok(latex) => latex
    Err(e) => return Err("表格 " + cell_id + " 的 LaTeX 生成失败: " + e)
  }
  let cap = if caption_tex != "" {
    "\\caption{" + caption_tex + "}\n"
  } else {
    ""
  }
  Ok(
    "\\begin{table}[htbp]\n\\centering\n" +
    cap +
    "\\label{" +
    label_key +
    "}\n\\small\n" +
    tabular.trim().to_owned() +
    "\n\\end{table}",
  )
}

///|
fn r5_report_flush_code(
  cell_id : String,
  code_buf : Array[String],
  blocks : Array[String],
) -> Bool {
  if code_buf.length() == 0 {
    return false
  }
  let joined = code_buf.join("\n")
  code_buf.clear()
  let math = r5_report_code_math(cell_id, joined)
  if math != "" {
    blocks.push(math)
    true
  } else {
    false
  }
}

///|
fn r5_report_code_cell_blocks(
  cell : DocCell,
  rt : CellRuntime?,
  refs : Map[String, String],
) -> Array[String] {
  let blocks : Array[String] = []
  let source = cell.source.replace_all(old="\r\n", new="\n").replace_all(
    old="\r", new="\n",
  )
  let lines = source.split("\n").to_array()
  let code_buf : Array[String] = []
  let mut emitted_code = false
  for raw_line in lines {
    let line = raw_line.to_owned()
    let (code, comment, has_comment) = r5_latex_split_comment(line)
    let has_code = code.trim().to_owned() != ""
    if has_code {
      code_buf.push(code)
      if has_comment {
        if r5_report_flush_code(cell.id, code_buf, blocks) {
          emitted_code = true
        }
      }
    }
    if has_comment {
      let ctext = comment.trim().to_owned()
      if ctext != "" {
        let rendered = r5_latex_render_text(ctext, refs)
        if rendered.trim().to_owned() != "" {
          blocks.push(rendered)
        }
      }
    }
  }
  if r5_report_flush_code(cell.id, code_buf, blocks) {
    emitted_code = true
  }
  match rt {
    Some(r) =>
      if emitted_code && r.result_text != "" &&
        r.result_text.trim().to_owned() != "" {
        blocks.push(
          "\\noindent\\textbf{结果：}" +
          r5_latex_render_text(r.result_text, refs),
        )
      }
    None => ()
  }
  blocks
}

///|
pub fn AppRuntime::export_report_v2(
  self : AppRuntime,
  path : String,
) -> Result[String, String] {
  let doc = self.model.doc
  let (cell_keys, name_keys) = r5_report_build_keys(self)
  let ref_map : Map[String, String] = Map([])
  for name, key in name_keys {
    ref_map[name] = key
  }
  let out_dir = r5_report_join_dir(path)
  let assets_abs = r5_report_join_path(out_dir, "assets")
  let mut assets_ready = false
  let mut figure_count = 0
  let mut table_count = 0
  let blocks : Array[String] = []
  let mut first_error = ""
  let cells = doc.cells
  for cell in cells {
    if first_error != "" {
      break
    }
    let kind = self.r5_report_cell_kind(cell)
    let rt = self.model.cells.get(cell.id)
    match kind {
      "text" =>
        if cell.source.trim().to_owned() != "" {
          blocks.push(r5_latex_render_text(cell.source, ref_map))
        }
      "formula" => {
        let (tex, display) = formula_source_mode(cell)
        if tex.trim().to_owned() != "" {
          blocks.push(
            if display {
              "\\[\n" + tex + "\n\\]"
            } else {
              "\\(" + tex + "\\)"
            },
          )
        }
      }
      "table" => {
        if !assets_ready {
          ignore(r5_mkdir(assets_abs))
          assets_ready = true
        }
        let (caption, label_id, label_name) = r5_export_cell_meta(doc, cell.id)
        let caption_tex = r5_latex_render_text(caption, ref_map)
        let key = match cell_keys.get(cell.id) {
          Some(k) => k
          None => r5_report_sanitize_key("tab:" + cell.id, "tab:")
        }
        let _ = (label_id, label_name)
        match
          r5_report_table_block_tex(self, cell.id, caption_tex, key) {
          Ok(tex) => {
            blocks.push(tex)
            table_count = table_count + 1
          }
          Err(e) => first_error = e
        }
      }
      "figure" => {
        if !assets_ready {
          ignore(r5_mkdir(assets_abs))
          assets_ready = true
        }
        let chart = match self.ensure_chart_doc_for(cell.id) {
          Some(c) => c
          None => {
            first_error = "图形 " + cell.id + " 没有可导出的数据"
            continue
          }
        }
        figure_count = figure_count + 1
        let base_name = "figure_" +
          (if figure_count < 100 {
            if figure_count < 10 {
              "00" + figure_count.to_string()
            } else {
              "0" + figure_count.to_string()
            }
          } else {
            figure_count.to_string()
          })
        match self.r5_report_generate_figure(cell.id, chart, assets_abs, base_name) {
          Ok((rel_path, _fmt)) => {
            let (caption, _label_id, _label_name) = r5_export_cell_meta(
              doc, cell.id,
            )
            let caption_tex = r5_latex_render_text(caption, ref_map)
            let key = match cell_keys.get(cell.id) {
              Some(k) => k
              None => r5_report_sanitize_key("fig:" + cell.id, "fig:")
            }
            let cap = if caption_tex != "" {
              "\\caption{" + caption_tex + "}\n"
            } else {
              ""
            }
            blocks.push(
              "\\begin{figure}[htbp]\n\\centering\n\\includegraphics[width=0.9\\linewidth]{" +
              rel_path +
              "}\n" +
              cap +
              "\\label{" +
              key +
              "}\n\\end{figure}",
            )
          }
          Err(e) => first_error = e
        }
      }
      "list" | "dict" => {
        let source = cell.source.replace_all(old="\r\n", new="\n")
        for raw_line in source.split("\n").to_array() {
          let (_code, comment, has) = r5_latex_split_comment(raw_line.to_owned())
          if has {
            let ctext = comment.trim().to_owned()
            if ctext != "" {
              blocks.push(r5_latex_render_text(ctext, ref_map))
            }
          }
        }
        let vname = r5_report_extract_var_name(cell.source)
        let label = if kind == "list" { "List" } else { "Dict" }
        let ident = if vname != "" {
          " (variable: " + r5_report_sanitize_key(vname, "x") + "; cell: " +
          r5_report_sanitize_key(cell.id, "c") + ")"
        } else {
          " (cell: " + r5_report_sanitize_key(cell.id, "c") + ")"
        }
        blocks.push("% TODO: " + label + " rendering" + ident)
      }
      _ => {
        let cblocks = r5_report_code_cell_blocks(cell, rt, ref_map)
        for b in cblocks {
          blocks.push(b)
        }
      }
    }
  }
  if first_error != "" {
    return Err(first_error)
  }
  let has_figures = figure_count > 0
  let has_tables = table_count > 0
  let body = blocks.join("\n\n")
  let title_tex = r5_latex_render_text(
    if doc.title != "" { doc.title } else { "Cairn Measure" },
    ref_map,
  )
  let sb = StringBuilder()
  let non_ascii = r5_report_has_non_ascii(body) ||
    r5_report_has_non_ascii(title_tex)
  if non_ascii {
    sb.write_string("\\documentclass[UTF8]{ctexart}\n")
  } else {
    sb.write_string("\\documentclass{article}\n")
  }
  sb.write_string("\\usepackage{amsmath,amssymb}\n")
  if has_figures {
    sb.write_string("\\usepackage{graphicx}\n")
  }
  if has_tables {
    sb.write_string("\\usepackage{array}\n\\usepackage{booktabs}\n")
  }
  sb.write_string("\\title{" + title_tex + "}\n")
  sb.write_string("\\author{}\n\\date{}\n")
  sb.write_string("\\begin{document}\n\\maketitle\n\n")
  sb.write_string(body)
  sb.write_string("\n\n\\end{document}\n")
  let tex = sb.to_string()
  if !tex.contains("\\begin{document}") || !tex.contains("\\end{document}") {
    return Err("生成的报告缺少 document 环境")
  }
  match @runtime.r4_write_document_file(path, tex, false, false) {
    Err(e) => Err("写入报告失败: " + e)
    Ok(_) =>
      Ok(
        "report " +
        tex.length().to_string() +
        " 字节，图 " +
        figure_count.to_string() +
        " 个，表 " +
        table_count.to_string() +
        " 个",
      )
  }
}

///|
pub fn AppRuntime::export_report_to(
  self : AppRuntime,
  path : String,
) -> Result[String, String] {
  self.export_report_v2(path)
}
