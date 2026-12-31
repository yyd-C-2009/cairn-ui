// .cmeasure document model for the R5 native app. The model preserves all
// unknown top-level/cell fields, settings, datasets, labels, captions,
// refBindings, view state and cell order. Edits only touch `source` (and the
// optional app extension `kind` for text/formula blocks).

///|
pub const DOC_SCHEMA : Int = 1

///|
pub const DOC_LANGUAGE : String = "0.1"

///|
pub const R5_MAX_DOCUMENT_BYTES : Int32 = 8 * 1024 * 1024

///|
#derive(Eq, Debug)
pub(all) enum BlockKind {
  CodeBlock
  TextBlock
  FormulaBlock
}

///|
pub fn BlockKind::label(self : BlockKind) -> String {
  match self {
    CodeBlock => "code"
    TextBlock => "text"
    FormulaBlock => "formula"
  }
}

///|
pub fn BlockKind::from_label(s : String) -> BlockKind {
  match s {
    "text" => TextBlock
    "formula" => FormulaBlock
    _ => CodeBlock
  }
}

///|
pub struct DocCell {
  pub id : String
  pub mut source : String
  pub mut kind : BlockKind
  pub fields : Map[String, @json.Json]
  pub mut collapsed : Bool
}

///|
pub struct DocModel {
  priv raw_top : Map[String, @json.Json]
  pub cells : Array[DocCell]
  pub mut title : String
  pub id : String
  pub mut path : String
  pub mut version : Int64
  pub mut saved_version : Int64
  pub mut last_saved_path : String
  priv mut next_cell_seq : Int
}

///|
fn doc_make_cell(
  id : String,
  source : String,
  kind : BlockKind,
  fields : Map[String, @json.Json],
) -> DocCell {
  {
    id,
    source,
    kind,
    fields,
    collapsed: false,
  }
}

///|
pub fn DocModel::new_document() -> DocModel {
  let raw : Map[String, @json.Json] = Map([])
  raw["schema"] = @json.Json::number(1.0)
  raw["language"] = @json.Json::string("0.1")
  raw["id"] = @json.Json::string("untitled")
  raw["title"] = @json.Json::string("未命名文档")
  raw["revision"] = @json.Json::number(1.0)
  let settings : Map[String, @json.Json] = Map([])
  settings["uncertaintyDigits"] = @json.Json::number(2.0)
  settings["notation"] = @json.Json::string("auto")
  settings["targetUnit"] = @json.Json::string("")
  settings["view"] = @json.Json::string("compact")
  raw["settings"] = @json.Json::object(settings)
  raw["cells"] = @json.Json::array([])
  let fields : Map[String, @json.Json] = Map([])
  let cell = doc_make_cell("c1", "", CodeBlock, fields)
  let doc : DocModel = {
    raw_top: raw,
    cells: [cell],
    title: "未命名文档",
    id: "untitled",
    path: "",
    version: 0L,
    saved_version: 0L,
    last_saved_path: "",
    next_cell_seq: 2,
  }
  doc
}

///|
pub fn DocModel::new_with_cells(
  id : String,
  title : String,
  cells : Array[DocCell],
) -> DocModel {
  let raw : Map[String, @json.Json] = Map([])
  raw["schema"] = @json.Json::number(1.0)
  raw["language"] = @json.Json::string("0.1")
  raw["id"] = @json.Json::string(id)
  raw["title"] = @json.Json::string(title)
  raw["revision"] = @json.Json::number(1.0)
  let settings : Map[String, @json.Json] = Map([])
  settings["uncertaintyDigits"] = @json.Json::number(2.0)
  settings["notation"] = @json.Json::string("auto")
  settings["targetUnit"] = @json.Json::string("")
  settings["view"] = @json.Json::string("compact")
  raw["settings"] = @json.Json::object(settings)
  raw["cells"] = @json.Json::array([])
  {
    raw_top: raw,
    cells,
    title,
    id,
    path: "",
    version: 0L,
    saved_version: 0L,
    last_saved_path: "",
    next_cell_seq: cells.length() + 1,
  }
}

