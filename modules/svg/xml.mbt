// Minimal, strict XML reader for static SVG documents. No DTD/DOCTYPE, no
// custom entities, explicit diagnostics and hard limits.

///|
pub(all) struct SvgLimits {
  max_bytes : Int32
  max_nodes : Int32
  max_path_commands : Int32
  max_depth : Int32
  max_use_depth : Int32
}

///|
pub fn SvgLimits::default() -> SvgLimits {
  {
    max_bytes: 2 * 1024 * 1024,
    max_nodes: 20000,
    max_path_commands: 200000,
    max_depth: 64,
    max_use_depth: 16,
  }
}

///|
#derive(Eq, Debug)
pub(all) struct SvgDiagnostic {
  code : String
  message : String
}

///|
pub fn SvgDiagnostic::to_string(self : SvgDiagnostic) -> String {
  "\{self.code}: \{self.message}"
}

///|
priv struct XNode {
  name : String
  attrs : Array[(String, String)]
  children : Array[XNode]
  text : String
}

///|
priv struct XmlParser {
  chars : Array[Char]
  mut pos : Int32
  mut nodes : Int32
  diagnostics : Array[SvgDiagnostic]
  limits : SvgLimits
}

///|
fn xml_peek(p : XmlParser) -> Char? {
  if p.pos < p.chars.length() {
    Some(p.chars[p.pos])
  } else {
    None
  }
}

///|
fn xml_error(p : XmlParser, code : String, message : String) -> Unit {
  p.diagnostics.push({ code, message })
}

///|
fn xml_parse_hex(s : String) -> Int? {
  if s.length() == 0 {
    return None
  }
  let mut v = 0
  for c in s {
    let cp = c.to_int()
    let d = if cp >= 48 && cp <= 57 {
      cp - 48
    } else if cp >= 65 && cp <= 70 {
      cp - 55
    } else if cp >= 97 && cp <= 102 {
      cp - 87
    } else {
      return None
    }
    v = v * 16 + d
    if v > 0x10FFFF {
      return None
    }
  }
  Some(v)
}

///|
fn xml_parse_dec(s : String) -> Int? {
  if s.length() == 0 {
    return None
  }
  let mut v = 0
  for c in s {
    let cp = c.to_int()
    if cp < 48 || cp > 57 {
      return None
    }
    v = v * 10 + (cp - 48)
    if v > 0x10FFFF {
      return None
    }
  }
  Some(v)
}

///|
fn xml_decode_entities(raw : String, diagnostics : Array[SvgDiagnostic]) -> String {
  if !raw.contains("&") {
    return raw
  }
  let out = StringBuilder()
  let chars : Array[Char] = []
  for c in raw {
    chars.push(c)
  }
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c == '&' {
      let mut j = i + 1
      while j < chars.length() && chars[j] != ';' && j - i < 12 {
        j = j + 1
      }
      if j < chars.length() && chars[j] == ';' {
        let ent = StringBuilder()
        for k in (i + 1)..<j {
          ent.write_char(chars[k])
        }
        let name = ent.to_string()
        let replacement = match name {
          "amp" => "&"
          "lt" => "<"
          "gt" => ">"
          "quot" => "\""
          "apos" => "'"
          _ =>
            if name.length() > 1 && name[0] == '#' {
              let is_hex = name.length() > 2 && (name[1] == 'x' || name[1] == 'X')
              let code = if is_hex {
                xml_parse_hex(name[2:].to_string())
              } else {
                xml_parse_dec(name[1:].to_string())
              }
              match code {
                Some(cp) =>
                  match cp.to_char() {
                    Some(ch) => ch.to_string()
                    None => ""
                  }
                None => {
                  diagnostics.push({
                    code: "invalid_entity",
                    message: "invalid numeric entity &" + name + ";",
                  })
                  ""
                }
              }
            } else {
              diagnostics.push({
                code: "invalid_entity",
                message: "unknown entity &" + name + ";",
              })
              ""
            }
        }
        out.write_string(replacement)
        i = j + 1
      } else {
        out.write_char('&')
        i = i + 1
      }
    } else {
      out.write_char(c)
      i = i + 1
    }
  }
  out.to_string()
}

