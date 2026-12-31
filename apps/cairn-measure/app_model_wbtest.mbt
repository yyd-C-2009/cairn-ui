// R5 model/unit tests: kernel adapter, document preservation, import,
// catalog/completion degradation, settings, diagnostics, undo/redo, fit and
// chart models.

///|
fn r5_test_read_first(paths : Array[String]) -> Result[String, String] {
  for p in paths {
    match @runtime.r4_read_document_file(p) {
      Ok(f) => return Ok(f.text)
      Err(_) => ()
    }
  }
  Err("none of candidate files found")
}

///|
fn r5_test_cmeasure_fixture(name : String) -> String {
  let paths = [
    "../../../../cairn-measure/examples/" + name,
    "cairn-measure/examples/" + name,
  ]
  match r5_test_read_first(paths) {
    Ok(t) => t
    Err(_) => ""
  }
}

///|
fn r5_test_cairn_fixture(rel : String) -> String {
  let paths = ["../../" + rel, "cairn-ui/" + rel, rel]
  match r5_test_read_first(paths) {
    Ok(t) => t
    Err(_) => ""
  }
}

///|
fn r5_test_doc_from_cells(cells : Array[(String, String)]) -> DocModel {
  let arr : Array[@json.Json] = []
  for pair in cells {
    let m : Map[String, @json.Json] = Map([])
    m["id"] = @json.Json::string(pair.0)
    m["source"] = @json.Json::string(pair.1)
    arr.push(@json.Json::object(m))
  }
  let top : Map[String, @json.Json] = Map([])
  top["schema"] = @json.Json::number(1.0)
  top["language"] = @json.Json::string("0.1")
  top["id"] = @json.Json::string("test-doc")
  top["title"] = @json.Json::string("test")
  top["cells"] = @json.Json::array(arr)
  match DocModel::parse(@json.Json::object(top).stringify(), "") {
    Ok(d) => d
    Err(_) => DocModel::new_document()
  }
}

///|
test "kernel adapter sphere density uses real shared protocol" {
  let doc = r5_test_doc_from_cells([
    ("c1", "m = 81 +/- 0.3 g"),
    ("c2", "r = 2 +/- 0.01 cm"),
    ("c3", "rho[m,r] := 3*m/(4*pi*r^3)"),
    ("c4", "rho[m,r]"),
  ])
  let model = AppModel::new(AppSettings::default())
  model.load_document(doc, "")
  match model.run_sync(0L) {
    Ok(_) => ()
    Err(e) => fail("kernel run failed: " + e)
  }
  let rt = match model.cells.get("c4") {
    Some(r) => r
    None => fail("missing c4 runtime")
  }
  if rt.status != CELL_STATUS_OK {
    fail("c4 status not ok: " + rt.status + " " + rt.result_hint())
  }
  if !rt.result_text.contains("2.417") || !rt.result_text.contains("±") ||
    !rt.result_text.contains("0.037") || !rt.result_text.contains("g/cm") {
    fail("unexpected density result: " + rt.result_text)
  }
  if model.has_blocking_error() {
    fail("unexpected blocking error")
  }
  // Request/response document id, version and generation guards.
  let req_doc = r5_test_doc_from_cells([
    ("c1", "m = 81 +/- 0.3 g"),
    ("c2", "r = 2 +/- 0.01 cm"),
    ("c3", "rho[m,r] := 3*m/(4*pi*r^3)"),
    ("c4", "rho[m,r]"),
  ])
  let outcome = match run_kernel_direct(req_doc) {
    Ok(o) => o
    Err(e) => fail("direct kernel failed: " + e)
  }
  let wrong_doc = match
    parse_kernel_response(outcome.raw_text, 2, "auto", "other-doc", outcome.request_version) {
    Ok(o) => o
    Err(e) => fail("parse response failed: " + e)
  }
  let msg = model.apply_kernel_outcome(wrong_doc, model.request_generation)
  if !msg.contains("旧文档") {
    fail("wrong document id was not rejected: " + msg)
  }
  let wrong_version = match
    parse_kernel_response(
      outcome.raw_text, 2, "auto", outcome.request_doc_id, outcome.request_version + 99L,
    ) {
    Ok(o) => o
    Err(_) => fail("parse response failed")
  }
  let msg2 = model.apply_kernel_outcome(wrong_version, model.request_generation)
  if !msg2.contains("过期") {
    fail("stale document version was not rejected: " + msg2)
  }
  let msg3 = model.apply_kernel_outcome(outcome, model.request_generation - 1L)
  if !msg3.contains("过期") {
    fail("stale generation was not rejected: " + msg3)
  }
  // Unknown cell ids in a response are ignored, never applied to other cells.
  let resp_with_ghost = outcome.raw_text.replace_all(
    old="\"results\":[",
    new="\"results\":[{\"id\":\"ghost\",\"kind\":\"int\",\"value\":\"9\"},",
  )
  let ghost = match
    parse_kernel_response(resp_with_ghost, 2, "auto", outcome.request_doc_id, outcome.request_version) {
    Ok(o) => o
    Err(e) => fail("parse ghost response failed: " + e)
  }
  let msg4 = model.apply_kernel_outcome(ghost, model.request_generation)
  if !msg4.contains("忽略") {
    fail("unknown cell id was not reported/ignored: " + msg4)
  }
}