///|
fn strip_bom(text : String) -> String {
  if text.length() > 0 && text[0].to_int() == 0xFEFF {
    text[1:].to_string()
  } else {
    text
  }
}

///|
pub fn DocModel::parse(text : String, path : String) -> Result[DocModel, String] {
  let cleaned = strip_bom(text)
  let root = @json.parse(cleaned) catch {
    e => return Err("JSON 解析失败: " + e.to_string())
  }
  let top = match root {
    @json.Json::Object(m) => m
    _ => return Err("文档顶层必须是 JSON 对象")
  }
  match top.get("schema") {
    Some(@json.Json::Number(v, ..)) =>
      if v != 1.0 {
        return Err("schema 必须为 1（当前为 \{v}）")
      }
    None => return Err("文档缺少字段 schema（应为 1）")
    Some(_) => return Err("字段 schema 必须是数字 1")
  }
  match top.get("language") {
    Some(@json.Json::String(s)) =>
      if s != "0.1" {
        return Err("不支持的 language 版本 \{s}（只支持 \"0.1\"）")
      }
    None => return Err("文档缺少字段 language（应为 \"0.1\"）")
    Some(_) => return Err("字段 language 必须是字符串 \"0.1\"")
  }
  let raw_cells = match top.get("cells") {
    Some(@json.Json::Array(a)) => a
    None => return Err("文档缺少字段 cells（应为数组）")
    Some(_) => return Err("字段 cells 必须是数组")
  }
  let cells : Array[DocCell] = []
  let seen : Map[String, Bool] = Map([])
  let mut idx = 0
  for item in raw_cells {
    match item {
      @json.Json::Object(cm) => {
        let id = match cm.get("id") {
          Some(@json.Json::String(s)) if s != "" => s
          Some(@json.Json::String(_)) => return Err("cells[\{idx}].id 不能为空")
          _ => return Err("cells[\{idx}].id 必须是字符串")
        }
        if seen.contains(id) {
          return Err("cells 中 id 重复: \{id}")
        }
        seen[id] = true
        let source = match cm.get("source") {
          Some(@json.Json::String(s)) => s
          _ => return Err("cells[\{idx}].source 必须是字符串")
        }
        match cm.get("display") {
          Some(@json.Json::Object(_)) | None => ()
          Some(_) => return Err("cells[\{idx}].display 必须是对象")
        }
        let mut kind = CodeBlock
        match cm.get("kind") {
          Some(@json.Json::String(s)) => kind = BlockKind::from_label(s)
          Some(_) => return Err("cells[\{idx}].kind 必须是字符串")
          None => ()
        }
        if kind is CodeBlock {
          match cm.get("type") {
            Some(@json.Json::String(s)) if s == "text" || s == "formula" =>
              kind = BlockKind::from_label(s)
            _ => ()
          }
        }
        let fields = json_copy_map(cm)
        let collapsed = match cm.get("collapsed") {
          Some(@json.Json::True) => true
          _ => false
        }
        cells.push(doc_make_cell(id, source, kind, fields))
      }
      _ => return Err("cells[\{idx}] 必须是对象 {id,source}")
    }
    idx = idx + 1
  }
  match top.get("settings") {
    Some(@json.Json::Object(_)) | None => ()
    Some(_) => return Err("settings 必须是对象")
  }
  match top.get("view") {
    Some(@json.Json::Object(_)) | Some(@json.Json::Null) | None => ()
    Some(_) => return Err("view 必须是对象")
  }
  match top.get("labels") {
    Some(@json.Json::Array(_)) | Some(@json.Json::Null) | None => ()
    Some(_) => return Err("labels 必须是数组")
  }
  match top.get("captions") {
    Some(@json.Json::Object(_)) | None => ()
    Some(_) => return Err("captions 必须是对象")
  }
  match top.get("refBindings") {
    Some(@json.Json::Object(_)) | None => ()
    Some(_) => return Err("refBindings 必须是对象")
  }
  match top.get("id") {
    Some(@json.Json::String(_)) | None => ()
    Some(_) => return Err("字段 id 必须是字符串")
  }
  match top.get("title") {
    Some(@json.Json::String(_)) | None => ()
    Some(_) => return Err("字段 title 必须是字符串")
  }
  let title = json_str_or(top, "title", "未命名文档")
  let id = json_str_or(top, "id", "untitled")
  let doc : DocModel = {
    raw_top: json_copy_map(top),
    cells,
    title,
    id,
    path,
    version: 0L,
    saved_version: 0L,
    last_saved_path: path,
    next_cell_seq: cells.length() + 1,
  }
  Ok(doc)
}

