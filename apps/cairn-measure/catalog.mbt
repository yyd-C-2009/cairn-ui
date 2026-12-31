// E08 external language catalog loader + completion engine. The catalog is the
// single source of built-in metadata (src/web/config/language-catalog.json).
// No second hardcoded builtin list is maintained here; missing or malformed
// catalogs degrade to an empty catalog with an explicit diagnostic while
// user-defined symbols keep working.

///|
pub struct CatalogItem {
  pub id : String
  pub category : String
  pub kind : String
  pub name : String
  pub title : String
  pub summary : String
  pub insert : String
  pub signatures : Array[String]
  pub aliases : Array[String]
  pub keywords : Array[String]
  pub params : Array[String]
  pub unit : String
  pub examples : Array[(String, String)]
}

///|
pub struct Catalog {
  pub items : Array[CatalogItem]
  pub categories : Array[(String, String)]
  pub diagnostics : Array[String]
  pub ok : Bool
  pub version : Int
}

///|
pub fn Catalog::empty_with_diagnostic(msg : String) -> Catalog {
  {
    items: [],
    categories: [],
    diagnostics: [msg],
    ok: false,
    version: 0,
  }
}

///|
fn catalog_string_array(m : Map[String, @json.Json], key : String) -> Array[String] {
  let out : Array[String] = []
  match json_get_array(m, key) {
    Some(arr) =>
      for item in arr {
        match item {
          @json.Json::String(s) => out.push(s)
          _ => ()
        }
      }
    None => ()
  }
  out
}

///|
pub fn Catalog::parse(text : String) -> Catalog {
  let cleaned = if text.length() > 0 && text[0].to_int() == 0xFEFF {
    text[1:].to_string()
  } else {
    text
  }
  let root = @json.parse(cleaned) catch {
    e => return Catalog::empty_with_diagnostic("catalog JSON parse error: " + e.to_string())
  }
  let top = match root {
    @json.Json::Object(m) => m
    _ => return Catalog::empty_with_diagnostic("catalog root must be a JSON object")
  }
  let diags : Array[String] = []
  let version = match json_get_number(top, "version") {
    Some(v) => v.round().to_int()
    None => {
      diags.push("catalog missing version")
      0
    }
  }
  let categories : Array[(String, String)] = []
  match json_get_array(top, "categories") {
    Some(arr) =>
      for c in arr {
        match c {
          @json.Json::Object(cm) => {
            let id = json_str_or(cm, "id", "")
            let label = json_str_or(cm, "label", id)
            if id == "" {
              diags.push("catalog category missing id")
            } else {
              categories.push((id, label))
            }
          }
          _ => diags.push("catalog category is not an object")
        }
      }
    None => diags.push("catalog missing categories")
  }
  let known_cats : Map[String, Bool] = Map([])
  for c in categories {
    known_cats[c.0] = true
  }
  let items : Array[CatalogItem] = []
  let seen_ids : Map[String, Bool] = Map([])
  match json_get_array(top, "items") {
    Some(arr) => {
      let mut idx = 0
      for raw in arr {
        match raw {
          @json.Json::Object(m) => {
            let id = json_str_or(m, "id", "")
            let kind = json_str_or(m, "kind", "")
            let name = json_str_or(m, "name", "")
            if id == "" || name == "" {
              diags.push("catalog items[\{idx}] missing id/name")
            } else if seen_ids.contains(id) {
              diags.push("catalog duplicate id: " + id)
            } else {
              seen_ids[id] = true
              let category = json_str_or(m, "category", "")
              if !known_cats.contains(category) {
                diags.push("catalog item \{id} unknown category: \{category}")
              }
              let allowed_kinds = [
                "function", "constant", "keyword", "syntax", "type", "attribute",
                "option", "unit",
              ]
              if !allowed_kinds.contains(kind) {
                diags.push("catalog item \{id} invalid kind: \{kind}")
              }
              let insert = match json_get_string(m, "insert") {
                Some(s) if s != "" => s
                _ => name
              }
              let params : Array[String] = []
              match json_get_array(m, "params") {
                Some(ps) =>
                  for p in ps {
                    match p {
                      @json.Json::Object(pm) => {
                        let pn = json_str_or(pm, "name", "")
                        if pn != "" {
                          params.push(pn)
                        }
                      }
                      _ => ()
                    }
                  }
                None => ()
              }
                           let examples : Array[(String, String)] = []
             match json_get_array(m, "examples") {
               Some(exs) =>
                 for ex in exs {
                   match ex {
                     @json.Json::Object(em) => {
                       let code = json_str_or(em, "code", "")
                       let result = json_str_or(em, "result", "")
                       if code != "" {
                         examples.push((code, result))
                       }
                     }
                     _ => ()
                   }
                 }
               None => ()
             }
             items.push({
                id,
                category,
                kind,
                name,
                title: json_str_or(m, "title", name),
                summary: json_str_or(m, "summary", ""),
                insert,
                signatures: catalog_string_array(m, "signatures"),
                aliases: catalog_string_array(m, "aliases"),
                keywords: catalog_string_array(m, "keywords"),
                params,
                unit: json_str_or(m, "unit", ""),
               examples,
              })
            }
          }
          _ => diags.push("catalog items[\{idx}] is not an object")
        }
        idx = idx + 1
      }
    }
    None => diags.push("catalog missing items")
  }
  {
    items,
    categories,
    diagnostics: diags,
    ok: diags.is_empty(),
    version,
  }
}