///|
test "document model preserves unknown fields settings datasets and supports block edits" {
  let text =
    "{\"schema\":1,\"language\":\"0.1\",\"id\":\"doc-x\",\"title\":\"保留测试\",\"revision\":3,\"x-unknown\":{\"nested\":true},\"settings\":{\"uncertaintyDigits\":3,\"notation\":\"sci\",\"datasets\":{\"sample\":{\"format\":\"csv\",\"text\":\"a,b\\n1,2\\n\"}}},\"labels\":[{\"id\":\"l1\",\"name\":\"fit\",\"target\":{\"cellId\":\"c1\",\"kind\":\"chart\"},\"origin\":\"editor\"}],\"captions\":{\"c1\":\"描述\"},\"refBindings\":{\"src:c1\":[{\"name\":\"fit\",\"labelId\":\"l1\"}]},\"view\":{\"cell\":null,\"cursor\":0,\"scroll\":0},\"cells\":[{\"id\":\"c1\",\"source\":\"x=1\",\"display\":{\"unit\":\"m\"},\"x-meta\":\"keep\"},{\"id\":\"c2\",\"source\":\"# note\",\"kind\":\"text\"},{\"id\":\"c3\",\"source\":\"\\\\frac{a}{b}\",\"kind\":\"formula\"}]}"
  let doc = match DocModel::parse(text, "x.cmeasure") {
    Ok(d) => d
    Err(e) => fail("parse fixture: " + e)
  }
  if doc.cells.length() != 3 {
    fail("cell count mismatch")
  }
  if doc.cells[1].kind != TextBlock || doc.cells[2].kind != FormulaBlock {
    fail("text/formula block kinds not preserved")
  }
  let serialized = doc.serialize()
  if !serialized.contains("x-unknown") || !serialized.contains("x-meta") ||
    !serialized.contains("\"datasets\"") || !serialized.contains("refBindings") ||
    !serialized.contains("\"captions\"") || !serialized.contains("\"unit\":\"m\"") {
    fail("serialized document lost unknown/preserved fields")
  }
  let doc2 = match DocModel::parse(serialized, "x.cmeasure") {
    Ok(d) => d
    Err(e) => fail("reparse serialized: " + e)
  }
  if doc2.serialize() != serialized {
    fail("document round-trip is not stable")
  }
  // Structural edits and undo/redo.
  let model = AppModel::new(AppSettings::default())
  model.load_document(doc, "x.cmeasure")
  let added = model.add_block("c1", TextBlock, "hello")
  if model.doc.cells.length() != 4 {
    fail("add block failed")
  }
  if !model.move_block(added, -1) {
    fail("move block failed")
  }
  let dup = model.duplicate_block(added)
  if !dup || model.doc.cells.length() != 5 {
    fail("duplicate block failed")
  }
  if !model.undo() || model.doc.cells.length() != 4 {
    fail("undo duplicate failed")
  }
  if !model.redo() || model.doc.cells.length() != 5 {
    fail("redo duplicate failed")
  }
  model.toggle_collapsed(added)
  if !model.doc.find_cell(added).unwrap().collapsed {
    fail("collapse toggle failed")
  }
  // Saving records version and later edits remain dirty.
  let version_at_save = model.doc.version
  model.doc.mark_saved("copy.cmeasure", version_at_save)
  if model.doc.is_dirty() {
    fail("document dirty immediately after save")
  }
  ignore(model.doc.set_source("c1", "x=2"))
  if !model.doc.is_dirty() {
    fail("edit during/after save did not keep document dirty")
  }
}