///|
/// Serialize the document: preserve raw_top unknown fields, rebuild cells
/// preserving each cell's unknown fields/display/comment metadata.
pub fn DocModel::serialize(self : DocModel) -> String {
  let out = json_copy_map(self.raw_top)
  let arr : Array[@json.Json] = []
  for c in self.cells {
    let cm = json_copy_map(c.fields)
    cm["id"] = @json.Json::string(c.id)
    cm["source"] = @json.Json::string(c.source)
    match c.kind {
      CodeBlock => {
        match cm.get("kind") {
          Some(@json.Json::String(s)) if s == "code" => cm.remove("kind")
          _ => ()
        }
      }
      TextBlock => cm["kind"] = @json.Json::string("text")
      FormulaBlock => cm["kind"] = @json.Json::string("formula")
    }
    arr.push(@json.Json::object(cm))
  }
  out["cells"] = @json.Json::array(arr)
  out["title"] = @json.Json::string(self.title)
  out["id"] = @json.Json::string(self.id)
  @json.Json::object(out).stringify()
}

///|
pub fn DocModel::raw_get(self : DocModel, key : String) -> @json.Json? {
  self.raw_top.get(key)
}

///|
pub fn DocModel::set_setting(self : DocModel, key : String, value : @json.Json) -> Unit {
  let sm = match self.raw_top.get("settings") {
    Some(@json.Json::Object(m)) => json_copy_map(m)
    _ => Map([])
  }
  sm.set(key, value)
  self.raw_top.set("settings", @json.Json::object(sm))
  self.touch()
}

///|
pub fn DocModel::settings_map(self : DocModel) -> Map[String, @json.Json] {
  match self.raw_top.get("settings") {
    Some(@json.Json::Object(m)) => m
    _ => Map([])
  }
}

///|
pub fn DocModel::display_options(self : DocModel) -> (Int, String) {
  match self.raw_top.get("settings") {
    Some(@json.Json::Object(sm)) => {
      let digits = match json_get_number(sm, "uncertaintyDigits") {
        Some(v) => {
          let n = v.round().to_int()
          if n < 1 {
            1
          } else if n > 3 {
            3
          } else {
            n
          }
        }
        None => 2
      }
      let notation = match json_get_string(sm, "notation") {
        Some(s) if s == "plain" || s == "sci" || s == "auto" => s
        _ => "auto"
      }
      (digits, notation)
    }
    _ => (2, "auto")
  }
}

///|
pub fn DocModel::find_index(self : DocModel, id : String) -> Int {
  for i = 0; i < self.cells.length(); i = i + 1 {
    if self.cells[i].id == id {
      return i
    }
  }
  -1
}

///|
pub fn DocModel::find_cell(self : DocModel, id : String) -> DocCell? {
  let idx = self.find_index(id)
  if idx >= 0 {
    Some(self.cells[idx])
  } else {
    None
  }
}

///|
pub fn DocModel::touch(self : DocModel) -> Unit {
  self.version = self.version + 1L
}

///|
pub fn DocModel::is_dirty(self : DocModel) -> Bool {
  self.version != self.saved_version
}

///|
pub fn DocModel::mark_saved(self : DocModel, path : String, version_at_save : Int64) -> Unit {
  self.path = path
  self.last_saved_path = path
  self.saved_version = version_at_save
}

///|
pub fn DocModel::unique_cell_id(self : DocModel, prefix : String) -> String {
  let mut n = self.next_cell_seq
  let mut candidate = ""
  let mut found = false
  while !found {
    candidate = prefix + n.to_string()
    if self.find_index(candidate) < 0 {
      found = true
    } else {
      n = n + 1
    }
  }
  self.next_cell_seq = n + 1
  candidate
}