///|
pub fn Catalog::item_count(self : Catalog) -> Int {
  self.items.length()
}

///|
pub fn Catalog::diagnostics_line(self : Catalog) -> String {
  if self.ok {
    "catalog ok v\{self.version} items=\{self.items.length()}"
  } else {
    "catalog degraded: " + self.diagnostics.join("; ")
  }
}

///|
pub fn Catalog::find_unit_names(self : Catalog) -> Array[String] {
  let out : Array[String] = []
  for item in self.items {
    if item.kind == "unit" {
      out.push(item.name)
    }
  }
  out
}

///|
pub fn Catalog::search(self : Catalog, query : String) -> Array[CatalogItem] {
  let terms : Array[String] = []
  for t in query.trim().to_owned().split(" ") {
    let tt = t.trim().to_owned().to_lower().to_string()
    if tt != "" {
      terms.push(tt)
    }
  }
  if terms.is_empty() {
    return self.items.copy()
  }
  let out : Array[CatalogItem] = []
  for item in self.items {
    let sb = StringBuilder::new()
    sb.write_string(item.id)
    sb.write_char(' ')
    sb.write_string(item.name)
    sb.write_char(' ')
    sb.write_string(item.title)
    sb.write_char(' ')
    sb.write_string(item.summary)
    for s in item.aliases {
      sb.write_char(' ')
      sb.write_string(s)
    }
    for s in item.keywords {
      sb.write_char(' ')
      sb.write_string(s)
    }
    for s in item.signatures {
      sb.write_char(' ')
      sb.write_string(s)
    }
    for s in item.params {
      sb.write_char(' ')
      sb.write_string(s)
    }
    let hay = sb.to_string().to_lower()
    let mut ok = true
    for t in terms {
      if !hay.contains(t) {
        ok = false
      }
    }
    if ok {
      out.push(item)
    }
  }
  out
}

///|
/// Extracts user-defined variable/formula/function names from all code cells
/// (simple statement-start scan; the kernel remains the authority for scope).
pub fn collect_user_symbols(cells : Array[DocCell]) -> Array[(String, String)] {
  let out : Array[(String, String)] = []
  let seen : Map[String, Bool] = Map([])
  for c in cells {
    if c.kind != CodeBlock {
      continue
    }
    for line in c.source.split("\n") {
      let trimmed = line.trim().to_owned()
      if trimmed == "" || trimmed.has_prefix("#") {
        continue
      }
      let mut name = ""
      let mut kind = "variable"
      let chars = trimmed.to_array()
      let mut i = 0
      // skip leading keyword like "var "
      let mut start = 0
      if trimmed.has_prefix("var ") {
        start = 4
      }
      while start + i < chars.length() {
        let ch = chars[start + i]
        let code = ch.to_int()
        let is_ident = (code >= 65 && code <= 90) ||
          (code >= 97 && code <= 122) ||
          ch == '_' || code >= 128 ||
          (i > 0 && code >= 48 && code <= 57)
        if is_ident {
          i = i + 1
        } else {
          break
        }
      }
      if i > 0 {
        let sb = StringBuilder::new()
        for j = start; j < start + i; j = j + 1 {
          sb.write_char(chars[j])
        }
        name = sb.to_string()
        // look at what follows the identifier
        let mut k = start + i
        while k < chars.length() && (chars[k] == ' ' || chars[k] == '\t') {
          k = k + 1
        }
        if k < chars.length() && chars[k] == '[' {
          // formula definition if followed eventually by ] :=
          let rest = trimmed.substring(start=k, end=trimmed.length()).to_string()
          if rest.contains(":=") {
            kind = "formula"
          } else if rest.contains("=") {
            kind = "variable"
          }
        } else if k + 1 < chars.length() && chars[k] == ':' && chars[k + 1] == '=' {
          kind = "function"
        } else if k < chars.length() && chars[k] == '=' {
          if k + 1 >= chars.length() || chars[k + 1] != '=' {
            kind = "variable"
          }
        }
      }
      if name != "" && !seen.contains(name) {
        seen[name] = true
        out.push((name, kind))
      }
    }
  }
  out
}