///|
test "import preview BOM delimiter quotes newline units missing and invalid location" {
  let text = "\u{FEFF}time [s]\tsignal\tnote\n1\t2.5\t\"a, b\"\n2\tNA\t\"line1\nline2\"\n3\tbad\tok\n"
  if import_detect_delimiter(text) != "\t" {
    fail("tab delimiter detection failed")
  }
  let pv = import_build_preview(text, "\t", true)
  if pv.header_names[0] != "time" || pv.header_units[0] != "s" {
    fail("unit header parse failed")
  }
  if pv.rows.length() != 3 {
    fail("quoted newline should stay within one record")
  }
  if pv.rows[1][2] != "line1\nline2" {
    fail("quoted embedded newline not preserved: " + pv.rows[1][2])
  }
  if pv.rows[0][2] != "a, b" {
    fail("quoted comma not preserved")
  }
  if pv.missing_counts[1] != 1 {
    fail("missing token NA not counted")
  }
  if import_invalid_cell_location(pv, 1, 2) is None {
    fail("invalid numeric cell was not located")
  }
  if import_invalid_cell_location(pv, 2, 0) is Some(_) {
    fail("text column wrongly flagged numeric")
  }
  let req = build_import_preview_request(text, "\t")
  let resp = kernel_request(req)
  let parsed = @json.parse(resp) catch { _ => fail("kernel preview response invalid JSON") }
  let ok = match parsed {
    @json.Json::Object(m) => json_bool_or(m, "ok", false)
    _ => false
  }
  if !ok {
    fail("kernel import_preview rejected valid CSV/TSV: " + resp[:300].to_string())
  }
  let spec = build_dataset_spec(pv, "sample", [], text)
  match spec {
    @json.Json::Object(sm) => {
      if json_str_or(sm, "format", "") != "tsv" {
        fail("dataset format not persisted")
      }
      if json_str_or(sm, "text", "") != text {
        fail("dataset text not persisted")
      }
    }
    _ => fail("dataset spec is not object")
  }
}

///|
test "catalog loads external metadata and degrades on malformed or missing catalog" {
  let real = r5_test_cairn_fixture("cairn-measure/src/web/config/language-catalog.json")
  // Also support reading from the sibling repo path used by the app runtime.
  let real_text = if real != "" {
    real
  } else {
    match r5_test_read_first(["../../../../cairn-measure/src/web/config/language-catalog.json"]) {
      Ok(t) => t
      Err(_) => ""
    }
  }
  if real_text == "" {
    fail("external language catalog not found")
  }
  let cat = Catalog::parse(real_text)
  if !cat.ok || cat.item_count() < 50 {
    fail("real catalog failed validation: " + cat.diagnostics_line())
  }
  let cov = cat.search("cov")
  if cov.is_empty() {
    fail("catalog search for cov returned nothing")
  }
  let units = cat.find_unit_names()
  if units.is_empty() {
    fail("catalog has no unit entries")
  }
  let bad = Catalog::parse("{not json")
  if bad.ok || bad.diagnostics.is_empty() {
    fail("malformed catalog did not degrade with diagnostic")
  }
  let cells = r5_test_doc_from_cells([
    ("c1", "myVar = 3"),
    ("f1", "myFunc[x] := x^2"),
  ])
  let source = "co"
  let comp = completion_candidates(cat, cells.cells, source, 2, [])
  let mut has_corr = false
  for c in comp {
    if c.name == "corr" || c.name == "cov" {
      has_corr = true
    }
  }
  if !has_corr {
    fail("completion did not include corr/cov for prefix co")
  }
  let comp_user = completion_candidates(bad, cells.cells, "myV", 3, [])
  if comp_user.is_empty() || comp_user[0].name != "myVar" {
    fail("user symbols completion failed with degraded catalog")
  }
  let (prefix, start, mode) = completion_prefix_at("2 m", 3)
  if prefix != "m" || start != 2 || mode != "unit" {
    fail("unit completion context wrong")
  }
  let comp_unit = completion_candidates(cat, cells.cells, "2 m", 3, [])
  let mut has_metre = false
  for c in comp_unit {
    if c.kind == "unit" && c.name == "m" {
      has_metre = true
    }
  }
  if !has_metre {
    fail("unit completion did not include m")
  }
  let (rp, rs, rm) = completion_prefix_at("ref[\"fi", 7)
  if rp != "fi" || rm != "ref" || rs != 5 {
    fail("ref completion context wrong")
  }
  // Formula user symbol is collected.
  let syms = collect_user_symbols(cells.cells)
  let mut has_func = false
  for s in syms {
    if s.0 == "myFunc" && s.1 == "formula" {
      has_func = true
    }
  }
  if !has_func {
    fail("user formula symbol not collected")
  }
}

