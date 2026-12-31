// Headless replay for E01/E02/E12 parity checks: parse a real .cmeasure,
// run the linked kernel, verify document round-trip preservation, and emit a
// stable JSON summary for cross-frontend comparison.

///|
pub fn headless_replay_json(doc_path : String) -> Result[String, String] {
  let file = match @runtime.r4_read_document_file(doc_path) {
    Ok(f) => f
    Err(e) => return Err(e)
  }
  let doc = match DocModel::parse(file.text, doc_path) {
    Ok(d) => d
    Err(e) => return Err(e)
  }
  let model = AppModel::new(AppSettings::default())
  model.load_document(doc, doc_path)
  if model.run_sync(0L) is Err(e) {
    return Err("kernel: " + e)
  }
  let serialized = model.doc.serialize()
  let roundtrip_ok = match DocModel::parse(serialized, doc_path) {
    Ok(d2) => d2.serialize() == serialized
    Err(_) => false
  }
  let root : Map[String, @json.Json] = Map([])
  root["path"] = @json.Json::string(doc_path)
  root["id"] = @json.Json::string(model.doc.id)
  root["title"] = @json.Json::string(model.doc.title)
  root["ok"] = @json.Json::boolean(!model.has_blocking_error())
  root["roundtrip_ok"] = @json.Json::boolean(roundtrip_ok)
  root["status"] = @json.Json::string(model.status)
  root["banner"] = @json.Json::string(model.banner)
  let cells_json : Array[@json.Json] = []
  for cell in model.doc.cells {
    let cm : Map[String, @json.Json] = Map([])
    cm["id"] = @json.Json::string(cell.id)
    cm["kind"] = @json.Json::string(cell.kind.label())
    cm["source"] = @json.Json::string(cell.source)
    match model.cells.get(cell.id) {
      Some(rt) => {
        cm["result"] = @json.Json::string(rt.result_text)
        cm["result_kind"] = @json.Json::string(rt.result_kind)
        cm["status"] = @json.Json::string(rt.status)
        let errs : Array[@json.Json] = []
        for e in rt.errors {
          let em : Map[String, @json.Json] = Map([])
          em["code"] = @json.Json::string(e.code)
          em["message"] = @json.Json::string(e.message)
          em["line"] = @json.Json::number(e.line.to_double())
          em["col_start"] = @json.Json::number(e.col_start.to_double())
          em["col_end"] = @json.Json::number(e.col_end.to_double())
          errs.push(@json.Json::object(em))
        }
        cm["errors"] = @json.Json::array(errs)
        match rt.raw_result {
          Some(raw) => cm["raw"] = raw
          None => ()
        }
      }
      None => ()
    }
    cells_json.push(@json.Json::object(cm))
  }
  root["cells"] = @json.Json::array(cells_json)
  // Canonical document serialization is included so semantic round-trip
  // comparisons do not rely on screenshots or exit codes.
  root["document"] = @json.Json::string(serialized)
  root["request"] = @json.Json::string(build_run_request(model.doc))
  Ok(@json.Json::object(root).stringify())
}

///|
pub fn run_headless_replay(doc_path : String, out_path : String) -> Result[Unit, String] {
  let json = match headless_replay_json(doc_path) {
    Ok(j) => j
    Err(e) => return Err(e)
  }
  if out_path != "" {
    match @runtime.r4_write_document_file(out_path, json, false, false) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
  }
  let parsed = @json.parse(json) catch { _ => return Err("internal summary parse failed") }
  let ok = match parsed {
    @json.Json::Object(m) => json_bool_or(m, "ok", false)
    _ => false
  }
  println(
    "R5_REPLAY " +
    (if ok { "OK" } else { "HAS_ERRORS" }) +
    " doc=" +
    doc_path +
    (if out_path != "" { " out=" + out_path } else { "" }),
  )
  Ok(())
}
