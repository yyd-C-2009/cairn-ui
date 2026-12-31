// E11 persisted application settings with fault-tolerant defaults.

///|
pub struct AppSettings {
  pub mut dark : Bool
  pub mut font_size : Double
  pub mut editor_font_size : Double
  pub mut sidebar_visible : Bool
  pub mut diagnostics_enabled : Bool
  pub mut show_line_hints : Bool
  pub mut window_x : Int32
  pub mut window_y : Int32
  pub mut window_w : Double
  pub mut window_h : Double
  pub mut maximized : Bool
  pub mut last_dpi : Int32
  pub mut recent_files : Array[String]
}

///|
pub fn AppSettings::default() -> AppSettings {
  {
    dark: false,
    font_size: 15.0,
    editor_font_size: 15.0,
    sidebar_visible: true,
    diagnostics_enabled: true,
    show_line_hints: true,
    window_x: -2147483648,
    window_y: -2147483648,
    window_w: 1180.0,
    window_h: 760.0,
    maximized: false,
    last_dpi: 96,
    recent_files: [],
  }
}

///|
pub fn AppSettings::parse(text : String) -> AppSettings {
  let defaults = AppSettings::default()
  let cleaned = if text.length() > 0 && text[0].to_int() == 0xFEFF {
    text[1:].to_string()
  } else {
    text
  }
  let parsed = @json.parse(cleaned) catch { _ => return defaults }
  let m = match parsed {
    @json.Json::Object(o) => o
    _ => return defaults
  }
  let s = defaults
  s.dark = json_bool_or(m, "dark", s.dark)
  match json_get_number(m, "fontSize") {
    Some(v) if v.is_finite() && v >= 9.0 && v <= 36.0 => s.font_size = v
    _ => ()
  }
  match json_get_number(m, "editorFontSize") {
    Some(v) if v.is_finite() && v >= 9.0 && v <= 36.0 => s.editor_font_size = v
    _ => ()
  }
  s.sidebar_visible = json_bool_or(m, "sidebarVisible", s.sidebar_visible)
  s.diagnostics_enabled = json_bool_or(m, "diagnosticsEnabled", s.diagnostics_enabled)
  s.show_line_hints = json_bool_or(m, "showLineHints", s.show_line_hints)
  match json_get_number(m, "windowX") {
    Some(v) if v.is_finite() => s.window_x = v.round().to_int()
    _ => ()
  }
  match json_get_number(m, "windowY") {
    Some(v) if v.is_finite() => s.window_y = v.round().to_int()
    _ => ()
  }
  match json_get_number(m, "windowW") {
    Some(v) if v.is_finite() && v >= 320.0 && v <= 10000.0 => s.window_w = v
    _ => ()
  }
  match json_get_number(m, "windowH") {
    Some(v) if v.is_finite() && v >= 240.0 && v <= 10000.0 => s.window_h = v
    _ => ()
  }
  s.maximized = json_bool_or(m, "maximized", s.maximized)
  match json_get_number(m, "lastDpi") {
    Some(v) if v.is_finite() && v >= 48.0 && v <= 960.0 =>
      s.last_dpi = v.round().to_int()
    _ => ()
  }
  match json_get_array(m, "recentFiles") {
    Some(arr) => {
      let out : Array[String] = []
      for item in arr {
        match item {
          @json.Json::String(p) if p != "" => out.push(p)
          _ => ()
        }
      }
      s.recent_files = out
    }
    None => ()
  }
  s
}

///|
pub fn AppSettings::to_json(self : AppSettings) -> String {
  let m : Map[String, @json.Json] = Map([])
  m["version"] = @json.Json::number(1.0)
  m["dark"] = @json.Json::boolean(self.dark)
  m["fontSize"] = @json.Json::number(self.font_size)
  m["editorFontSize"] = @json.Json::number(self.editor_font_size)
  m["sidebarVisible"] = @json.Json::boolean(self.sidebar_visible)
  m["diagnosticsEnabled"] = @json.Json::boolean(self.diagnostics_enabled)
  m["showLineHints"] = @json.Json::boolean(self.show_line_hints)
  m["windowX"] = @json.Json::number(self.window_x.to_double())
  m["windowY"] = @json.Json::number(self.window_y.to_double())
  m["windowW"] = @json.Json::number(self.window_w)
  m["windowH"] = @json.Json::number(self.window_h)
  m["maximized"] = @json.Json::boolean(self.maximized)
  m["lastDpi"] = @json.Json::number(self.last_dpi.to_double())
  let recents : Array[@json.Json] = []
  for p in self.recent_files {
    recents.push(@json.Json::string(p))
  }
  m["recentFiles"] = @json.Json::array(recents)
  @json.Json::object(m).stringify()
}

///|
pub fn AppSettings::note_recent(self : AppSettings, path : String) -> Unit {
  if path == "" {
    return
  }
  let out : Array[String] = [path]
  for p in self.recent_files {
    if p != path && out.length() < 12 {
      out.push(p)
    }
  }
  self.recent_files = out
}
