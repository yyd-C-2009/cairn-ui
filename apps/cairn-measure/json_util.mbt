// Small JSON helpers shared by the Cairn Measure R5 app model. They never
// mutate the parsed JSON document except when explicitly documented.

///|
pub fn json_get_string(m : Map[String, @json.Json], key : String) -> String? {
  match m.get(key) {
    Some(@json.Json::String(s)) => Some(s)
    _ => None
  }
}

///|
pub fn json_get_number(m : Map[String, @json.Json], key : String) -> Double? {
  match m.get(key) {
    Some(@json.Json::Number(v, ..)) => Some(v)
    _ => None
  }
}

///|
pub fn json_get_bool(m : Map[String, @json.Json], key : String) -> Bool? {
  match m.get(key) {
    Some(@json.Json::True) => Some(true)
    Some(@json.Json::False) => Some(false)
    _ => None
  }
}

///|
pub fn json_get_object(
  m : Map[String, @json.Json],
  key : String,
) -> Map[String, @json.Json]? {
  match m.get(key) {
    Some(@json.Json::Object(o)) => Some(o)
    _ => None
  }
}

///|
pub fn json_get_array(m : Map[String, @json.Json], key : String) -> Array[@json.Json]? {
  match m.get(key) {
    Some(@json.Json::Array(a)) => Some(a)
    _ => None
  }
}

///|
pub fn json_copy_map(m : Map[String, @json.Json]) -> Map[String, @json.Json] {
  let out : Map[String, @json.Json] = Map([])
  for k, v in m {
    out[k] = v
  }
  out
}

///|
pub fn json_str_or(m : Map[String, @json.Json], key : String, dflt : String) -> String {
  match json_get_string(m, key) {
    Some(s) => s
    None => dflt
  }
}

///|
/// Stringifies a scalar JSON value (string, number, bool) for display keys
/// that may be emitted either as strings or numbers by the kernel.
pub fn json_scalar_text(
  m : Map[String, @json.Json],
  key : String,
  dflt : String,
) -> String {
  match m.get(key) {
    Some(@json.Json::String(s)) => s
    Some(@json.Json::Number(v, ..)) => fmt_real(v, "auto")
    Some(@json.Json::True) => "true"
    Some(@json.Json::False) => "false"
    _ => dflt
  }
}

///|
pub fn json_num_or(m : Map[String, @json.Json], key : String, dflt : Double) -> Double {
  match json_get_number(m, key) {
    Some(v) => v
    None => dflt
  }
}

///|
pub fn json_bool_or(m : Map[String, @json.Json], key : String, dflt : Bool) -> Bool {
  match json_get_bool(m, key) {
    Some(b) => b
    None => dflt
  }
}
