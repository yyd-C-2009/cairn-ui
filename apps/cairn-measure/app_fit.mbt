// E07 fit / spectral summary lines derived from the real kernel result JSON.
// Missing statistical fields are reported as unavailable, never shown as 0.

///|
fn fit_num_text(m : Map[String, @json.Json], key : String, unavailable : String) -> String {
  match json_get_number(m, key) {
    Some(v) if v.is_finite() => fmt_real(v, "auto")
    _ => unavailable
  }
}

///|
fn fit_params_have_se(params : Array[@json.Json]) -> Bool {
  for p in params {
    match p {
      @json.Json::Object(pm) =>
        match pm.get("se") {
          Some(@json.Json::Number(v, ..)) if v.is_finite() => return true
          _ => ()
        }
      _ => ()
    }
  }
  false
}

///|
fn fit_summary_lines_legacy(fm : Map[String, @json.Json]) -> Array[String] {
  let lines : Array[String] = []
  let status = json_str_or(fm, "status", "")
  let converged = status == "ok" || json_bool_or(fm, "converged", false)
  let msg = json_str_or(fm, "message", json_str_or(fm, "note", ""))
  let state_txt = if converged { "收敛" } else { "未收敛" }
  let status_txt = if status != "" { " (" + status + ")" } else { "" }
  lines.push("拟合: " + state_txt + status_txt)
  let model = json_str_or(fm, "modelFormula", json_str_or(fm, "modelName", ""))
  let err_model = json_str_or(fm, "errorModel", "")
  let weight = json_str_or(fm, "weightMode", "")
  lines.push("模型: " + model + " · 误差模型: " + err_model + " · 权重: " + weight)
  lines.push(
    "有效点: " +
    fit_num_text(fm, "effectivePoints", "—") +
    " · 跳过: " +
    fit_num_text(fm, "skippedPoints", "0") +
    " · χ²=" +
    fit_num_text(fm, "chiSquare", "—") +
    " · dof=" +
    fit_num_text(fm, "dof", "—"),
  )
  if msg != "" {
    lines.push("说明: " + msg)
  }
  let params = match json_get_array(fm, "params") {
    Some(a) => a
    None => []
  }
  let cov_ok = match fm.get("covariance") {
    Some(@json.Json::Array(a)) => a.length() > 0
    _ => false
  }
  let has_se = fit_params_have_se(params)
  let stats_ok = cov_ok && has_se
  if !stats_ok {
    let note = json_str_or(fm, "covarianceNote", "")
    let reason = if note != "" {
      note
    } else if !cov_ok {
      "协方差矩阵不可用"
    } else {
      "标准误不可用"
    }
    lines.push("统计量不可用: " + reason)
  }
  for p in params {
    match p {
      @json.Json::Object(pm) => {
        let name = json_str_or(pm, "name", "?")
        let val = fit_num_text(pm, "value", "—")
        let fixed = json_bool_or(pm, "fixed", false)
        let se = if stats_ok {
          fit_num_text(pm, "se", "不可用")
        } else {
          "不可用"
        }
        let unit = json_str_or(pm, "unit", "")
        let bound = json_str_or(pm, "atBound", "")
        let state = if fixed {
          "固定"
        } else if bound != "" {
          "触界:" + bound
        } else {
          "自由"
        }
        let initial = match json_get_number(pm, "initial") {
          Some(v) => fmt_real(v, "auto")
          None =>
            match json_get_number(pm, "start") {
              Some(v) => fmt_real(v, "auto")
              None => "—"
            }
        }
        let lo = match json_get_number(pm, "lower") {
          Some(v) => fmt_real(v, "auto")
          None => json_str_or(pm, "lower", "—")
        }
        let hi = match json_get_number(pm, "upper") {
          Some(v) => fmt_real(v, "auto")
          None => json_str_or(pm, "upper", "—")
        }
        let unit_txt = if unit != "" { " " + unit } else { "" }
        lines.push(
          "参数 " +
          name +
          " = " +
          val +
          " ± " +
          se +
          unit_txt +
          " · 初值 " +
          initial +
          " · 边界 [" +
          lo +
          ", " +
          hi +
          "] · " +
          state,
        )
      }
      _ => ()
    }
  }
  match json_get_array(fm, "residuals") {
    Some(rs) => {
      let mut max_abs = 0.0
      let mut sum_sq = 0.0
      let mut count = 0
      for r in rs {
        match r {
          @json.Json::Number(v, ..) if v.is_finite() => {
            count = count + 1
            max_abs = max_abs.max(v.abs())
            sum_sq = sum_sq + v * v
          }
          _ => ()
        }
      }
      let rms = if count > 0 {
        (sum_sq / count.to_double()).sqrt()
      } else {
        0.0
      }
      lines.push(
        "残差: " +
        count.to_string() +
        " 点 · RMS=" +
        fmt_real(rms, "auto") +
        " · max|r|=" +
        fmt_real(max_abs, "auto"),
      )
    }
    None => ()
  }
  lines
}

