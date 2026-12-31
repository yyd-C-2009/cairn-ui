// MathJax 4 worker client: hidden-console Node process lifecycle, UTF-8 JSONL
// protocol with unique request ids, timeouts, stderr capture and bounded
// stdout parsing. All business logic remains in MoonBit.

///|
#borrow(node_path, worker_path)
extern "C" fn mj_proc_start(
  node_path : Bytes,
  node_len : Int32,
  worker_path : Bytes,
  worker_len : Int32,
) -> UInt64 = "cairn_math_proc_start"

///|
extern "C" fn mj_resolve_node() -> Bytes = "cairn_mathjax_resolve_node"

///|
extern "C" fn mj_resolve_worker() -> Bytes = "cairn_mathjax_resolve_worker"

///|
#borrow(data)
extern "C" fn mj_proc_write(
  handle : UInt64,
  data : Bytes,
  len : Int32,
) -> Int32 = "cairn_math_proc_write"

///|
#borrow(status)
extern "C" fn mj_proc_take_line(
  handle : UInt64,
  status : FixedArray[Int32],
) -> Bytes = "cairn_math_proc_take_line"

///|
extern "C" fn mj_proc_take_stderr(handle : UInt64) -> Bytes = "cairn_math_proc_take_stderr"

///|
extern "C" fn mj_proc_alive(handle : UInt64) -> Int32 = "cairn_math_proc_alive"

///|
extern "C" fn mj_proc_exit_code(handle : UInt64) -> Int32 = "cairn_math_proc_exit_code"

///|
extern "C" fn mj_proc_working_set(handle : UInt64) -> Int64 = "cairn_math_proc_working_set"

///|
extern "C" fn mj_current_working_set() -> Int64 = "cairn_math_current_working_set"

///|
extern "C" fn mj_proc_terminate(handle : UInt64) -> Unit = "cairn_math_proc_terminate"

///|
extern "C" fn mj_proc_close(handle : UInt64) -> Unit = "cairn_math_proc_close"

///|
extern "C" fn mj_sleep_ms(ms : Int32) -> Unit = "cairn_math_sleep_ms"

///|
extern "C" fn mj_now_ms() -> Int64 = "cairn_math_now_ms"

///|
pub fn mathjax_now_ms() -> Int64 {
  mj_now_ms()
}

///|
extern "C" fn mj_now_us() -> Int64 = "cairn_math_now_us"

///|
extern "C" fn mj_active_process_count() -> Int32 = "cairn_math_active_process_count"

///|
pub fn mathjax_now_us() -> Int64 {
  mj_now_us()
}

///|
pub fn mathjax_active_worker_processes() -> Int32 {
  mj_active_process_count()
}

///|
pub fn mathjax_current_working_set() -> Int64 {
  mj_current_working_set()
}

///|
pub(all) struct MathJaxMetrics {
  width_em : Double
  height_em : Double
  depth_em : Double
  ascent_em : Double
  axis_em : Double?
  ex_em : Double?
  units_per_em : Double
}

///|
pub(all) struct MathJaxReadyInfo {
  mathjax_version : String
  font : String
  font_family : String
  ex_em : Double?
  axis_em : Double?
  units_per_em : Double
  init_ms : Double
  protocol_version : Int32
  extensions : String
  pid : Int32
}

///|
pub fn MathJaxReadyInfo::default() -> MathJaxReadyInfo {
  {
    mathjax_version: "",
    font: "",
    font_family: "",
    ex_em: None,
    axis_em: None,
    units_per_em: 1000.0,
    init_ms: 0.0,
    protocol_version: 0,
    extensions: "",
    pid: 0,
  }
}

///|
pub fn MathJaxMetrics::default() -> MathJaxMetrics {
  {
    width_em: 0.0,
    height_em: 0.0,
    depth_em: 0.0,
    ascent_em: 0.0,
    axis_em: None,
    ex_em: None,
    units_per_em: 1000.0,
  }
}

