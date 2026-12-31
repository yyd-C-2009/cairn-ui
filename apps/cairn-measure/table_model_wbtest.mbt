// R5 phase 2 table model tests: Web-parity formatting, tableUI normalization,
// four cell states, hidden columns, kernel table_latex request/export.

///|
fn r5_table_test_doc() -> DocModel {
  r5_test_doc_from_cells([
    ("c1", "x = {1, 2, 3}"),
    ("c2", "t = table[\n  i in 1..3\n  x[i]\n  i^2\n]"),
  ])
}

///|
test "table formatting mirrors Web table-view rules" {
  if r5_table_format_real(1234.5678, "fixed:2", 2, "auto") != "1234.57" {
    fail("fixed:2 formatting mismatch: " + r5_table_format_real(1234.5678, "fixed:2", 2, "auto"))
  }
  if r5_table_format_real(0.0012345, "sig:3", 2, "auto") != "0.00123" {
    fail("sig:3 formatting mismatch: " + r5_table_format_real(0.0012345, "sig:3", 2, "auto"))
  }
  let sci = r5_table_format_real(123456789.0, "sci", 2, "auto")
  if !sci.contains("×10^8") || !sci.contains("1.23457") {
    fail("sci formatting mismatch: " + sci)
  }
  let plain = r5_table_format_real(2.5, "auto", 2, "auto")
  if plain != "2.5" {
    fail("plain real formatting mismatch: " + plain)
  }
  let m = r5_table_format_measure(1.234, 0.02, "m", "auto", 2, "auto")
  if m != "(1.234 ± 0.020) m" {
    fail("measure auto formatting mismatch: " + m)
  }
  let mf = r5_table_format_measure(1.234, 0.02, "m", "fixed:1", 2, "auto")
  if mf != "(1.2 ± 0.0) m" {
    fail("measure fixed formatting mismatch: " + mf)
  }
  let ms = r5_table_format_measure(12345678.0, 12000.0, "m", "auto", 2, "auto")
  if !ms.contains("×10^7") || !ms.contains("m") {
    fail("measure sci formatting mismatch: " + ms)
  }
  // Non-finite and missing values never leak numeric garbage.
  if r5_table_format_real(0.0 / 0.0, "auto", 2, "auto") != "—" {
    fail("NaN should render as missing dash")
  }
}

///|
test "table parse covers states tableUI hidden title format and long text" {
  let raw_str = "{\"kind\":\"table\",\"domain\":\"i\",\"rowCount\":3,\"rowKeys\":[\"1\",\"2\",\"3\"],\"columns\":[" +
    "{\"key\":\"i\",\"name\":\"i\",\"hidden\":false,\"cells\":[{\"state\":\"valid\",\"value\":{\"kind\":\"int\",\"value\":\"1\"}},{\"state\":\"valid\",\"value\":{\"kind\":\"int\",\"value\":\"2\"}},{\"state\":\"valid\",\"value\":{\"kind\":\"int\",\"value\":\"3\"}}]}," +
    "{\"key\":\"c1\",\"name\":\"x\",\"unit\":\"m\",\"title\":\"\",\"format\":\"auto\",\"hidden\":false,\"cells\":[" +
    "{\"state\":\"valid\",\"value\":{\"kind\":\"measure\",\"value\":1.234,\"uncertainty\":0.02,\"unit\":\"m\"}}," +
    "{\"state\":\"missing\",\"reason\":\"缺测\"}," +
    "{\"state\":\"unselected\",\"value\":{\"kind\":\"real\",\"value\":2.5},\"reason\":\"约束\"}]}," +
    "{\"key\":\"c2\",\"name\":\"flag\",\"hidden\":false,\"cells\":[" +
    "{\"state\":\"valid\",\"value\":{\"kind\":\"bool\",\"value\":true}}," +
    "{\"state\":\"valid\",\"value\":{\"kind\":\"string\",\"value\":\"这是一段很长的文本用来检查列宽和文本显示\"}}," +
    "{\"state\":\"valid\",\"value\":{\"kind\":\"real\",\"value\":100000000}}]}," +
    "{\"key\":\"c3\",\"name\":\"hidden_col\",\"hidden\":true,\"cells\":[]}" +
    "]}"
  let raw = @json.parse(raw_str) catch { _ => fail("raw fixture parse failed") }
  let ui = TableUI::make()
  let c0 = TableColumnUI::make()
  c0.hidden = true
  ui.columns.set("i", c0)
  let c1 = TableColumnUI::make()
  c1.title = "长度"
  c1.format = "fixed:2"
  ui.columns.set("c1", c1)
  let disp = r5_table_view_parse("c2", raw, ui, 2, "auto")
  if disp.row_count != 3 || disp.row_keys.length() != 3 {
    fail("row count/keys mismatch")
  }
  if disp.total_column_count != 4 || disp.hidden_column_count != 2 ||
    disp.columns.length() != 2 {
    fail(
      "column visibility mismatch: total=" +
      disp.total_column_count.to_string() +
      " hidden=" +
      disp.hidden_column_count.to_string() +
      " visible=" +
      disp.columns.length().to_string(),
    )
  }
  if disp.header_text(0) != "长度 (m)" {
    fail("header text mismatch: " + disp.header_text(0))
  }
  if disp.columns[0].cells[0].text != "(1.23 ± 0.02) m" {
    fail("valid measure cell mismatch: " + disp.columns[0].cells[0].text)
  }
  if disp.columns[0].cells[1].text != "—" ||
    disp.columns[0].cells[1].state != "missing" {
    fail("missing cell mismatch: " + disp.columns[0].cells[1].text)
  }
  if !disp.columns[0].cells[2].text.contains("⊘") ||
    disp.columns[0].cells[2].state != "unselected" {
    fail("unselected cell mismatch: " + disp.columns[0].cells[2].text)
  }
  if disp.columns[1].cells[0].text != "true" {
    fail("bool cell mismatch: " + disp.columns[1].cells[0].text)
  }
  if !disp.columns[1].cells[1].text.contains("很长的文本") {
    fail("long string cell mismatch: " + disp.columns[1].cells[1].text)
  }
  if !disp.columns[1].cells[2].text.contains("×10^8") {
    fail("sci auto cell mismatch: " + disp.columns[1].cells[2].text)
  }
  // Malformed / empty payloads degrade to empty displays without crashing.
  let empty_raw = @json.parse("{\"kind\":\"table\",\"columns\":[]}") catch {
    _ => fail("empty raw parse failed")
  }
  let empty = r5_table_view_parse("e", empty_raw, TableUI::make(), 2, "auto")
  if empty.row_count != 0 || empty.columns.length() != 0 {
    fail("empty table did not degrade")
  }
  let bad = @json.parse("\"oops\"") catch { _ => fail("bad raw parse failed") }
  let bad_disp = r5_table_view_parse("b", bad, TableUI::make(), 2, "auto")
  if bad_disp.columns.length() != 0 || bad_disp.row_count != 0 {
    fail("non-object table payload did not degrade")
  }
}