///|
test "settings parse defaults corrupt values and roundtrip recent files" {
  let d = AppSettings::parse("not-json")
  if d.editor_font_size != 15.0 || d.dark || d.sidebar_visible != true {
    fail("corrupt settings did not fall back to defaults")
  }
  let s = AppSettings::parse(
    "{\"dark\":true,\"fontSize\":200,\"editorFontSize\":18,\"windowW\":-5,\"windowH\":900,\"recentFiles\":[\"a.cmeasure\",\"\",\"b.cmeasure\"]}",
  )
  if !s.dark || s.editor_font_size != 18.0 || s.window_w != 1180.0 || s.window_h != 900.0 {
    fail("settings validation/default fallback failed")
  }
  if s.font_size != 15.0 {
    fail("out-of-range fontSize was accepted")
  }
  if s.recent_files.length() != 2 || s.recent_files[0] != "a.cmeasure" {
    fail("recent files parse failed")
  }
  s.note_recent("c.cmeasure")
  s.note_recent("a.cmeasure")
  if s.recent_files.length() != 3 || s.recent_files[0] != "a.cmeasure" {
    fail("recent file dedup/order failed")
  }
  let rt = AppSettings::parse(s.to_json())
  if rt.to_json() != s.to_json() {
    fail("settings JSON roundtrip mismatch")
  }
}

///|
test "worksheet diagnostics stale guards and error recovery" {
  let model = AppModel::new(AppSettings::default())
  model.load_document(r5_test_doc_from_cells([
    ("c1", "x = 2"),
    ("c2", "y = x + 1"),
    ("c3", "f[a] := a^2\nf[3] + x"),
  ]), "")
  ignore(model.run_sync(0L))
  if model.cells.get("c2").unwrap().result_text != "3" {
    fail("basic evaluation mismatch: " + model.cells.get("c2").unwrap().result_text)
  }
  // Multi-line function evaluation must not be split or mis-associated.
  let c3 = model.cells.get("c3").unwrap()
  if c3.status != CELL_STATUS_OK {
    fail("multi-line function cell failed: " + c3.result_hint())
  }
  // Introduce a line-2 error and verify source range + recovery.
  ignore(model.set_cell_source("c3", "f[a] := a^2\nf[3] + ", true))
  if model.cells.get("c3").unwrap().status != CELL_STATUS_STALE {
    fail("edited cell not marked stale before recompute")
  }
  ignore(model.run_sync(1L))
  let c3e = model.cells.get("c3").unwrap()
  if c3e.status != CELL_STATUS_ERROR || c3e.errors.is_empty() {
    fail("syntax error not associated with cell")
  }
  if c3e.errors[0].line != 2 {
    fail("diagnostic line should be 2, got " + c3e.errors[0].line.to_string())
  }
  if c3e.result_text != "" && c3e.status == CELL_STATUS_OK {
    fail("stale result shown as current")
  }
  ignore(model.set_cell_source("c3", "f[a] := a^2\nf[3] + x", true))
  ignore(model.run_sync(2L))
  let c3f = model.cells.get("c3").unwrap()
  if c3f.status != CELL_STATUS_OK || !c3f.errors.is_empty() {
    fail("error diagnostics were not cleared after fix")
  }
}