///|
pub struct CompletionCandidate {
  pub name : String
  pub insert : String
  pub kind : String
  pub detail : String
  pub from_user : Bool
}

///|
pub struct CompletionState {
  pub mut visible : Bool
  pub mut items : Array[CompletionCandidate]
  pub mut active : Int32
  pub mut prefix : String
  pub mut prefix_start : Int32
  pub mut mode : String
  pub mut context_cell : String
}

///|
pub fn CompletionState::empty() -> CompletionState {
  {
    visible: false,
    items: [],
    active: 0,
    prefix: "",
    prefix_start: 0,
    mode: "name",
    context_cell: "",
  }
}

///|
pub fn string_rfind(s : String, needle : String) -> Int? {
  let n = s.length()
  let m = needle.length()
  if m == 0 {
    return Some(n)
  }
  if m > n {
    return None
  }
  let mut i = n - m
  while i >= 0 {
    if s.substring(start=i, end=i + m).to_string() == needle {
      return Some(i)
    }
    i = i - 1
  }
  None
}

///|
pub fn string_trim_left(s : String) -> String {
  let chars = s.to_array()
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
      i = i + 1
    } else {
      break
    }
  }
  s.substring(start=i, end=chars.length()).to_string()
}

///|
pub fn string_trim_right(s : String) -> String {
  let chars = s.to_array()
  let mut i = chars.length()
  while i > 0 {
    let c = chars[i - 1]
    if c == ' ' || c == '\t' || c == '\r' || c == '\n' {
      i = i - 1
    } else {
      break
    }
  }
  s.substring(start=0, end=i).to_string()
}

///|
pub fn completion_prefix_at(source : String, caret : Int32) -> (String, Int32, String) {
  let total = source.length()
  let pos = if caret < 0 {
    0
  } else if caret > total {
    total
  } else {
    caret
  }
  let before = source.substring(start=0, end=pos).to_string()
  // ref["label"] completion
  match string_rfind(before, "ref[") {
    Some(ri) => {
      let tail = before.substring(start=ri + 4, end=before.length()).to_string()
      let t = string_trim_left(tail)
      if t.has_prefix("\"") || t.has_prefix("'") {
        let quote = if t.has_prefix("'") { "'" } else { "\"" }
        let after_q = t.substring(start=1, end=t.length()).to_string()
        if !after_q.contains(quote) && !after_q.contains("]") {
          let start = pos - after_q.length()
          return (after_q, start, "ref")
        }
      }
    }
    None => ()
  }
  // current identifier prefix
  let chars = before.to_array()
  let mut i = chars.length()
  while i > 0 {
    let ch = chars[i - 1]
    let code = ch.to_int()
    let is_ident = (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) ||
      (code >= 48 && code <= 57) ||
      ch == '_' || code >= 128
    if is_ident {
      i = i - 1
    } else {
      break
    }
  }
  let sb = StringBuilder::new()
  for j = i; j < chars.length(); j = j + 1 {
    sb.write_char(chars[j])
  }
  let prefix = sb.to_string()
  let start = pos - prefix.length()
  let before_prefix = source.substring(start=0, end=start).to_string()
  let mut mode = "name"
  if before_prefix.length() > 0 {
    let bchars = before_prefix.to_array()
    let last = bchars[bchars.length() - 1]
    if last == ' ' || last == '\t' {
      let trimmed = string_trim_right(before_prefix)
      if trimmed.length() > 0 {
        let tchars = trimmed.to_array()
        let prev = tchars[tchars.length() - 1]
        let prev_code = prev.to_int()
        if prev_code >= 48 && prev_code <= 57 {
          mode = "unit"
        } else if prev == ']' {
          mode = "property"
        }
      }
    }
  }
  if mode == "name" && completion_callee_at(source, pos) != "" {
    mode = "param"
  }
  (prefix, start, mode)
}

