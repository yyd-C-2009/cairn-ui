// R5 phase 2 report helper tests: text escaping/refs, comment splitting,
// parenthesis conversion and unsupported object identifiers.

///|
test "report text escaping resolves refs and escapes LaTeX specials" {
  let refs : Map[String, String] = Map([])
  refs["fit"] = "fig:c_fit"
  let out = r5_latex_render_text(
    "50% 浓度 & a_b {x} $1 #tag ~x^y \\path 见 ref[\"fit\"] 与 ref[\"none\"]", refs,
  )
  if !out.contains("50\\%") || !out.contains("\\&") ||
    !out.contains("a\\_b") || !out.contains("\\{x\\}") ||
    !out.contains("\\$1") || !out.contains("\\#tag") ||
    !out.contains("\\textasciitilde{}") ||
    !out.contains("\\textasciicircum{}") ||
    !out.contains("\\textbackslash{}") {
    fail("text escaping incomplete: " + out)
  }
  if !out.contains("\\protect\\ref{fig:c_fit}") {
    fail("known ref was not resolved: " + out)
  }
  if !out.contains("ref[\"none\"]") {
    fail("unknown ref should remain text: " + out)
  }
  if out.contains("50% 浓度") || out.contains(" #tag") {
    fail("raw percent/hash leaked as LaTeX comment: " + out)
  }
}

///|
test "report comment split ignores hash inside double quoted strings" {
  let (code, comment, has) = r5_latex_split_comment(
    "s = \"a#b \\\" #still\" # 当浓度达到 50% 时进行测量",
  )
  if !has {
    fail("comment not detected")
  }
  if !code.contains("\"a#b") || comment != "当浓度达到 50% 时进行测量" {
    fail("comment split wrong: code=" + code + " comment=" + comment)
  }
  let (code2, comment2, has2) = r5_latex_split_comment("s = \"# not a comment\"")
  if has2 || comment2 != "" || !code2.contains("# not a comment") {
    fail("hash inside string misdetected as comment")
  }
}

///|
test "report paren conversion handles nesting and protects text groups" {
  let a = r5_latex_convert_parens("a = (1 + 2) \\cdot (3 + (4 - 1))")
  if !a.contains("\\left(1 + 2\\right)") ||
    !a.contains("\\left(3 + \\left(4 - 1\\right)\\right)") {
    fail("nested paren conversion wrong: " + a)
  }
  let b = r5_latex_convert_parens("s = \\text{a(b)} + (x)")
  if !b.contains("\\text{a(b)}") || !b.contains("\\left(x\\right)") {
    fail("text group parens should stay intact: " + b)
  }
  let c = r5_latex_convert_parens("x = (a + (b)")
  if c.contains("\\left(a") || !c.contains("\\left(b\\right)") {
    fail("unmatched outer paren should not convert: " + c)
  }
  let d = r5_latex_convert_parens("\\sin(\\cos(x))")
  if !d.contains("\\left(") || !d.contains("\\right)") {
    fail("function call parens not converted: " + d)
  }
}

///|
test "report variable name extraction for list and dict TODO comments" {
  if r5_report_extract_var_name("d = {\"mass\": 1}") != "d" {
    fail("dict variable extraction failed")
  }
  if r5_report_extract_var_name("table[\n i in 1..3\n]") != "" {
    fail("table keyword should not be used as variable")
  }
  if r5_report_extract_var_name("my_list = {1,2}") != "my_list" {
    fail("snake_case variable extraction failed")
  }
}