///|
pub fn DocModel::set_source(self : DocModel, id : String, source : String) -> Bool {
  let idx = self.find_index(id)
  if idx < 0 {
    return false
  }
  if self.cells[idx].source == source {
    return false
  }
  self.cells[idx].source = source
  self.touch()
  true
}

///|
pub fn DocModel::set_title(self : DocModel, title : String) -> Bool {
  if self.title == title {
    return false
  }
  self.title = title
  self.touch()
  true
}

///|
pub fn DocModel::add_cell_after(
  self : DocModel,
  anchor_id : String,
  kind : BlockKind,
  source : String,
) -> String {
  let prefix = match kind {
    TextBlock => "t"
    FormulaBlock => "f"
    CodeBlock => "c"
  }
  let id = self.unique_cell_id(prefix)
  let cell = doc_make_cell(id, source, kind, Map([]))
  let idx = self.find_index(anchor_id)
  if idx < 0 {
    self.cells.push(cell)
  } else {
    let next : Array[DocCell] = []
    for i = 0; i < self.cells.length(); i = i + 1 {
      next.push(self.cells[i])
      if i == idx {
        next.push(cell)
      }
    }
    self.cells.clear()
    for c in next {
      self.cells.push(c)
    }
  }
  self.touch()
  id
}

///|
pub fn DocModel::remove_cell(self : DocModel, id : String) -> Bool {
  let idx = self.find_index(id)
  if idx < 0 {
    return false
  }
  ignore(self.cells.remove(idx))
  self.touch()
  true
}

///|
pub fn DocModel::duplicate_cell(self : DocModel, id : String) -> String? {
  let idx = self.find_index(id)
  if idx < 0 {
    return None
  }
  let orig = self.cells[idx]
  let prefix = match orig.kind {
    TextBlock => "t"
    FormulaBlock => "f"
    CodeBlock => "c"
  }
  let new_id = self.unique_cell_id(prefix)
  let fields = json_copy_map(orig.fields)
  fields["id"] = @json.Json::string(new_id)
  fields["source"] = @json.Json::string(orig.source)
  let copy = doc_make_cell(new_id, orig.source, orig.kind, fields)
  let next : Array[DocCell] = []
  for i = 0; i < self.cells.length(); i = i + 1 {
    next.push(self.cells[i])
    if i == idx {
      next.push(copy)
    }
  }
  self.cells.clear()
  for c in next {
    self.cells.push(c)
  }
  self.touch()
  Some(new_id)
}

///|
pub fn DocModel::move_cell(self : DocModel, id : String, delta : Int) -> Bool {
  let idx = self.find_index(id)
  if idx < 0 {
    return false
  }
  let target = idx + delta
  if target < 0 || target >= self.cells.length() {
    return false
  }
  let tmp = self.cells[idx]
  self.cells[idx] = self.cells[target]
  self.cells[target] = tmp
  self.touch()
  true
}

///|
pub fn DocModel::set_kind(self : DocModel, id : String, kind : BlockKind) -> Bool {
  let idx = self.find_index(id)
  if idx < 0 {
    return false
  }
  if self.cells[idx].kind == kind {
    return false
  }
  self.cells[idx].kind = kind
  self.touch()
  true
}

///|
pub fn DocModel::toggle_collapsed(self : DocModel, id : String) -> Bool {
  let idx = self.find_index(id)
  if idx < 0 {
    return false
  }
  self.cells[idx].collapsed = !self.cells[idx].collapsed
  true
}

///|
pub fn DocModel::cells_fingerprint(self : DocModel) -> String {
  let sb = StringBuilder::new()
  for c in self.cells {
    sb.write_string(c.id)
    sb.write_char('\u{1f}')
    sb.write_string(c.kind.label())
    sb.write_char('\u{1f}')
    sb.write_string(c.source)
    sb.write_char('\u{1e}')
  }
  sb.to_string()
}