///|
test "fit and spectrum summary lines expose model parameters bounds residuals and failure reasons" {
  let fit_json = "{\"status\":\"ok\",\"converged\":true,\"modelFormula\":\"A*exp(-k*t)+B\",\"errorModel\":\"xy\",\"weightMode\":\"w\",\"effectivePoints\":11,\"skippedPoints\":1,\"chiSquare\":0.42,\"dof\":8,\"message\":\"\",\"covariance\":[[1,0],[0,1]],\"params\":[{\"name\":\"A\",\"value\":3.2,\"se\":0.1,\"unit\":\"V\",\"initial\":3.0,\"lower\":0,\"upper\":10,\"fixed\":false},{\"name\":\"k\",\"value\":0.4,\"se\":0.02,\"initial\":0.5,\"lower\":0,\"upper\":2,\"fixed\":false}],\"residuals\":[0.1,-0.2,0.05]}"
  let hj = @json.parse(fit_json) catch { _ => fail("fit fixture parse") }
  let fm = match hj {
    @json.Json::Object(m) => m
    _ => fail("fit fixture not object")
  }
  let lines = fit_summary_lines(fm)
  let joined = lines.join("\n")
  if !joined.contains("模型: A*exp(-k*t)+B") || !joined.contains("初值") ||
    !joined.contains("边界") || !joined.contains("残差") || !joined.contains("参数 A") {
    fail("fit summary missing required detail: " + joined)
  }
  let fail_json = "{\"status\":\"max_iter\",\"converged\":false,\"message\":\"iteration limit reached\",\"params\":[],\"covariance\":[]}"
  let hj2 = @json.parse(fail_json) catch { _ => fail("fit fail fixture parse") }
  let fm2 = match hj2 {
    @json.Json::Object(m) => m
    _ => fail("fit fail not object")
  }
  let l2 = fit_summary_lines(fm2).join("\n")
  if !l2.contains("未收敛") || !l2.contains("iteration limit reached") || !l2.contains("统计量不可用") {
    fail("fit failure reason/covariance note missing: " + l2)
  }
  let sp_json = "{\"status\":\"ok\",\"optimizerConverged\":true,\"model\":\"gaussian\",\"baseline\":\"linear\",\"weightMode\":\"poisson\",\"effectivePoints\":50,\"chiSquare\":1.2,\"dof\":40,\"rank\":5,\"peaks\":[{\"index\":1,\"center\":2.5,\"centerSe\":0.01,\"height\":10.0,\"fwhm\":0.4,\"area\":4.2,\"initialCenter\":2.4}],\"components\":[1,2]}"
  let sj = @json.parse(sp_json) catch { _ => fail("spectrum fixture parse") }
  let sp = match sj {
    @json.Json::Object(m) => m
    _ => fail("spectrum fixture not object")
  }
  let sl = spectrum_summary_lines(sp).join("\n")
  if !sl.contains("光谱") || !sl.contains("峰 1") || !sl.contains("FWHM") ||
    !sl.contains("初值中心") || !sl.contains("叠加曲线") {
    fail("spectrum summary incomplete: " + sl)
  }
}

