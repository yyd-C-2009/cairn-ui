// LaTeX math source parser. Supports a documented subset of common LaTeX math
// syntax and reports unknown commands, unmatched braces/delimiters, missing
// arguments and nesting limits as explicit diagnostics.

///|
pub const MATH_MAX_COMMANDS : Int32 = 60000

///|
fn math_supported_command_names() -> Array[String] {
  [
    "frac", "dfrac", "tfrac", "sqrt", "left", "right", "begin", "end",
    "mathbf", "mathrm", "mathit", "mathsf", "mathcal", "mathbb", "operatorname",
    "text", "bar", "hat", "tilde", "vec", "dot", "ddot", "overline", "underline",
    "sum", "prod", "int", "oint", "lim", "limsup", "liminf", "sup", "inf",
    "max", "min", "sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos",
    "arctan", "sinh", "cosh", "tanh", "log", "ln", "exp", "det", "dim", "ker",
    "alpha", "beta", "gamma", "delta", "epsilon", "varepsilon", "zeta", "eta",
    "theta", "vartheta", "iota", "kappa", "lambda", "mu", "nu", "xi", "pi",
    "varpi", "rho", "varrho", "sigma", "varsigma", "tau", "upsilon", "phi",
    "varphi", "chi", "psi", "omega", "Gamma", "Delta", "Theta", "Lambda", "Xi",
    "Pi", "Sigma", "Upsilon", "Phi", "Psi", "Omega",
    "cdot", "times", "div", "pm", "mp", "ge", "geq", "le", "leq", "ne", "neq",
    "approx", "equiv", "sim", "simeq", "propto", "infty", "partial", "nabla",
    "to", "rightarrow", "leftarrow", "Rightarrow", "Leftarrow", "leftrightarrow",
    "cdots", "ldots", "dots", "dotsb", "dotsc", "forall", "exists", "in", "notin",
    "subset", "subseteq", "cup", "cap", "emptyset", "varnothing", "prime",
    "angle", "perp", "parallel", "hbar", "ell", "Re", "Im", "langle", "rangle",
    "lvert", "rvert", "lVert", "rVert", "mid", "Vert", "vert", "quad", "qquad",
  ]
}

///|
/// Sorted capability list for UI/help and unsupported-command diagnostics.
pub fn math_supported_commands() -> Array[String] {
  math_supported_command_names()
}

///|
priv struct LatexParser {
  chars : Array[Char]
  source : String
  mut pos : Int32
  mut depth : Int32
  max_depth : Int32
  diags : Array[MathDiagnostic]
  mut command_count : Int32
  mut stop_bracket : Bool
}

///|
fn LatexParser::peek(p : LatexParser) -> Char? {
  if p.pos >= p.chars.length() {
    None
  } else {
    Some(p.chars[p.pos])
  }
}

///|
fn LatexParser::at(p : LatexParser, i : Int32) -> Char? {
  let idx = p.pos + i
  if idx < 0 || idx >= p.chars.length() {
    None
  } else {
    Some(p.chars[idx])
  }
}

///|
fn LatexParser::error(p : LatexParser, code : String, message : String) -> Unit {
  p.diags.push({ code, message, offset: p.pos })
}