///|
pub fn fit_summary_lines(fm : Map[String, @json.Json]) -> Array[String] {
  fit_summary_lines_with_init(fm, [])
}

///|
fn fit_summary_lines_with_init(
  fm : Map[String, @json.Json],
  initial_guess : Array[Double],
) -> Array[String] {
  let lines = fit_summary_lines_legacy(fm)
  let params = match json_get_array(fm, "params") {
    Some(a) => a
    None => []
  }
  if initial_guess.length() > 0 && params.length() > 0 {
    let parts : Array[String] = []
    for i in 0..<params.length() {
      let name = match params[i] {
        @json.Json::Object(pm) => json_str_or(pm, "name", "?")
        _ => "?"
      }
      let v = if i < initial_guess.length() {
        fmt_real(initial_guess[i], "auto")
      } else {
        "—"
      }
      parts.push(name + "=" + v)
    }
    lines.push("初值(来源单元格): " + parts.join(", "))
    for i in 0..<params.length() {
      if i < initial_guess.length() {
        let name = match params[i] {
          @json.Json::Object(pm) => json_str_or(pm, "name", "?")
          _ => "?"
        }
        let needle = "参数 " + name + " ="
        let repl = "· 初值 " + fmt_real(initial_guess[i], "auto")
        for li in 0..<lines.length() {
          let ln = lines[li]
          if ln.has_prefix(needle) && ln.contains("· 初值 —") {
            lines[li] = ln.replace_all(old="· 初值 —", new=repl)
          }
        }
      }
    }
  }
  let mut any_bound = false
  for p in params {
    match p {
      @json.Json::Object(pm) =>
        if pm.get("lower") is Some(@json.Json::Number(_, ..)) ||
          pm.get("upper") is Some(@json.Json::Number(_, ..)) {
          any_bound = true
        }
      _ => ()
    }
  }
  if params.length() > 0 && !any_bound {
    lines.push("参数边界: 未显式限定（内核 lower/upper 为空）")
  }
  lines
}