///|
pub(all) struct MathJaxResult {
  ok : Bool
  svg : String
  metrics : MathJaxMetrics
  error_code : String
  error_message : String
  diagnostics : Array[String]
  document_version : Int64
}

///|
fn mj_json_obj(j : @json.Json) -> Map[String, @json.Json]? {
  match j {
    @json.Json::Object(m) => Some(m)
    _ => None
  }
}

///|
fn mj_jstr(m : Map[String, @json.Json], key : String) -> String? {
  match m.get(key) {
    Some(@json.Json::String(s)) => Some(s)
    _ => None
  }
}

///|
fn mj_jnum(m : Map[String, @json.Json], key : String) -> Double? {
  match m.get(key) {
    Some(@json.Json::Number(d, ..)) => Some(d)
    _ => None
  }
}

///|
fn mj_jint(m : Map[String, @json.Json], key : String) -> Int32? {
  match m.get(key) {
    Some(@json.Json::Number(d, ..)) => Some(d.to_int())
    _ => None
  }
}

///|
fn mj_jbool(m : Map[String, @json.Json], key : String) -> Bool? {
  match m.get(key) {
    Some(@json.Json::True) => Some(true)
    Some(@json.Json::False) => Some(false)
    _ => None
  }
}

///|
fn mj_jarray(m : Map[String, @json.Json], key : String) -> Array[@json.Json]? {
  match m.get(key) {
    Some(@json.Json::Array(a)) => Some(a)
    _ => None
  }
}

///|
fn mj_hex_digit(v : Int) -> Char {
  let d = if v < 10 {
    v
  } else {
    v - 10 + 97
  }
  if d < 10 {
    (48 + d).to_char().unwrap()
  } else {
    d.to_char().unwrap()
  }
}