///|
test "tableUI settings parse round-trip and preserve other settings" {
  let doc = r5_table_test_doc()
  doc.set_setting("uncertaintyDigits", @json.Json::number(3.0))
  let ui = TableUI::make()
  ui.title = "汇总"
  let cu = TableColumnUI::make()
  cu.hidden = true
  cu.title = "序列"
  cu.format = "sig:4"
  cu.align = "center"
  ui.columns.set("i", cu)
  doc.set_table_ui("c2", ui)
  let back = doc.table_ui_for("c2")
  if back.title != "汇总" {
    fail("tableUI title not persisted: " + back.title)
  }
  let bc = back.column("i")
  if !bc.hidden || bc.title != "序列" || bc.format != "sig:4" ||
    bc.align != "center" {
    fail("tableUI column not persisted")
  }
  let (digits, _) = doc.display_options()
  if digits != 3 {
    fail("other display settings were not preserved")
  }
  // Invalid shapes normalize to empty without breaking settings.
  let junk = r5_table_ui_parse(Some(@json.Json::string("junk")))
  if junk.title != "" || !junk.columns.is_empty() {
    fail("malformed tableUI did not normalize")
  }
}

///|
test "kernel table result parses and exports through table_latex" {
  let doc = r5_table_test_doc()
  let model = AppModel::new(AppSettings::default())
  model.load_document(doc, "")
  match model.run_sync(0L) {
    Ok(_) => ()
    Err(e) => fail("kernel table run failed: " + e)
  }
  let rt = match model.cells.get("c2") {
    Some(r) => r
    None => fail("missing c2 runtime")
  }
  if rt.result_kind != "table" {
    fail("c2 result kind not table: " + rt.result_kind)
  }
  let raw = match rt.raw_result {
    Some(r) => r
    None => fail("c2 raw table result missing")
  }
  let disp = r5_table_view_for(doc, "c2", raw)
  if disp.row_count != 3 || disp.columns.length() != 3 {
    fail("kernel table display size mismatch")
  }
  if disp.columns[2].cells[2].text != "9" {
    fail("kernel table cell mismatch: " + disp.columns[2].cells[2].text)
  }
  // Table title/hidden/format options flow into kernel table_latex.
  let ui = TableUI::make()
  let iu = TableColumnUI::make()
  iu.hidden = true
  ui.columns.set("i", iu)
  let xcol = TableColumnUI::make()
  xcol.title = "数值 x"
  ui.columns.set("c1", xcol)
  let sq = TableColumnUI::make()
  sq.format = "fixed:2"
  ui.columns.set("c2", sq)
  doc.set_table_ui("c2", ui)
  let latex = match r5_table_latex_for(doc, "c2", raw) {
    Ok(l) => l
    Err(e) => fail("table_latex failed: " + e)
  }
  if !latex.contains("\\begin{tabular}") || !latex.contains("\\end{tabular}") ||
    !latex.contains("数值 x") || !latex.contains("{rr}") {
    fail("unexpected table_latex output: " + latex)
  }
  if latex.contains("\\textbf{i}") {
    fail("hidden column i leaked into table_latex: " + latex)
  }
  // All columns hidden yields the kernel's explicit comment-only output.
  let all_ui = TableUI::make()
  for key in ["i", "c1", "c2"] {
    let cu = TableColumnUI::make()
    cu.hidden = true
    all_ui.columns.set(key, cu)
  }
  doc.set_table_ui("c2", all_ui)
  let hidden_latex = match r5_table_latex_for(doc, "c2", raw) {
    Ok(l) => l
    Err(e) => fail("all-hidden table_latex failed: " + e)
  }
  if !hidden_latex.contains("所有列均已隐藏") {
    fail("all-hidden table_latex missing comment: " + hidden_latex)
  }
  // Response parser surfaces kernel errors clearly.
  match r5_table_latex_response_parse("{\"ok\":false,\"errors\":[{\"message\":\"bad table\"}]}") {
    Ok(_) => fail("error response should not parse as success")
    Err(e) =>
      if !e.contains("bad table") {
        fail("error message lost: " + e)
      }
  }
}