///|
fn spectrum_summary_lines_with_init(
  sp : Map[String, @json.Json],
  init_values : Array[Double],
) -> Array[String] {
  let lines : Array[String] = []
  let status = json_str_or(sp, "status", "")
  let converged = match sp.get("optimizerConverged") {
    Some(@json.Json::True) => true
    Some(@json.Json::False) => false
    _ => status == "ok"
  }
  let msg = json_str_or(sp, "message", "")
  let state_txt = if converged { "优化收敛" } else { "优化未收敛" }
  let status_txt = if status != "" { " (" + status + ")" } else { "" }
  lines.push("光谱: " + state_txt + status_txt)
  lines.push(
    "模型: " +
    json_str_or(sp, "model", "") +
    " · 基线: " +
    json_str_or(sp, "baseline", "") +
    " · 权重: " +
    json_str_or(sp, "weightMode", ""),
  )
  lines.push(
    "有效点: " +
    fit_num_text(sp, "effectivePoints", "—") +
    " · χ²=" +
    fit_num_text(sp, "chiSquare", "—") +
    " · dof=" +
    fit_num_text(sp, "dof", "—") +
    " · rank=" +
    fit_num_text(sp, "rank", "—"),
  )
  if msg != "" {
    lines.push("说明: " + msg)
  }
  let cov_ok = match sp.get("covariance") {
    Some(@json.Json::Array(a)) => a.length() > 0
    _ => false
  }
  if !cov_ok {
    let note = json_str_or(sp, "covarianceNote", "协方差矩阵不可用")
    lines.push("统计量不可用: " + note)
  }
  let peaks = match json_get_array(sp, "peaks") {
    Some(a) => a
    None => []
  }
  for p in peaks {
    match p {
      @json.Json::Object(pm) => {
        let idx = json_scalar_text(pm, "index", "?")
        let center = fit_num_text(pm, "center", "—")
        let cse = if cov_ok {
          fit_num_text(pm, "centerSe", "不可用")
        } else {
          "不可用"
        }
        let height = fit_num_text(pm, "height", "—")
        let fwhm = fit_num_text(pm, "fwhm", "—")
        let area = fit_num_text(pm, "area", "—")
        let init = match json_get_number(pm, "initialCenter") {
          Some(v) => " · 初值中心=" + fmt_real(v, "auto")
          None => ""
        }
        lines.push(
          "峰 " +
          idx +
          ": 中心=" +
          center +
          " ± " +
          cse +
          " · 高=" +
          height +
          " · FWHM=" +
          fwhm +
          " · 面积=" +
          area +
          init,
        )
      }
      _ => ()
    }
  }
  if init_values.length() > 0 {
    let parts : Array[String] = []
    for v in init_values {
      parts.push(fmt_real(v, "auto"))
    }
    lines.push("初值向量(来源单元格): " + parts.join(", "))
    if peaks.length() > 0 && init_values.length() >= peaks.length() * 3 {
      for pi in 0..<peaks.length() {
        lines.push(
          "峰 " +
          (pi + 1).to_string() +
          " 初值: 中心=" +
          fmt_real(init_values[pi * 3], "auto") +
          " · 高=" +
          fmt_real(init_values[pi * 3 + 1], "auto") +
          " · 宽=" +
          fmt_real(init_values[pi * 3 + 2], "auto"),
        )
      }
    }
  }
  if json_get_array(sp, "components") is Some(comps) {
    lines.push("拟合叠加曲线: " + comps.length().to_string() + " 条分量")
  }
  lines
}
///|
pub fn spectrum_summary_lines(sp : Map[String, @json.Json]) -> Array[String] {
  spectrum_summary_lines_with_init(sp, [])
}

///|
/// Extracts the initial guess vector from a fitnl cell source such as
/// `fitnl[F, t, y, {2, 0.2, 1}, "params=A,k,B"]`.
pub fn r5_fit_initial_from_source(source : String) -> Array[Double] {
  let out : Array[Double] = []
  let pos = match source.find("fitnl[") {
    Some(p) => p
    None => return out
  }
  let after = source[pos:].to_owned()
  let lb = match after.find("{") {
    Some(p) => p
    None => return out
  }
  let rb = match after.find("}") {
    Some(p) => p
    None => return out
  }
  if rb <= lb {
    return out
  }
  let inner = after[lb + 1:rb].to_owned()
  for part in inner.split(",") {
    let t = part.trim().to_owned()
    if t == "" {
      continue
    }
    let head = match t.find(" ") {
      Some(sp) => t[0:sp].to_owned()
      None => t
    }
    if fit_parse_double_opt(head) is Some(v) {
      out.push(v)
    }
  }
  out
}

///|
/// Extracts numeric initial values from a peakfit option string
/// `init=1.75,2.1,0.22,3.15,1.35,0.32`.
pub fn r5_peakfit_initial_from_source(source : String) -> Array[Double] {
  let out : Array[Double] = []
  let pos = match source.find("init=") {
    Some(p) => p
    None => return out
  }
  let rest = source[pos + 5:].to_owned()
  let end = match rest.find("\"") {
    Some(p) => p
    None =>
      match rest.find(";") {
        Some(p) => p
        None => rest.length()
      }
  }
  let inner = rest[0:end].to_owned()
  for part in inner.split(",") {
    let t = part.trim().to_owned()
    if t == "" {
      continue
    }
    if fit_parse_double_opt(t) is Some(v) {
      out.push(v)
    }
  }
  out
}///|
fn fit_parse_double_opt(s : String) -> Double? {
  let v = @string.parse_double(s) catch { _ => return None }
  Some(v)
}