///|
test "chart adapter parses real scatter result JSON and hidden series toggle" {
  let raw = r5_test_cairn_fixture("fixtures/measure_p_x2.json")
  if raw == "" {
    fail("chart fixture measure_p_x2.json not found")
  }
  let doc = match @chart_adapter.chart_document_from_json(raw) {
    Ok(d) => d
    Err(ds) => fail("chart parse failed: " + ds.map(fn(d) { d.to_string() }).join("; "))
  }
  if doc.series.length() == 0 || doc.series[0].segments.length() == 0 {
    fail("chart series/segments empty")
  }
  let hidden : Map[String, Bool] = Map([])
  hidden.set(doc.series[0].id, true)
  let doc2 = r5_chart_doc_with_hidden(doc, hidden)
  if !doc2.series[0].hidden {
    fail("hidden series toggle failed")
  }
  let dom = doc.resolved_domain()
  if !(dom.xmax > dom.xmin) || !(dom.ymax > dom.ymin) {
    fail("chart resolved domain invalid")
  }
}
///|
test "formula block inline/display source modes and catalog examples/params" {
  let raw = "{\"schema\":1,\"language\":\"0.1\",\"id\":\"f\",\"cells\":[{\"id\":\"f1\",\"kind\":\"formula\",\"source\":\"$a^2+b^2$\"},{\"id\":\"f2\",\"kind\":\"formula\",\"source\":\"$$\\\\frac{1}{2}$$\"},{\"id\":\"f3\",\"kind\":\"formula\",\"source\":\"\\\\(x+y\\\\)\"},{\"id\":\"f4\",\"kind\":\"formula\",\"source\":\"x^2\"}]}"
  let doc = match DocModel::parse(raw, "") {
    Ok(d) => d
    Err(e) => fail("formula fixture parse: " + e)
  }
  let modes : Array[(String, Bool)] = []
  for c in doc.cells {
    modes.push(formula_source_mode(c))
  }
  if modes[0].0 != "a^2+b^2" || modes[0].1 {
    fail("inline $...$ mode wrong")
  }
  if modes[1].0 != "\\frac{1}{2}" || !modes[1].1 {
    fail("display $$...$$ mode wrong")
  }
  if modes[2].0 != "x+y" || modes[2].1 {
    fail("inline \\(...\\) mode wrong")
  }
  if modes[3].0 != "x^2" || !modes[3].1 {
    fail("bare TeX should be display")
  }
  let real = r5_test_cairn_fixture("cairn-measure/src/web/config/language-catalog.json")
  let real_text = if real != "" {
    real
  } else {
    match r5_test_read_first(["../../../../cairn-measure/src/web/config/language-catalog.json"]) {
      Ok(t) => t
      Err(_) => ""
    }
  }
  let cat = Catalog::parse(real_text)
  if !cat.ok {
    fail("catalog parse failed")
  }
  let mut pi_examples = 0
  let mut sqrt_params : Array[String] = []
  for item in cat.items {
    if item.id == "const.pi" {
      pi_examples = item.examples.length()
    }
    if item.name == "sqrt" {
      sqrt_params = item.params
    }
  }
  if pi_examples == 0 {
    fail("catalog examples were not parsed")
  }
  if sqrt_params.is_empty() {
    fail("sqrt catalog params missing")
  }
  let (prefix, _start, mode) = completion_prefix_at("sqrt[", 5)
  if prefix != "" || mode != "param" {
    fail("param completion context wrong: mode=" + mode)
  }
  let comp = completion_candidates(cat, [], "sqrt[", 5, [])
  if comp.is_empty() || comp[0].kind != "param" {
    fail("parameter completion did not lead with param candidates")
  }
}