///|
pub fn completion_candidates(
  catalog : Catalog,
  cells : Array[DocCell],
  source : String,
  caret : Int32,
  labels : Array[String],
) -> Array[CompletionCandidate] {
  let (prefix, _start, mode) = completion_prefix_at(source, caret)
  let low = prefix.to_lower()
  let out : Array[CompletionCandidate] = []
  let seen : Map[String, Bool] = Map([])
  if mode == "param" {
    let callee = completion_callee_at(source, caret).to_lower()
    if callee != "" {
      for item in catalog.items {
        if item.name.to_lower() == callee {
          for p in item.params {
            if p.to_lower().has_prefix(low) && !seen.contains(p) {
              seen[p] = true
              out.push({
                name: p,
                insert: p,
                kind: "param",
                detail: item.name + " 参数",
                from_user: false,
              })
            }
          }
        }
      }
    }
  }
  if mode == "ref" {
    for name in labels {
      if name.to_lower().has_prefix(low) {
        out.push({
          name,
          insert: name,
          kind: "ref",
          detail: "标签引用",
          from_user: false,
        })
        seen[name] = true
      }
    }
    return out
  }
  let user = collect_user_symbols(cells)
  if mode != "unit" && mode != "property" {
    for pair in user {
      let name = pair.0
      if name.to_lower().has_prefix(low) && !seen.contains(name) {
        seen[name] = true
        out.push({
          name,
          insert: name,
          kind: pair.1,
          detail: "用户" + pair.1,
          from_user: true,
        })
      }
    }
  }
  for item in catalog.items {
    if mode == "unit" && item.kind != "unit" {
      continue
    }
    if mode == "property" && item.kind != "attribute" && item.kind != "function" {
      continue
    }
    let mut matched = item.name.to_lower().has_prefix(low)
    if !matched {
      for alias in item.aliases {
        if alias.to_lower().has_prefix(low) {
          matched = true
        }
      }
    }
    if matched && !seen.contains(item.name) {
      seen[item.name] = true
      let detail = if item.kind == "unit" {
        item.summary
      } else if item.signatures.length() > 0 {
        item.signatures[0]
      } else {
        item.title
      }
      out.push({
        name: item.name,
        insert: item.insert,
        kind: item.kind,
        detail,
        from_user: false,
      })
    }
  }
  if out.length() > 40 {
    let trimmed : Array[CompletionCandidate] = []
    for i in 0..<40 {
      trimmed.push(out[i])
    }
    return trimmed
  }
  out
}
///|
/// Returns the innermost open call/bracket callee name before the caret, or
/// empty when the caret is outside any bracket group.
pub fn completion_callee_at(source : String, caret : Int32) -> String {
  let total = source.length()
  let pos = if caret < 0 {
    0
  } else if caret > total {
    total
  } else {
    caret
  }
  let before = source.substring(start=0, end=pos).to_string().to_array()
  let stack : Array[String] = []
  let sb = StringBuilder()
  let mut i = 0
  while i < before.length() {
    let c = before[i]
    let cp = c.to_int()
    let is_ident = (cp >= 65 && cp <= 90) || (cp >= 97 && cp <= 122) ||
      (cp >= 48 && cp <= 57) || c == '_' || cp >= 128
    if is_ident {
      sb.write_char(c)
      i = i + 1
    } else {
      let tok = sb.to_string()
      sb.reset()
      if c == '[' {
        stack.push(tok)
      } else if c == ']' {
        if stack.length() > 0 {
          ignore(stack.pop())
        }
      } else if c == '"' {
        let mut j = i + 1
        while j < before.length() && before[j] != '"' {
          j = j + 1
        }
        i = j
      }
      i = i + 1
    }
  }
  if stack.length() > 0 {
    stack[stack.length() - 1]
  } else {
    ""
  }
}