///|
fn xml_is_name_char(c : Char, first : Bool) -> Bool {
  let cp = c.to_int()
  let letter = (cp >= 65 && cp <= 90) || (cp >= 97 && cp <= 122) || cp == 95 ||
    cp == 58
  if first {
    letter
  } else {
    letter || (cp >= 48 && cp <= 57) || cp == 45 || cp == 46
  }
}

///|
fn xml_read_name(p : XmlParser) -> String {
  let sb = StringBuilder()
  let mut first = true
  while true {
    match xml_peek(p) {
      Some(c) =>
        if xml_is_name_char(c, first) {
          sb.write_char(c)
          p.pos = p.pos + 1
          first = false
        } else {
          break
        }
      None => break
    }
  }
  sb.to_string()
}

///|
fn xml_skip_ws(p : XmlParser) -> Unit {
  while true {
    match xml_peek(p) {
      Some(c) =>
        if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
          p.pos = p.pos + 1
        } else {
          break
        }
      None => break
    }
  }
}

///|
fn xml_starts_with(p : XmlParser, s : String) -> Bool {
  let mut i = 0
  for c in s {
    if p.pos + i >= p.chars.length() {
      return false
    }
    if p.chars[p.pos + i].to_int() != c.to_int() {
      return false
    }
    i = i + 1
  }
  true
}

///|
fn xml_skip_comment(p : XmlParser) -> Bool {
  p.pos = p.pos + 4
  while p.pos < p.chars.length() {
    if xml_starts_with(p, "-->") {
      p.pos = p.pos + 3
      return true
    }
    p.pos = p.pos + 1
  }
  xml_error(p, "invalid_xml", "unterminated comment")
  false
}