///|
test "kernel import preview parsing, mapping validation and dataset spec" {
  let text = "\u{FEFF}time [s]\tsignal\tnote\n1\t2.5\t\"a, b\"\n2\tNA\t\"line1\nline2\"\n3\tbad\tok\n"
  let req = build_import_preview_request_full(text, "auto", "", true, [], 200)
  let resp = kernel_request(req)
  let pv = match parse_kernel_import_preview(resp) {
    Ok(p) => p
    Err(e) => fail("kernel preview parse failed: " + e)
  }
  if pv.format != "tsv" || pv.delimiter != "\t" {
    fail("kernel delimiter/format wrong: " + pv.format + " " + pv.delimiter)
  }
  if pv.header_names.length() != 3 || pv.header_units[0] != "s" {
    fail("kernel header/unit parse wrong")
  }
  if pv.rows.length() != 3 || pv.lines[0] != 2 || pv.lines[2] != 5 {
    fail("kernel line numbers wrong: " + pv.lines.map(fn(v) { v.to_string() }).join(","))
  }
  if pv.missing_counts[1] != 1 {
    fail("kernel missing count wrong")
  }
  if import_invalid_cell_location(pv, 1, 2) is None {
    fail("kernel preview invalid cell location not found")
  }
  let mapping = import_default_mapping(pv)
  let bad = import_validate_mapping(pv, mapping, " ")
  if bad == "" {
    fail("empty dataset name accepted")
  }
  mapping[1].name = "y"
  mapping[2].include = false
  mapping[0].unit = "s"
  let okv = import_validate_mapping(pv, mapping, "sample")
  if okv != "" {
    fail("valid mapping rejected: " + okv)
  }
  let spec = build_dataset_spec_mapped(pv, "sample", mapping, text, ["NA"])
  match spec {
    @json.Json::Object(sm) => {
      if json_str_or(sm, "delimiter", "") != "\t" {
        fail("mapped spec delimiter missing")
      }
      let cols = json_get_array(sm, "columns").unwrap_or([])
      if cols.length() != 2 {
        fail("excluded column still present in dataset spec")
      }
    }
    _ => fail("mapped spec is not object")
  }
  let req2 = build_import_preview_request_full(text, "auto", "", true, ["bad"], 200)
  let pv2 = match parse_kernel_import_preview(kernel_request(req2)) {
    Ok(p) => p
    Err(e) => fail("custom missing preview failed: " + e)
  }
  if pv2.missing_counts[1] != 1 || !pv2.row_missing[2][1] {
    fail("custom missing token not reflected in kernel preview")
  }
}