///|
fn LatexParser::skip_spaces(p : LatexParser) -> Unit {
  while true {
    match p.peek() {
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
fn math_trim(s : String) -> String {
  s.trim().to_string()
}

///|
fn math_char_is_letter(c : Char) -> Bool {
  let cp = c.to_int()
  (cp >= 65 && cp <= 90) || (cp >= 97 && cp <= 122)
}

///|
fn math_char_is_digit(c : Char) -> Bool {
  let cp = c.to_int()
  cp >= 48 && cp <= 57
}

///|
fn LatexParser::read_command_name(p : LatexParser) -> String {
  match p.peek() {
    None => ""
    Some(c) =>
      if math_char_is_letter(c) {
        let sb = StringBuilder()
        while true {
          match p.peek() {
            Some(ch) =>
              if math_char_is_letter(ch) {
                sb.write_char(ch)
                p.pos = p.pos + 1
              } else {
                break
              }
            None => break
          }
        }
        sb.to_string()
      } else {
        p.pos = p.pos + 1
        c.to_string()
      }
  }
}

///|
fn LatexParser::peek_command_name(p : LatexParser) -> String {
  match p.peek() {
    Some('\\') => {
      let save = p.pos
      p.pos = p.pos + 1
      let name = p.read_command_name()
      p.pos = save
      name
    }
    _ => ""
  }
}

///|
fn LatexParser::enter_depth(p : LatexParser) -> Unit {
  p.depth = p.depth + 1
}

///|
fn LatexParser::leave_depth(p : LatexParser) -> Unit {
  p.depth = p.depth - 1
}

///|
fn LatexParser::parse_sequence(p : LatexParser) -> MathExprNode {
  let items : Array[MathExprNode] = []
  while true {
    p.skip_spaces()
    match p.peek() {
      None => break
      Some('}') | Some('&') => break
      Some(']') =>
        if p.stop_bracket {
          break
        } else {
          match p.parse_primary() {
            Some(n) => items.push(n)
            None => break
          }
        }
      Some('\\') => {
        let name = p.peek_command_name()
        if name == "right" || name == "end" || name == "\\" {
          break
        }
        match p.parse_primary() {
          Some(n) => items.push(n)
          None => break
        }
      }
      Some(_) =>
        match p.parse_primary() {
          Some(n) => items.push(n)
          None => break
        }
    }
  }
  if items.length() == 1 {
    items[0]
  } else {
    MathRow(items)
  }
}

///|
fn LatexParser::parse_group(p : LatexParser) -> MathExprNode? {
  p.skip_spaces()
  match p.peek() {
    Some('{') => {
      p.enter_depth()
      if p.depth > p.max_depth {
        p.error(
          "deep_nesting",
          "formula nesting exceeds limit \{p.max_depth}",
        )
        p.leave_depth()
        return None
      }
      p.pos = p.pos + 1
      let inner = p.parse_sequence()
      p.skip_spaces()
      match p.peek() {
        Some('}') => {
          p.pos = p.pos + 1
          p.leave_depth()
          Some(inner)
        }
        _ => {
          p.error("missing_close_brace", "missing '}' for group")
          p.leave_depth()
          None
        }
      }
    }
    None => None
    Some(_) => p.parse_primary_atom_for_script()
  }
}

///|
fn LatexParser::parse_required_arg(
  p : LatexParser,
  code : String,
  context : String,
) -> MathExprNode? {
  p.skip_spaces()
  match p.peek() {
    None => {
      p.error(code, "missing argument for " + context)
      None
    }
    Some(_) => {
      let diag_count = p.diags.length()
      match p.parse_group() {
        None => {
          if p.diags.length() == diag_count {
            p.error(code, "invalid argument for " + context)
          }
          None
        }
        Some(n) => Some(n)
      }
    }
  }
}

///|
fn latex_greek(name : String) -> String? {
  match name {
    "alpha" => Some("α")
    "beta" => Some("β")
    "gamma" => Some("γ")
    "delta" => Some("δ")
    "epsilon" => Some("ϵ")
    "varepsilon" => Some("ε")
    "zeta" => Some("ζ")
    "eta" => Some("η")
    "theta" => Some("θ")
    "vartheta" => Some("ϑ")
    "iota" => Some("ι")
    "kappa" => Some("κ")
    "lambda" => Some("λ")
    "mu" => Some("μ")
    "nu" => Some("ν")
    "xi" => Some("ξ")
    "pi" => Some("π")
    "varpi" => Some("ϖ")
    "rho" => Some("ρ")
    "varrho" => Some("ϱ")
    "sigma" => Some("σ")
    "varsigma" => Some("ς")
    "tau" => Some("τ")
    "upsilon" => Some("υ")
    "phi" => Some("ϕ")
    "varphi" => Some("φ")
    "chi" => Some("χ")
    "psi" => Some("ψ")
    "omega" => Some("ω")
    "Gamma" => Some("Γ")
    "Delta" => Some("Δ")
    "Theta" => Some("Θ")
    "Lambda" => Some("Λ")
    "Xi" => Some("Ξ")
    "Pi" => Some("Π")
    "Sigma" => Some("Σ")
    "Upsilon" => Some("Υ")
    "Phi" => Some("Φ")
    "Psi" => Some("Ψ")
    "Omega" => Some("Ω")
    _ => None
  }
}

///|
fn latex_symbol(name : String) -> (String, MathAtomClass, MathFontStyle)? {
  match name {
    "cdot" => Some(("·", AtomBin, MathRoman))
    "times" => Some(("×", AtomBin, MathRoman))
    "div" => Some(("÷", AtomBin, MathRoman))
    "pm" => Some(("±", AtomBin, MathRoman))
    "mp" => Some(("∓", AtomBin, MathRoman))
    "ge" | "geq" => Some(("≥", AtomRel, MathRoman))
    "le" | "leq" => Some(("≤", AtomRel, MathRoman))
    "ne" | "neq" => Some(("≠", AtomRel, MathRoman))
    "approx" => Some(("≈", AtomRel, MathRoman))
    "equiv" => Some(("≡", AtomRel, MathRoman))
    "sim" => Some(("∼", AtomRel, MathRoman))
    "simeq" => Some(("≃", AtomRel, MathRoman))
    "propto" => Some(("∝", AtomRel, MathRoman))
    "to" | "rightarrow" => Some(("→", AtomRel, MathRoman))
    "leftarrow" => Some(("←", AtomRel, MathRoman))
    "Rightarrow" => Some(("⇒", AtomRel, MathRoman))
    "Leftarrow" => Some(("⇐", AtomRel, MathRoman))
    "leftrightarrow" => Some(("↔", AtomRel, MathRoman))
    "in" => Some(("∈", AtomRel, MathRoman))
    "notin" => Some(("∉", AtomRel, MathRoman))
    "subset" => Some(("⊂", AtomRel, MathRoman))
    "subseteq" => Some(("⊆", AtomRel, MathRoman))
    "perp" => Some(("⊥", AtomRel, MathRoman))
    "parallel" => Some(("∥", AtomRel, MathRoman))
    "cdots" | "dotsb" => Some(("⋯", AtomInner, MathRoman))
    "ldots" | "dotsc" | "dots" => Some(("…", AtomInner, MathRoman))
    "forall" => Some(("∀", AtomOrd, MathRoman))
    "exists" => Some(("∃", AtomOrd, MathRoman))
    "infty" => Some(("∞", AtomOrd, MathRoman))
    "partial" => Some(("∂", AtomOrd, MathItalic))
    "nabla" => Some(("∇", AtomOrd, MathRoman))
    "cup" => Some(("∪", AtomBin, MathRoman))
    "cap" => Some(("∩", AtomBin, MathRoman))
    "emptyset" | "varnothing" => Some(("∅", AtomOrd, MathRoman))
    "prime" => Some(("′", AtomOrd, MathRoman))
    "angle" => Some(("∠", AtomOrd, MathRoman))
    "hbar" => Some(("ℏ", AtomOrd, MathItalic))
    "ell" => Some(("ℓ", AtomOrd, MathItalic))
    "Re" => Some(("ℜ", AtomOrd, MathRoman))
    "Im" => Some(("ℑ", AtomOrd, MathRoman))
    "mid" => Some(("|", AtomRel, MathRoman))
    "Vert" | "lVert" | "rVert" => Some(("‖", AtomOrd, MathRoman))
    "vert" | "lvert" | "rvert" => Some(("|", AtomOrd, MathRoman))
    "langle" => Some(("⟨", AtomOpen, MathRoman))
    "rangle" => Some(("⟩", AtomClose, MathRoman))
    _ => None
  }
}

///|
fn latex_operator_name(name : String) -> (String, MathBigOpKind)? {
  match name {
    "sin" => Some(("sin", BigOperatorName))
    "cos" => Some(("cos", BigOperatorName))
    "tan" => Some(("tan", BigOperatorName))
    "cot" => Some(("cot", BigOperatorName))
    "sec" => Some(("sec", BigOperatorName))
    "csc" => Some(("csc", BigOperatorName))
    "arcsin" => Some(("arcsin", BigOperatorName))
    "arccos" => Some(("arccos", BigOperatorName))
    "arctan" => Some(("arctan", BigOperatorName))
    "sinh" => Some(("sinh", BigOperatorName))
    "cosh" => Some(("cosh", BigOperatorName))
    "tanh" => Some(("tanh", BigOperatorName))
    "log" => Some(("log", BigOperatorName))
    "ln" => Some(("ln", BigOperatorName))
    "exp" => Some(("exp", BigOperatorName))
    "det" => Some(("det", BigOperatorName))
    "dim" => Some(("dim", BigOperatorName))
    "ker" => Some(("ker", BigOperatorName))
    "lim" => Some(("lim", BigLim))
    "limsup" => Some(("lim sup", BigLim))
    "liminf" => Some(("lim inf", BigLim))
    "sup" => Some(("sup", BigLim))
    "inf" => Some(("inf", BigLim))
    "max" => Some(("max", BigLim))
    "min" => Some(("min", BigLim))
    "sum" => Some(("∑", BigSum))
    "prod" => Some(("∏", BigProd))
    "int" => Some(("∫", BigIntegral))
    "oint" => Some(("∮", BigIntegral))
    _ => None
  }
}

///|
fn LatexParser::parse_delimiter(p : LatexParser) -> String {
  p.skip_spaces()
  match p.peek() {
    None => {
      p.error(
        "missing_right_delimiter",
        "missing delimiter after \\left/\\right",
      )
      ""
    }
    Some(c) =>
      if c == '\\' {
        p.pos = p.pos + 1
        let name = p.read_command_name()
        match name {
          "{" => "{"
          "}" => "}"
          "|" => "‖"
          "langle" => "⟨"
          "rangle" => "⟩"
          "lvert" | "vert" | "rvert" => "|"
          "lVert" | "Vert" | "rVert" => "‖"
          "." => ""
          _ => {
            p.error("unknown_delimiter", "unknown delimiter \\" + name)
            ""
          }
        }
      } else {
        p.pos = p.pos + 1
        if c == '.' {
          ""
        } else {
          c.to_string()
        }
      }
  }
}

///|
fn LatexParser::parse_text_group(p : LatexParser) -> String {
  p.skip_spaces()
  match p.peek() {
    Some('{') => {
      p.pos = p.pos + 1
      let sb = StringBuilder()
      let mut nesting = 1
      while p.pos < p.chars.length() && nesting > 0 {
        let c = p.chars[p.pos]
        p.pos = p.pos + 1
        if c == '{' {
          nesting = nesting + 1
          sb.write_char(c)
        } else if c == '}' {
          nesting = nesting - 1
          if nesting > 0 {
            sb.write_char(c)
          }
        } else if c == '\\' && p.pos < p.chars.length() {
          let next = p.chars[p.pos]
          if next == '{' || next == '}' || next == '%' || next == '_' {
            sb.write_char(next)
            p.pos = p.pos + 1
          } else {
            sb.write_char(c)
          }
        } else {
          sb.write_char(c)
        }
      }
      if nesting > 0 {
        p.error("missing_close_brace", "missing '}' for \\text argument")
      }
      sb.to_string()
    }
    _ => {
      p.error("invalid_argument", "\\text requires a braced argument")
      ""
    }
  }
}

///|
fn LatexParser::parse_env_name(p : LatexParser) -> String {
  p.skip_spaces()
  match p.peek() {
    Some('{') => {
      p.pos = p.pos + 1
      let sb = StringBuilder()
      while true {
        match p.peek() {
          Some('}') => {
            p.pos = p.pos + 1
            break
          }
          Some(c) => {
            sb.write_char(c)
            p.pos = p.pos + 1
          }
          None => {
            p.error("missing_close_brace", "missing '}' after environment name")
            break
          }
        }
      }
      sb.to_string()
    }
    _ => {
      p.error("invalid_argument", "environment name must be braced")
      ""
    }
  }
}

///|
fn LatexParser::parse_env_end(p : LatexParser, expected : String) -> Bool {
  let name = p.peek_command_name()
  if name != "end" {
    p.error("missing_environment_end", "expected \\end{" + expected + "}")
    return false
  }
  p.pos = p.pos + 1
  ignore(p.read_command_name())
  let actual = p.parse_env_name()
  if actual != expected {
    p.error(
      "mismatched_environment",
      "expected \\end{" + expected + "} but found \\end{" + actual + "}",
    )
    return false
  }
  true
}

///|
fn LatexParser::parse_environment(p : LatexParser) -> MathExprNode? {
  let env = p.parse_env_name()
  let kind = match env {
    "matrix" => MatrixPlain
    "pmatrix" => MatrixParen
    "bmatrix" => MatrixBracket
    "cases" => MatrixCases
    "aligned" | "align" | "align*" => MatrixAligned
    _ => {
      p.error("unknown_environment", "unsupported environment: " + env)
      return None
    }
  }
  let rows : Array[Array[MathExprNode]] = []
  let mut done = false
  let mut row_count = 0
  while !done {
    row_count = row_count + 1
    if row_count > 512 {
      p.error("too_long", "environment row limit exceeded")
      return None
    }
    p.skip_spaces()
    if p.peek() is Some('\\') && p.peek_command_name() == "end" {
      if !p.parse_env_end(env) {
        return None
      }
      done = true
      break
    }
    let row : Array[MathExprNode] = []
    let mut row_done = false
    let mut col_count = 0
    while !row_done {
      col_count = col_count + 1
      if col_count > 128 {
        p.error("too_long", "environment column limit exceeded")
        return None
      }
      let cell = p.parse_sequence()
      row.push(cell)
      p.skip_spaces()
      match p.peek() {
        Some('&') => p.pos = p.pos + 1
        Some('\\') => {
          let is_row_break = p.at(1) is Some('\\')
          let is_end = p.peek_command_name() == "end"
          if is_row_break {
            p.pos = p.pos + 2
            p.skip_spaces()
            if p.peek() is Some('[') {
              while true {
                match p.peek() {
                  Some(']') => {
                    p.pos = p.pos + 1
                    break
                  }
                  Some(_) => p.pos = p.pos + 1
                  None => break
                }
              }
            }
            row_done = true
          } else if is_end {
            row_done = true
          } else {
            p.error(
              "unknown_command",
              "unsupported command in environment: \\" + p.peek_command_name(),
            )
            return None
          }
        }
        Some('}') => {
          p.error(
            "missing_environment_end",
            "unexpected '}' inside environment " + env,
          )
          return None
        }
        _ => {
          p.error("missing_environment_end", "missing \\end{" + env + "}")
          return None
        }
      }
    }
    rows.push(row)
    if p.peek() is Some('\\') && p.peek_command_name() == "end" {
      if !p.parse_env_end(env) {
        return None
      }
      done = true
    }
  }
  Some(MathMatrix(kind, rows))
}

///|
fn LatexParser::parse_primary_atom_for_script(p : LatexParser) -> MathExprNode? {
  p.skip_spaces()
  match p.peek() {
    None => None
    Some(c) =>
      if c == '^' || c == '_' || c == '}' || c == '&' {
        p.error("invalid_argument", "invalid script argument")
        None
      } else {
        p.parse_primary_without_script()
      }
  }
}

///|
fn LatexParser::parse_primary(p : LatexParser) -> MathExprNode? {
  let base = p.parse_primary_without_script()
  match base {
    None => None
    Some(base_node) => {
      let mut sup : MathExprNode? = None
      let mut sub : MathExprNode? = None
      let mut seen_script = false
      while true {
        p.skip_spaces()
        match p.peek() {
          Some('^') => {
            p.pos = p.pos + 1
            if sup is Some(_) {
              p.error("double_superscript", "duplicate superscript")
              return None
            }
            p.skip_spaces()
            let arg = if p.peek() is Some('{') {
              p.parse_group()
            } else {
              p.parse_primary_atom_for_script()
            }
            match arg {
              None => {
                if p.diags.length() == 0 {
                  p.error("invalid_argument", "missing superscript argument")
                }
                return None
              }
              Some(a) => {
                sup = Some(a)
                seen_script = true
              }
            }
          }
          Some('_') => {
            p.pos = p.pos + 1
            if sub is Some(_) {
              p.error("double_subscript", "duplicate subscript")
              return None
            }
            p.skip_spaces()
            let arg = if p.peek() is Some('{') {
              p.parse_group()
            } else {
              p.parse_primary_atom_for_script()
            }
            match arg {
              None => {
                if p.diags.length() == 0 {
                  p.error("invalid_argument", "missing subscript argument")
                }
                return None
              }
              Some(a) => {
                sub = Some(a)
                seen_script = true
              }
            }
          }
          Some('\'') => {
            p.pos = p.pos + 1
            let prime = MathAtom("′", AtomOrd, MathRoman)
            let existing = match sup {
              None => prime
              Some(prev) => MathRow([prev, prime])
            }
            sup = Some(existing)
            seen_script = true
          }
          _ => break
        }
      }
      if seen_script {
        Some(MathScripts(base_node, sup, sub))
      } else {
        Some(base_node)
      }
    }
  }
}

///|
fn LatexParser::parse_primary_without_script(p : LatexParser) -> MathExprNode? {
  p.skip_spaces()
  match p.peek() {
    None => None
    Some(c) =>
      if c == '{' {
        p.parse_group()
      } else if c == '}' {
        p.error("unexpected_close_brace", "unexpected '}'")
        None
      } else if c == '^' || c == '_' {
        p.error("missing_script_base", "script without a base")
        None
      } else if c == '\\' {
        p.parse_command()
      } else if math_char_is_digit(c) {
        let sb = StringBuilder()
        let mut dots = 0
        while true {
          match p.peek() {
            Some(ch) =>
              if math_char_is_digit(ch) {
                sb.write_char(ch)
                p.pos = p.pos + 1
              } else if ch == '.' && dots == 0 {
                sb.write_char(ch)
                dots = dots + 1
                p.pos = p.pos + 1
              } else {
                break
              }
            None => break
          }
        }
        Some(MathAtom(sb.to_string(), AtomOrd, MathRoman))
      } else if math_char_is_letter(c) {
        let sb = StringBuilder()
        while true {
          match p.peek() {
            Some(ch) =>
              if math_char_is_letter(ch) {
                sb.write_char(ch)
                p.pos = p.pos + 1
              } else {
                break
              }
            None => break
          }
        }
        Some(MathAtom(sb.to_string(), AtomOrd, MathItalic))
      } else {
        p.pos = p.pos + 1
        parse_symbol_char(c)
      }
  }
}

///|
fn parse_symbol_char(c : Char) -> MathExprNode? {
  match c {
    '+' | '-' | '*' => Some(MathAtom(c.to_string(), AtomBin, MathRoman))
    '=' | '<' | '>' => Some(MathAtom(c.to_string(), AtomRel, MathRoman))
    '(' | '[' => Some(MathAtom(c.to_string(), AtomOpen, MathRoman))
    ')' | ']' => Some(MathAtom(c.to_string(), AtomClose, MathRoman))
    ',' | ';' => Some(MathAtom(c.to_string(), AtomPunct, MathRoman))
    ':' => Some(MathAtom(":", AtomRel, MathRoman))
    '/' => Some(MathAtom("/", AtomOrd, MathRoman))
    '|' => Some(MathAtom("|", AtomOrd, MathRoman))
    '.' => Some(MathAtom(".", AtomOrd, MathRoman))
    _ => Some(MathAtom(c.to_string(), AtomOrd, MathRoman))
  }
}

///|
fn LatexParser::parse_command(p : LatexParser) -> MathExprNode? {
  p.pos = p.pos + 1
  p.command_count = p.command_count + 1
  if p.command_count > MATH_MAX_COMMANDS {
    p.error(
      "too_long",
      "formula command count exceeds limit \{MATH_MAX_COMMANDS}",
    )
    return None
  }
  let name = p.read_command_name()
  match name {
    "frac" | "dfrac" | "tfrac" => {
      let num = p.parse_required_arg("incomplete_fraction", "\\" + name)
      if num is None {
        return None
      }
      let den = p.parse_required_arg("incomplete_fraction", "\\" + name)
      match (num, den) {
        (Some(n), Some(d)) => Some(MathFrac(n, d))
        _ => None
      }
    }
    "sqrt" => {
      p.skip_spaces()
      let mut index : MathExprNode? = None
      if p.peek() is Some('[') {
        p.pos = p.pos + 1
        p.stop_bracket = true
        let inner = p.parse_sequence()
        p.stop_bracket = false
        p.skip_spaces()
        if p.peek() is Some(']') {
          p.pos = p.pos + 1
          index = Some(inner)
        } else {
          p.error("missing_close_bracket", "missing ']' for \\sqrt index")
          return None
        }
      }
      let arg = p.parse_required_arg("invalid_argument", "\\sqrt")
      match arg {
        None => None
        Some(a) => Some(MathSqrt(a, index))
      }
    }
    "left" => {
      let open_delim = p.parse_delimiter()
      let inner = p.parse_sequence()
      p.skip_spaces()
      let mut closed = false
      let mut close_delim = ""
      if p.peek() is Some('\\') && p.peek_command_name() == "right" {
        p.pos = p.pos + 1
        ignore(p.read_command_name())
        close_delim = p.parse_delimiter()
        closed = true
      }
      if !closed {
        p.error("missing_right_delimiter", "missing \\right for \\left")
        return None
      }
      Some(MathLeftRight(open_delim, close_delim, inner))
    }
    "right" => {
      p.error("unexpected_right", "\\right without matching \\left")
      None
    }
    "begin" => p.parse_environment()
    "end" => {
      p.error("unexpected_end", "\\end without matching \\begin")
      None
    }
    "mathbf" => {
      match p.parse_required_arg("invalid_argument", "\\mathbf") {
        None => None
        Some(a) => Some(MathStyle(MathBold, a))
      }
    }
    "mathrm" => {
      match p.parse_required_arg("invalid_argument", "\\mathrm") {
        None => None
        Some(a) => Some(MathStyle(MathRoman, a))
      }
    }
    "mathit" => {
      match p.parse_required_arg("invalid_argument", "\\mathit") {
        None => None
        Some(a) => Some(MathStyle(MathItalic, a))
      }
    }
    "mathsf" | "mathcal" | "mathbb" => {
      match p.parse_required_arg("invalid_argument", "\\" + name) {
        None => None
        Some(a) => Some(MathStyle(MathRoman, a))
      }
    }
    "operatorname" => {
      let text = p.parse_text_group()
      Some(MathBigOp(text, BigOperatorName, 1.0))
    }
    "text" => {
      let text = p.parse_text_group()
      Some(MathText(text))
    }
    "bar" | "overline" | "underline" | "hat" | "tilde" | "vec" | "dot" | "ddot" => {
      let arg = p.parse_required_arg("invalid_argument", "\\" + name)
      match arg {
        None => None
        Some(a) => Some(MathAccent(name, a))
      }
    }
    "," | ":" | ">" => Some(MathSpace(0.1667))
    ";" => Some(MathSpace(0.2778))
    "!" => Some(MathSpace(-0.1667))
    " " => Some(MathSpace(0.3333))
    "quad" => Some(MathSpace(1.0))
    "qquad" => Some(MathSpace(2.0))
    "\\" => {
      p.error("unexpected_row_break", "\\\\ outside an environment")
      None
    }
    "{" => Some(MathAtom("{", AtomOpen, MathRoman))
    "}" => Some(MathAtom("}", AtomClose, MathRoman))
    "%" => Some(MathAtom("%", AtomOrd, MathRoman))
    "&" => Some(MathAtom("&", AtomOrd, MathRoman))
    "_" => Some(MathAtom("_", AtomOrd, MathRoman))
    "#" => Some(MathAtom("#", AtomOrd, MathRoman))
    "$" => Some(MathAtom("$", AtomOrd, MathRoman))
    _ =>
      match latex_greek(name) {
        Some(ch) =>
          if name == "Gamma" || name == "Delta" || name == "Theta" ||
            name == "Lambda" || name == "Xi" || name == "Pi" ||
            name == "Sigma" || name == "Upsilon" || name == "Phi" ||
            name == "Psi" || name == "Omega" {
            Some(MathAtom(ch, AtomOrd, MathRoman))
          } else {
            Some(MathAtom(ch, AtomOrd, MathItalic))
          }
        None =>
          match latex_symbol(name) {
            Some((ch, cls, style)) => Some(MathAtom(ch, cls, style))
            None =>
              match latex_operator_name(name) {
                Some((text, kind)) => Some(MathBigOp(text, kind, 1.0))
                None => {
                  p.error("unknown_command", "unknown LaTeX command: \\" + name)
                  None
                }
              }
          }
      }
  }
}

///|
pub fn math_diagnostics_to_string(diags : Array[MathDiagnostic]) -> String {
  let sb = StringBuilder()
  for i, d in diags {
    if i > 0 {
      sb.write_string("; ")
    }
    sb.write_string(d.to_string())
  }
  sb.to_string()
}

///|
/// Parse LaTeX math source into the engine-neutral expression tree.
pub fn math_parse_latex(
  source : String,
  max_depth : Int32,
  max_length : Int32,
) -> Result[MathExpression, Array[MathDiagnostic]] {
  if source.length() > max_length {
    return Err([
      {
        code: "too_long",
        message: "formula source length \{source.length()} exceeds limit \{max_length}",
        offset: 0,
      },
    ])
  }
  let chars : Array[Char] = []
  for c in source {
    chars.push(c)
  }
  let parser : LatexParser = {
    chars,
    source,
    pos: 0,
    depth: 0,
    max_depth: max_depth.max(1),
    diags: [],
    command_count: 0,
    stop_bracket: false,
  }
  let root = parser.parse_sequence()
  parser.skip_spaces()
  let mut failed = parser.diags.length() > 0
  if !failed {
    match parser.peek() {
      Some('}') => {
        parser.error("missing_open_brace", "unmatched '}'")
        failed = true
      }
      Some('&') => {
        parser.error("unexpected_alignment", "'&' outside an environment")
        failed = true
      }
      Some(_) => {
        parser.error("unexpected_token", "unexpected token remaining")
        failed = true
      }
      None => ()
    }
  }
  if failed {
    return Err(parser.diags)
  }
  match root {
    MathRow(items) =>
      if items.length() == 0 {
        return Err([
          { code: "empty_formula", message: "formula is empty", offset: 0 },
        ])
      }
    MathEmpty =>
      return Err([
        { code: "empty_formula", message: "formula is empty", offset: 0 },
      ])
    _ => ()
  }
  Ok({ root, source: math_trim(source) })
}