///|
fn xml_parse_element(p : XmlParser, depth : Int32) -> XNode? {
  if depth > p.limits.max_depth {
    xml_error(p, "depth_limit", "XML nesting depth limit exceeded")
    return None
  }
  if p.nodes >= p.limits.max_nodes {
    xml_error(p, "node_limit", "SVG node count limit exceeded")
    return None
  }
  p.nodes = p.nodes + 1
  p.pos = p.pos + 1
  let name = xml_read_name(p)
  if name.length() == 0 {
    xml_error(p, "invalid_xml", "missing element name")
    return None
  }
  let attrs : Array[(String, String)] = []
  let mut self_closing = false
  while true {
    xml_skip_ws(p)
    match xml_peek(p) {
      None => {
        xml_error(p, "invalid_xml", "unexpected end of input in tag <" + name + ">")
        return None
      }
      Some('>') => {
        p.pos = p.pos + 1
        break
      }
      Some('/') => {
        p.pos = p.pos + 1
        match xml_peek(p) {
          Some('>') => {
            p.pos = p.pos + 1
            self_closing = true
            break
          }
          _ => {
            xml_error(p, "invalid_xml", "malformed self-closing tag")
            return None
          }
        }
      }
      Some(_) => {
        let attr_name = xml_read_name(p)
        if attr_name.length() == 0 {
          xml_error(p, "invalid_xml", "invalid attribute in <" + name + ">")
          return None
        }
        xml_skip_ws(p)
        if xml_peek(p) != Some('=') {
          xml_error(p, "invalid_xml", "missing '=' after attribute " + attr_name)
          return None
        }
        p.pos = p.pos + 1
        xml_skip_ws(p)
        let quote = match xml_peek(p) {
          Some('"') | Some('\'') => p.chars[p.pos]
          _ => {
            xml_error(p, "invalid_xml", "unquoted attribute value for " + attr_name)
            return None
          }
        }
        p.pos = p.pos + 1
        let sb = StringBuilder()
        let mut closed = false
        while p.pos < p.chars.length() {
          let c = p.chars[p.pos]
          p.pos = p.pos + 1
          if c == quote {
            closed = true
            break
          } else {
            sb.write_char(c)
          }
        }
        if !closed {
          xml_error(p, "invalid_xml", "unterminated attribute value")
          return None
        }
        attrs.push((attr_name, xml_decode_entities(sb.to_string(), p.diagnostics)))
      }
    }
  }
  let children : Array[XNode] = []
  let text = StringBuilder()
  if !self_closing {
    let mut done = false
    while !done {
      match xml_peek(p) {
        None => {
          xml_error(p, "invalid_xml", "unclosed element <" + name + ">")
          return None
        }
        Some('<') => {
          if xml_starts_with(p, "<!--") {
            if !xml_skip_comment(p) {
              return None
            }
          } else if xml_starts_with(p, "<![CDATA[") {
            p.pos = p.pos + 9
            let cdata = StringBuilder()
            let mut found = false
            while p.pos < p.chars.length() {
              if xml_starts_with(p, "]]>") {
                p.pos = p.pos + 3
                found = true
                break
              }
              cdata.write_char(p.chars[p.pos])
              p.pos = p.pos + 1
            }
            if !found {
              xml_error(p, "invalid_xml", "unterminated CDATA")
              return None
            }
            text.write_string(cdata.to_string())
          } else if xml_starts_with(p, "</") {
            p.pos = p.pos + 2
            let end_name = xml_read_name(p)
            xml_skip_ws(p)
            if xml_peek(p) != Some('>') {
              xml_error(p, "invalid_xml", "malformed closing tag </" + end_name + ">")
              return None
            }
            p.pos = p.pos + 1
            if end_name != name {
              xml_error(
                p,
                "invalid_xml",
                "mismatched closing tag for <" + name + ">",
              )
              return None
            }
            done = true
          } else if xml_starts_with(p, "<?") || xml_starts_with(p, "<!") {
            xml_error(
              p,
              "unsupported_xml",
              "processing instruction/DOCTYPE is not supported",
            )
            return None
          } else {
            match xml_parse_element(p, depth + 1) {
              None => return None
              Some(child) => children.push(child)
            }
          }
        }
        Some(_) => {
          let sb = StringBuilder()
          while true {
            match xml_peek(p) {
              Some(c) =>
                if c == '<' {
                  break
                } else {
                  sb.write_char(c)
                  p.pos = p.pos + 1
                }
              None => break
            }
          }
          text.write_string(xml_decode_entities(sb.to_string(), p.diagnostics))
        }
      }
    }
  }
  Some({ name, attrs, children, text: text.to_string() })
}

///|
fn xml_parse_document(p : XmlParser) -> XNode? {
  while true {
    xml_skip_ws(p)
    if xml_starts_with(p, "<?xml") {
      let mut found = false
      while p.pos < p.chars.length() {
        if xml_starts_with(p, "?>") {
          p.pos = p.pos + 2
          found = true
          break
        }
        p.pos = p.pos + 1
      }
      if !found {
        xml_error(p, "invalid_xml", "unterminated XML declaration")
        return None
      }
    } else if xml_starts_with(p, "<!--") {
      if !xml_skip_comment(p) {
        return None
      }
    } else if xml_starts_with(p, "<!DOCTYPE") || xml_starts_with(p, "<!doctype") {
      xml_error(
        p,
        "unsupported_doctype",
        "DOCTYPE/external entities are not allowed",
      )
      return None
    } else if xml_peek(p) is Some('<') {
      break
    } else if xml_peek(p) is None {
      xml_error(p, "invalid_xml", "empty document")
      return None
    } else {
      p.pos = p.pos + 1
    }
  }
  xml_parse_element(p, 0)
}

///|
fn xml_attribute(node : XNode, name : String) -> String? {
  for a in node.attrs {
    if a.0 == name {
      return Some(a.1)
    }
  }
  None
}