///|
test "dependent cell keeps stale old value when run fails and fit init extraction" {
  let model = AppModel::new(AppSettings::default())
  model.load_document(r5_test_doc_from_cells([
    ("c1", "x = 2"),
    ("c2", "y = x + 1"),
  ]), "")
  ignore(model.run_sync(0L))
  if model.cells.get("c2").unwrap().result_text != "3" {
    fail("initial dependent result wrong")
  }
  ignore(model.set_cell_source("c1", "x = ", true))
  ignore(model.run_sync(1L))
  let c1 = model.cells.get("c1").unwrap()
  let c2 = model.cells.get("c2").unwrap()
  if c1.status != CELL_STATUS_ERROR {
    fail("error cell not marked error")
  }
  if c2.status != CELL_STATUS_STALE || c2.result_text != "3" {
    fail("dependent old value was not preserved as stale: status=" + c2.status + " text=" + c2.result_text)
  }
  let fit_init = r5_fit_initial_from_source("r = fitnl[F, t, y, {4, 0.5, 2}, \"params=A,k,B\"]")
  if fit_init.length() != 3 || fit_init[0] != 4.0 || fit_init[2] != 2.0 {
    fail("fitnl initial extraction failed")
  }
  let peak_init = r5_peakfit_initial_from_source(
    "fit = peakfit[x, y, \"model=gaussian; peaks=1; baseline=linear; init=1.75,2.1,0.22\"]",
  )
  if peak_init.length() != 3 || peak_init[0] != 1.75 || peak_init[2] != 0.22 {
    fail("peakfit initial extraction failed")
  }
  let sp_json = @json.parse(
    "{\"status\":\"ok\",\"peaks\":[{\"index\":1,\"center\":2.0}],\"covariance\":[[1]]}",
  ) catch {
    _ => fail("fixture parse")
  }
  let sp_map = match sp_json {
    @json.Json::Object(m) => m
    _ => fail("fixture parse")
  }
  let fit_sp = spectrum_summary_lines_with_init(
    sp_map,
    [1.75, 2.1, 0.22],
  ).join("\n")
  if !fit_sp.contains("初值向量") || !fit_sp.contains("中心=1.75") {
    fail("spectrum init summary missing: " + fit_sp)
  }
}
///|
test "R4.0/R4.1/R4.2 real example regressions through linked kernel" {
  let r42_text = r5_test_cmeasure_fixture("r42-for-loop.cmeasure")
  if r42_text == "" {
    fail("r42-for-loop.cmeasure fixture missing")
  }
  let r42 = match DocModel::parse(r42_text, "r42-for-loop.cmeasure") {
    Ok(d) => d
    Err(e) => fail("r42 parse: " + e)
  }
  let m42 = AppModel::new(AppSettings::default())
  m42.load_document(r42, "r42-for-loop.cmeasure")
  ignore(m42.run_sync(0L))
  if m42.has_blocking_error() {
    fail("r42 example has blocking errors")
  }
  let expect42 = [
    ("c_sum_result", "55"),
    ("c_sq_result", "385"),
    ("c_odd_result", "25"),
    ("c_arr_result", "20"),
    ("c_nest_result", "60"),
    ("c_fn_result", "30"),
  ]
  for pair in expect42 {
    let got = m42.cells.get(pair.0).unwrap().result_text
    if got != pair.1 {
      fail("r42 " + pair.0 + " expected " + pair.1 + " got " + got)
    }
  }
  if !m42.cells.get("c_meas_result").unwrap().result_text.contains("±") ||
    !m42.cells.get("c_meas_result").unwrap().result_text.contains("m") {
    fail("r42 measure loop result missing uncertainty/unit")
  }
  let r40_text = r5_test_cmeasure_fixture("r40-data.cmeasure")
  if r40_text == "" {
    fail("r40-data.cmeasure fixture missing")
  }
  let r40 = match DocModel::parse(r40_text, "r40-data.cmeasure") {
    Ok(d) => d
    Err(e) => fail("r40 parse: " + e)
  }
  let m40 = AppModel::new(AppSettings::default())
  m40.load_document(r40, "r40-data.cmeasure")
  ignore(m40.run_sync(0L))
  if m40.has_blocking_error() {
    fail("r40 example has blocking errors")
  }
  if m40.cells.get("c_unit_add").unwrap().result_text != "1.2 m" ||
    m40.cells.get("c_int").unwrap().result_text != "5" ||
    m40.cells.get("c_corr_1").unwrap().result_text != "1" ||
    m40.cells.get("c_corr_m1").unwrap().result_text != "-1" {
    fail("r40 unit/correlation regression mismatch")
  }
  let r41_text = r5_test_cmeasure_fixture("r41-functions.cmeasure")
  if r41_text == "" {
    fail("r41-functions.cmeasure fixture missing")
  }
  let r41 = match DocModel::parse(r41_text, "r41-functions.cmeasure") {
    Ok(d) => d
    Err(e) => fail("r41 parse: " + e)
  }
  let m41 = AppModel::new(AppSettings::default())
  m41.load_document(r41, "r41-functions.cmeasure")
  ignore(m41.run_sync(0L))
  if m41.has_blocking_error() {
    fail("r41 example has blocking errors")
  }
  let mut ok41 = 0
  for c in r41.cells {
    if c.kind is CodeBlock && c.source.trim().to_owned() != "" {
      let rt = m41.cells.get(c.id).unwrap()
      if rt.status == CELL_STATUS_OK {
        ok41 = ok41 + 1
      }
    }
  }
  if ok41 < 40 {
    fail("r41 example evaluated fewer cells than expected: " + ok41.to_string())
  }
  // Round-trip serializer preserves the real document semantics.
  for name in ["r40-data.cmeasure", "r41-functions.cmeasure", "r42-for-loop.cmeasure"] {
    let p = "../../../../cairn-measure/examples/" + name
    match headless_replay_json(p) {
      Ok(j) => {
        let parsed = @json.parse(j) catch { _ => fail("replay json parse: " + name) }
        match parsed {
          @json.Json::Object(m) =>
            if !json_bool_or(m, "ok", false) || !json_bool_or(m, "roundtrip_ok", false) {
              fail("replay summary failed: " + name)
            }
          _ => fail("replay summary not object: " + name)
        }
      }
      Err(e) => {
        // Fixture path may differ under a different working directory.
        let alt = r5_test_cmeasure_fixture(name)
        if alt != "" {
          fail("headless replay failed: " + name + " " + e)
        }
      }
    }
  }
}