///|
fn mj_json_escape(s : String) -> String {
  let sb = StringBuilder()
  for c in s {
    let cp = c.to_int()
    if c == '"' {
      sb.write_string("\\\"")
    } else if c == '\\' {
      sb.write_string("\\\\")
    } else if cp == 8 {
      sb.write_string("\\b")
    } else if cp == 12 {
      sb.write_string("\\f")
    } else if cp == 10 {
      sb.write_string("\\n")
    } else if cp == 13 {
      sb.write_string("\\r")
    } else if cp == 9 {
      sb.write_string("\\t")
    } else if cp < 0x20 {
      sb.write_string("\\u00")
      sb.write_char(mj_hex_digit((cp >> 4) & 0xF))
      sb.write_char(mj_hex_digit(cp & 0xF))
    } else {
      sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
fn mj_parse_metrics(m : Map[String, @json.Json]) -> MathJaxMetrics {
  let width_em = match mj_jnum(m, "widthEm") {
    Some(v) => v
    None => 0.0
  }
  let height_em = match mj_jnum(m, "heightEm") {
    Some(v) => v
    None => 0.0
  }
  let depth_em = match mj_jnum(m, "depthEm") {
    Some(v) => v
    None => 0.0
  }
  let ascent_em = match mj_jnum(m, "ascentEm") {
    Some(v) => v
    None => height_em - depth_em
  }
  let axis_em = mj_jnum(m, "axisEm")
  let ex_em = mj_jnum(m, "exEm")
  let units_per_em = match mj_jnum(m, "unitsPerEm") {
    Some(v) if v > 0.0 => v
    _ => 1000.0
  }
  { width_em, height_em, depth_em, ascent_em, axis_em, ex_em, units_per_em }
}

///|
fn mj_parse_diagnostics(m : Map[String, @json.Json]) -> Array[String] {
  let out : Array[String] = []
  match mj_jarray(m, "diagnostics") {
    None => ()
    Some(items) =>
      for it in items {
        match mj_json_obj(it) {
          Some(dm) => {
            let code = match mj_jstr(dm, "code") {
              Some(v) => v
              None => "diagnostic"
            }
            let msg = match mj_jstr(dm, "message") {
              Some(v) => v
              None => ""
            }
            out.push(code + ": " + msg)
          }
          None => ()
        }
      }
  }
  out
}

///|
pub struct MathJaxClient {
  priv mut handle : UInt64
  priv mut next_id : Int64
  priv mut ready : Bool
  priv mut ready_info : MathJaxReadyInfo
  priv mut closed : Bool
  priv mut stderr_tail : String
  priv mut requests_sent : Int64
  priv mut timeouts : Int64
  priv mut last_resolve_node : String
  priv mut last_resolve_worker : String
}

///|
pub fn MathJaxClient::new() -> MathJaxClient {
  {
    handle: 0UL,
    next_id: 1L,
    ready: false,
    ready_info: MathJaxReadyInfo::default(),
    closed: false,
    stderr_tail: "",
    requests_sent: 0L,
    timeouts: 0L,
    last_resolve_node: "",
    last_resolve_worker: "",
  }
}

///|
pub fn MathJaxClient::is_ready(self : MathJaxClient) -> Bool {
  self.ready && self.handle != 0UL && !self.closed && mj_proc_alive(self.handle) != 0
}

///|
pub fn MathJaxClient::ready_info(self : MathJaxClient) -> MathJaxReadyInfo {
  self.ready_info
}

///|
pub fn MathJaxClient::requests_sent(self : MathJaxClient) -> Int64 {
  self.requests_sent
}

///|
pub fn MathJaxClient::timeout_count(self : MathJaxClient) -> Int64 {
  self.timeouts
}

///|
fn mj_drain_stderr(self : MathJaxClient) -> Unit {
  if self.handle == 0UL {
    return
  }
  let data = mj_proc_take_stderr(self.handle)
  if data.length() > 0 {
    let text = @utf8.decode_lossy(data)
    let combined = self.stderr_tail + text
    if combined.length() > 8192 {
      self.stderr_tail = combined[combined.length() - 8192:].to_string()
    } else {
      self.stderr_tail = combined
    }
  }
}

///|
pub fn MathJaxClient::stderr_text(self : MathJaxClient) -> String {
  self.stderr_tail
}

///|
pub fn MathJaxClient::working_set_bytes(self : MathJaxClient) -> Int64 {
  if self.handle == 0UL {
    0L
  } else {
    mj_proc_working_set(self.handle)
  }
}

///|
fn mj_take_line_msg(
  self : MathJaxClient,
) -> (Int32, Map[String, @json.Json]?) {
  let status : FixedArray[Int32] = FixedArray::make(1, 0)
  let bytes = mj_proc_take_line(self.handle, status)
  let st = status[0]
  if st == 1 {
    let line = @utf8.decode_lossy(bytes)
    let parsed = @json.parse(line) catch { _ => return (1, None) }
    match mj_json_obj(parsed) {
      Some(m) => return (1, Some(m))
      None => return (1, None)
    }
  } else {
    (st, None)
  }
}

///|
fn mj_status_text(st : Int32) -> String {
  match st {
    0 => "no output yet"
    1 => "malformed protocol line"
    -1 => "worker stream closed"
    -2 => "worker output limit exceeded"
    _ => "unknown status"
  }
}

///|
pub fn MathJaxClient::start(
  self : MathJaxClient,
  timeout_ms : Int32,
) -> Result[Unit, String] {
  if self.handle != 0UL {
    return Err("worker already started")
  }
  let node_bytes = mj_resolve_node()
  let worker_bytes = mj_resolve_worker()
  let node = @utf8.decode_lossy(node_bytes)
  let worker = @utf8.decode_lossy(worker_bytes)
  self.last_resolve_node = node
  self.last_resolve_worker = worker
  if node.length() == 0 {
    return Err(
      "Node.js executable not found (install Node.js or set CAIRN_NODE); run scripts/check-mathjax.ps1",
    )
  }
  if worker.length() == 0 {
    return Err(
      "MathJax worker script tools/mathjax/worker.mjs not found (set CAIRN_MATHJAX_WORKER); run scripts/setup-mathjax.ps1",
    )
  }
  let h = mj_proc_start(node_bytes, node_bytes.length(), worker_bytes, worker_bytes.length())
  if h == 0UL {
    return Err("CreateProcessW failed for Node.js worker: " + node)
  }
  self.handle = h
  self.closed = false
  let start = mj_now_ms()
  while mj_now_ms() - start < timeout_ms.to_int64() {
    let (st, msg) = mj_take_line_msg(self)
    if st == 1 {
      match msg {
        Some(m) =>
          match mj_jstr(m, "type") {
            Some("ready") => {
              let ex = mj_jnum(m, "exEm")
              let axis = mj_jnum(m, "axisEm")
              let exts = match mj_jarray(m, "extensions") {
                Some(arr) => {
                  let sb = StringBuilder()
                  for i, a in arr {
                    if i > 0 {
                      sb.write_string(",")
                    }
                    match a {
                      @json.Json::String(s) => sb.write_string(s)
                      _ => ()
                    }
                  }
                  sb.to_string()
                }
                None => ""
              }
              self.ready_info = {
                mathjax_version: mj_jstr(m, "mathjaxVersion").unwrap_or("unknown").to_string(),
                font: mj_jstr(m, "font").unwrap_or("unknown").to_string(),
                font_family: mj_jstr(m, "fontFamily").unwrap_or("NewComputerModern").to_string(),
                ex_em: ex,
                axis_em: axis,
                units_per_em: mj_jnum(m, "unitsPerEm").unwrap_or(1000.0),
                init_ms: mj_jnum(m, "initMs").unwrap_or(0.0),
                protocol_version: mj_jint(m, "protocolVersion").unwrap_or(0),
                extensions: exts,
                pid: mj_jint(m, "pid").unwrap_or(0),
              }
              self.ready = true
              return Ok(())
            }
            _ => ()
          }
        None => ()
      }
    } else if st == -1 || st == -2 {
      mj_drain_stderr(self)
      let code = mj_proc_exit_code(self.handle)
      let detail = if self.stderr_tail.length() > 0 {
        " stderr=" + self.stderr_tail
      } else {
        ""
      }
      let msg = "MathJax worker failed during startup (" +
        mj_status_text(st) +
        " exit=" +
        code.to_string() +
        ")" +
        detail
      self.close()
      return Err(msg)
    } else if mj_proc_alive(self.handle) == 0 {
      // Give reader thread a final chance before declaring exit.
      let (st2, _) = mj_take_line_msg(self)
      if st2 == 1 {
        continue
      }
      mj_drain_stderr(self)
      let code = mj_proc_exit_code(self.handle)
      let msg = "MathJax worker exited during startup exit=" + code.to_string() +
        " stderr=" +
        self.stderr_tail
      self.close()
      return Err(msg)
    }
    mj_sleep_ms(1)
  }
  mj_drain_stderr(self)
  let msg = "MathJax worker startup timed out after " +
    timeout_ms.to_string() +
    "ms stderr=" +
    self.stderr_tail
  self.close()
  Err(msg)
}

///|
fn MathJaxClient::write_line(self : MathJaxClient, line : String) -> Bool {
  if self.handle == 0UL || self.closed {
    return false
  }
  let data = @utf8.encode(line)
  let wrote = mj_proc_write(self.handle, data, data.length())
  wrote == data.length()
}

///|
fn mj_response_from_map(
  m : Map[String, @json.Json],
  doc_version : Int64,
) -> MathJaxResult {
  let ok = mj_jbool(m, "ok").unwrap_or(false)
  if ok {
    let svg = mj_jstr(m, "svg").unwrap_or("").to_string()
    let metrics = match m.get("metrics") {
      Some(mj) =>
        match mj_json_obj(mj) {
          Some(mm) => mj_parse_metrics(mm)
          None => MathJaxMetrics::default()
        }
      None => MathJaxMetrics::default()
    }
    let diagnostics = mj_parse_diagnostics(m)
    let dv = match mj_jnum(m, "documentVersion") {
      Some(v) => v.to_int64()
      None => doc_version
    }
    {
      ok: true,
      svg,
      metrics,
      error_code: "",
      error_message: "",
      diagnostics,
      document_version: dv,
    }
  } else {
    let code = "INTERNAL_ERROR"
    let message = "unknown worker error"
    let mut c = code
    let mut msg = message
    match m.get("error") {
      Some(ej) =>
        match mj_json_obj(ej) {
          Some(em) => {
            c = mj_jstr(em, "code").unwrap_or("INTERNAL_ERROR").to_string()
            msg = mj_jstr(em, "message").unwrap_or("unknown worker error").to_string()
          }
          None => ()
        }
      None => ()
    }
    {
      ok: false,
      svg: "",
      metrics: MathJaxMetrics::default(),
      error_code: c,
      error_message: msg,
      diagnostics: [],
      document_version: doc_version,
    }
  }
}

///|
/// Blocking request/response used by startup, verification and simple paths.
/// The asynchronous scheduler in R4.4-B uses split send/poll helpers instead.
pub fn MathJaxClient::typeset(
  self : MathJaxClient,
  source : String,
  display : Bool,
  font_size_dip : Double,
  document_version : Int64,
  timeout_ms : Int32,
) -> MathJaxResult {
  if !self.is_ready() {
    return {
      ok: false,
      svg: "",
      metrics: MathJaxMetrics::default(),
      error_code: "WORKER_NOT_READY",
      error_message: "MathJax worker is not ready",
      diagnostics: [],
      document_version,
    }
  }
  let id = self.next_id
  self.next_id = self.next_id + 1L
  let display_s = if display {
    "true"
  } else {
    "false"
  }
  let line = "{\"version\":1,\"id\":" +
    id.to_string() +
    ",\"op\":\"typeset\",\"source\":\"" +
    mj_json_escape(source) +
    "\",\"display\":" +
    display_s +
    ",\"fontSizeDip\":" +
    font_size_dip.to_string() +
    ",\"documentVersion\":" +
    document_version.to_string() +
    "}\n"
  if !self.write_line(line) {
    mj_drain_stderr(self)
    return {
      ok: false,
      svg: "",
      metrics: MathJaxMetrics::default(),
      error_code: "WORKER_WRITE_FAILED",
      error_message: "failed to write JSONL request to MathJax worker",
      diagnostics: [],
      document_version,
    }
  }
  self.requests_sent = self.requests_sent + 1L
  let start = mj_now_ms()
  while mj_now_ms() - start < timeout_ms.to_int64() {
    let (st, msg) = mj_take_line_msg(self)
    if st == 1 {
      match msg {
        Some(m) => {
          let rid = mj_jnum(m, "id").map(v => v.to_int64())
          match rid {
            Some(v) if v == id =>
              return mj_response_from_map(m, document_version)
            _ => continue
          }
        }
        None => continue
      }
    } else if st == -2 {
      return {
        ok: false,
        svg: "",
        metrics: MathJaxMetrics::default(),
        error_code: "OUTPUT_TOO_LARGE",
        error_message: "MathJax worker stdout exceeded output limit",
        diagnostics: [],
        document_version,
      }
    } else if st == -1 {
      mj_drain_stderr(self)
      let code = mj_proc_exit_code(self.handle)
      return {
        ok: false,
        svg: "",
        metrics: MathJaxMetrics::default(),
        error_code: "WORKER_EXITED",
        error_message: "MathJax worker exited with code " + code.to_string(),
        diagnostics: [],
        document_version,
      }
    }
    if mj_proc_alive(self.handle) == 0 {
      // One more drain attempt, then return exit diagnostic.
      let (st2, msg2) = mj_take_line_msg(self)
      if st2 == 1 {
        match msg2 {
          Some(m) => {
            let rid = mj_jnum(m, "id").map(v => v.to_int64())
            match rid {
              Some(v) if v == id => return mj_response_from_map(m, document_version)
              _ => ()
            }
          }
          None => ()
        }
      }
      mj_drain_stderr(self)
      let code = mj_proc_exit_code(self.handle)
      return {
        ok: false,
        svg: "",
        metrics: MathJaxMetrics::default(),
        error_code: "WORKER_EXITED",
        error_message: "MathJax worker exited with code " + code.to_string() +
          " stderr=" +
          self.stderr_tail,
        diagnostics: [],
        document_version,
      }
    }
    mj_sleep_ms(1)
  }
  self.timeouts = self.timeouts + 1L
  mj_drain_stderr(self)
  {
    ok: false,
    svg: "",
    metrics: MathJaxMetrics::default(),
    error_code: "WORKER_TIMEOUT",
    error_message: "MathJax typeset request timed out after " +
      timeout_ms.to_string() +
      "ms",
    diagnostics: [],
    document_version,
  }
}

///|
pub(all) enum MathClientPoll {
  NoResponse
  Response(MathJaxResult)
  Closed(String)
}

///|
pub fn MathJaxClient::send_typeset_async(
  self : MathJaxClient,
  source : String,
  display : Bool,
  font_size_dip : Double,
  document_version : Int64,
) -> (Int64, String) {
  if !self.is_ready() {
    return (0L, "MathJax worker is not ready")
  }
  let id = self.next_id
  self.next_id = self.next_id + 1L
  let display_s = if display {
    "true"
  } else {
    "false"
  }
  let line = "{\"version\":1,\"id\":" +
    id.to_string() +
    ",\"op\":\"typeset\",\"source\":\"" +
    mj_json_escape(source) +
    "\",\"display\":" +
    display_s +
    ",\"fontSizeDip\":" +
    font_size_dip.to_string() +
    ",\"documentVersion\":" +
    document_version.to_string() +
    "}\n"
  if !self.write_line(line) {
    mj_drain_stderr(self)
    return (0L, "failed to write JSONL request to MathJax worker")
  }
  self.requests_sent = self.requests_sent + 1L
  (id, "")
}

///|
/// Non-blocking poll for one async response id.
pub fn MathJaxClient::poll_async(
  self : MathJaxClient,
  id : Int64,
  document_version : Int64,
) -> MathClientPoll {
  if self.handle == 0UL || self.closed {
    return Closed("worker handle closed")
  }
  let (st, msg) = mj_take_line_msg(self)
  if st == 1 {
    match msg {
      Some(m) =>
        match mj_jnum(m, "id").map(v => v.to_int64()) {
          Some(v) if v == id =>
            Response(mj_response_from_map(m, document_version))
          _ => NoResponse
        }
      None => NoResponse
    }
  } else if st == -2 {
    Response({
      ok: false,
      svg: "",
      metrics: MathJaxMetrics::default(),
      error_code: "OUTPUT_TOO_LARGE",
      error_message: "MathJax worker stdout exceeded output limit",
      diagnostics: [],
      document_version,
    })
  } else if st == -1 {
    mj_drain_stderr(self)
    let code = mj_proc_exit_code(self.handle)
    Closed(
      "MathJax worker exited with code " +
      code.to_string() +
      " stderr=" +
      self.stderr_tail,
    )
  } else if mj_proc_alive(self.handle) == 0 {
    mj_drain_stderr(self)
    let code = mj_proc_exit_code(self.handle)
    Closed(
      "MathJax worker exited with code " +
      code.to_string() +
      " stderr=" +
      self.stderr_tail,
    )
  } else {
    NoResponse
  }
}

///|
/// Synchronous batch request through the versioned `typeset_batch` protocol
/// op; returns the number of successful results. Used by benchmarks/tests.
pub fn MathJaxClient::typeset_batch(
  self : MathJaxClient,
  sources : Array[String],
  display : Bool,
  document_version : Int64,
  timeout_ms : Int32,
) -> Int32 {
  if !self.is_ready() {
    return 0
  }
  let id = self.next_id
  self.next_id = self.next_id + 1L
  let display_s = if display {
    "true"
  } else {
    "false"
  }
  let sb = StringBuilder()
  sb.write_string("{\"version\":1,\"id\":")
  sb.write_string(id.to_string())
  sb.write_string(",\"op\":\"typeset_batch\",\"documentVersion\":")
  sb.write_string(document_version.to_string())
  sb.write_string(",\"items\":[")
  for i, src in sources {
    if i > 0 {
      sb.write_string(",")
    }
    sb.write_string("{\"id\":")
    sb.write_string(i.to_string())
    sb.write_string(",\"source\":\"")
    sb.write_string(mj_json_escape(src))
    sb.write_string("\",\"display\":")
    sb.write_string(display_s)
    sb.write_string("}")
  }
  sb.write_string("]}\n")
  if !self.write_line(sb.to_string()) {
    return 0
  }
  self.requests_sent = self.requests_sent + 1L
  let start = mj_now_ms()
  while mj_now_ms() - start < timeout_ms.to_int64() {
    let (st, msg) = mj_take_line_msg(self)
    if st == 1 {
      match msg {
        Some(m) =>
          match mj_jnum(m, "id").map(v => v.to_int64()) {
            Some(v) if v == id => {
              let mut ok_count = 0
              match mj_jarray(m, "results") {
                Some(arr) =>
                  for item in arr {
                    match mj_json_obj(item) {
                      Some(im) =>
                        if mj_jbool(im, "ok").unwrap_or(false) {
                          ok_count = ok_count + 1
                        }
                      None => ()
                    }
                  }
                None => ()
              }
              return ok_count
            }
            _ => continue
          }
        None => continue
      }
    } else if st == -1 || st == -2 {
      return 0
    }
    mj_sleep_ms(1)
  }
  0
}

///|
pub fn MathJaxClient::ping(self : MathJaxClient, timeout_ms : Int32) -> Bool {
  if !self.is_ready() {
    return false
  }
  let id = self.next_id
  self.next_id = self.next_id + 1L
  let line = "{\"version\":1,\"id\":" + id.to_string() +
    ",\"op\":\"ping\"}\n"
  if !self.write_line(line) {
    return false
  }
  let start = mj_now_ms()
  while mj_now_ms() - start < timeout_ms.to_int64() {
    let (st, msg) = mj_take_line_msg(self)
    if st == 1 {
      match msg {
        Some(m) =>
          match mj_jnum(m, "id").map(v => v.to_int64()) {
            Some(v) if v == id => return mj_jbool(m, "pong").unwrap_or(false)
            _ => continue
          }
        None => continue
      }
    }
    mj_sleep_ms(1)
  }
  false
}

///|
pub fn MathJaxClient::shutdown(self : MathJaxClient, timeout_ms : Int32) -> Unit {
  if self.handle == 0UL {
    self.ready = false
    return
  }
  if self.ready && !self.closed {
    let id = self.next_id
    self.next_id = self.next_id + 1L
    let line = "{\"version\":1,\"id\":" + id.to_string() +
      ",\"op\":\"shutdown\"}\n"
    ignore(self.write_line(line))
    let start = mj_now_ms()
    while mj_now_ms() - start < timeout_ms.to_int64() {
      let (st, _) = mj_take_line_msg(self)
      if st == -1 {
        break
      }
      if mj_proc_alive(self.handle) == 0 {
        break
      }
      mj_sleep_ms(1)
    }
  }
  self.close()
}

///|
pub fn MathJaxClient::close(self : MathJaxClient) -> Unit {
  if self.handle != 0UL {
    mj_drain_stderr(self)
    mj_proc_close(self.handle)
    self.handle = 0UL
  }
  self.ready = false
  self.closed = true
}

///|
/// Test/diagnostic helper: terminate the child process out-of-band to verify
/// bounded restart and orphan cleanup.
pub fn MathJaxClient::kill_process_for_test(self : MathJaxClient) -> Unit {
  if self.handle != 0UL {
    mj_proc_terminate(self.handle)
  }
}
