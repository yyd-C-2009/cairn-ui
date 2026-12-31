// SVG path data, transform list and points list parsers. All commands from
// M/L/H/V/Q/T/C/S/A/Z (absolute and relative) are converted to absolute
// VectorPath commands; malformed input returns explicit diagnostics.

///|
priv struct PathScanner {
  chars : Array[Char]
  mut pos : Int32
  max_commands : Int32
  mut emitted : Int32
}

///|
fn PathScanner::skip_sep(s : PathScanner) -> Unit {
  while s.pos < s.chars.length() {
    let c = s.chars[s.pos]
    if c == ' ' || c == ',' || c == '\n' || c == '\r' || c == '\t' {
      s.pos = s.pos + 1
    } else {
      break
    }
  }
}

///|
fn PathScanner::peek(s : PathScanner) -> Char? {
  if s.pos < s.chars.length() {
    Some(s.chars[s.pos])
  } else {
    None
  }
}

///|
fn svg_is_command_letter(c : Char) -> Bool {
  let cp = c.to_int()
  (cp >= 65 && cp <= 90) || (cp >= 97 && cp <= 122)
}

///|
fn PathScanner::read_number(s : PathScanner) -> Double? {
  s.skip_sep()
  let start = s.pos
  let mut sign = 1.0
  if s.pos < s.chars.length() &&
    (s.chars[s.pos] == '-' || s.chars[s.pos] == '+') {
    if s.chars[s.pos] == '-' {
      sign = -1.0
    }
    s.pos = s.pos + 1
  }
  let mut int_part = 0.0
  let mut seen_digit = false
  while s.pos < s.chars.length() {
    let cp = s.chars[s.pos].to_int()
    if cp >= 48 && cp <= 57 {
      int_part = int_part * 10.0 + (cp - 48).to_double()
      seen_digit = true
      s.pos = s.pos + 1
    } else {
      break
    }
  }
  let mut value = int_part
  if s.pos < s.chars.length() && s.chars[s.pos] == '.' {
    s.pos = s.pos + 1
    let mut frac_scale = 0.1
    while s.pos < s.chars.length() {
      let cp = s.chars[s.pos].to_int()
      if cp >= 48 && cp <= 57 {
        value = value + (cp - 48).to_double() * frac_scale
        frac_scale = frac_scale * 0.1
        seen_digit = true
        s.pos = s.pos + 1
      } else {
        break
      }
    }
  }
  if !seen_digit {
    s.pos = start
    return None
  }
  if s.pos < s.chars.length() &&
    (s.chars[s.pos] == 'e' || s.chars[s.pos] == 'E') {
    let save = s.pos
    s.pos = s.pos + 1
    let mut exp_sign = 1
    if s.pos < s.chars.length() &&
      (s.chars[s.pos] == '+' || s.chars[s.pos] == '-') {
      if s.chars[s.pos] == '-' {
        exp_sign = -1
      }
      s.pos = s.pos + 1
    }
    let mut exp_value = 0
    let mut exp_digits = false
    while s.pos < s.chars.length() {
      let cp = s.chars[s.pos].to_int()
      if cp >= 48 && cp <= 57 {
        if exp_value < 1000 {
          exp_value = exp_value * 10 + (cp - 48)
        }
        exp_digits = true
        s.pos = s.pos + 1
      } else {
        break
      }
    }
    if !exp_digits {
      s.pos = save
    } else {
      let mut i = 0
      while i < exp_value {
        if exp_sign > 0 {
          value = value * 10.0
        } else {
          value = value / 10.0
        }
        i = i + 1
      }
    }
  }
  Some(value * sign)
}

///|
fn PathScanner::read_flag(s : PathScanner) -> Bool? {
  s.skip_sep()
  match s.peek() {
    Some('0') => {
      s.pos = s.pos + 1
      Some(false)
    }
    Some('1') => {
      s.pos = s.pos + 1
      Some(true)
    }
    _ => None
  }
}

///|
fn svg_parse_path_data(
  d : String,
  max_commands : Int32,
) -> Result[@vg.VectorPath, SvgDiagnostic] {
  let chars : Array[Char] = []
  for c in d {
    chars.push(c)
  }
  let s : PathScanner = { chars, pos: 0, max_commands, emitted: 0 }
  let path = @vg.VectorPath::new()
  let mut cmd : Char = '\u{0}'
  let mut cur_x = 0.0
  let mut cur_y = 0.0
  let mut start_x = 0.0
  let mut start_y = 0.0
  let mut last_ctrl_x = 0.0
  let mut last_ctrl_y = 0.0
  let mut last_cmd : Char = '\u{0}'
  let mut has_current = false
  while true {
    s.skip_sep()
    match s.peek() {
      None => break
      Some(c) =>
        if svg_is_command_letter(c) {
          cmd = c
          s.pos = s.pos + 1
        } else if cmd == '\u{0}' {
          return Err({
            code: "invalid_path_data",
            message: "path data must start with a moveto",
          })
        }
    }
    if cmd == '\u{0}' {
      break
    }
    let rel = cmd.to_int() >= 97
    match cmd {
      'M' | 'm' => {
        let x = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "M/m requires coordinates",
            })
        }
        let y = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "M/m requires coordinates",
            })
        }
        let nx = if rel && has_current { cur_x + x } else { x }
        let ny = if rel && has_current { cur_y + y } else { y }
        path.move_to(nx, ny)
        s.emitted += 1
        cur_x = nx
        cur_y = ny
        start_x = nx
        start_y = ny
        has_current = true
        last_cmd = cmd
        cmd = if rel { 'l' } else { 'L' }
      }
      'Z' | 'z' => {
        path.close()
        s.emitted += 1
        cur_x = start_x
        cur_y = start_y
        last_cmd = cmd
        cmd = '\u{0}'
      }
      'L' | 'l' => {
        let x = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "L/l requires coordinates",
            })
        }
        let y = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "L/l requires coordinates",
            })
        }
        let nx = if rel { cur_x + x } else { x }
        let ny = if rel { cur_y + y } else { y }
        path.line_to(nx, ny)
        cur_x = nx
        cur_y = ny
        s.emitted += 1
        last_cmd = cmd
      }
      'H' | 'h' => {
        let x = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "H/h requires coordinate",
            })
        }
        let nx = if rel { cur_x + x } else { x }
        path.line_to(nx, cur_y)
        cur_x = nx
        s.emitted += 1
        last_cmd = cmd
      }
      'V' | 'v' => {
        let y = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "V/v requires coordinate",
            })
        }
        let ny = if rel { cur_y + y } else { y }
        path.line_to(cur_x, ny)
        cur_y = ny
        s.emitted += 1
        last_cmd = cmd
      }
      'Q' | 'q' => {
        let cx = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "Q/q requires coordinates",
            })
        }
        let cy = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "Q/q requires coordinates",
            })
        }
        let x = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "Q/q requires coordinates",
            })
        }
        let y = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "Q/q requires coordinates",
            })
        }
        let ncx = if rel { cur_x + cx } else { cx }
        let ncy = if rel { cur_y + cy } else { cy }
        let nx = if rel { cur_x + x } else { x }
        let ny = if rel { cur_y + y } else { y }
        path.quad_to(ncx, ncy, nx, ny)
        last_ctrl_x = ncx
        last_ctrl_y = ncy
        cur_x = nx
        cur_y = ny
        s.emitted += 1
        last_cmd = cmd
      }
      'T' | 't' => {
        let x = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "T/t requires coordinates",
            })
        }
        let y = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "T/t requires coordinates",
            })
        }
        let nx = if rel { cur_x + x } else { x }
        let ny = if rel { cur_y + y } else { y }
        let reflect = last_cmd == 'Q' || last_cmd == 'q' || last_cmd == 'T' ||
          last_cmd == 't'
        let ncx = if reflect { 2.0 * cur_x - last_ctrl_x } else { cur_x }
        let ncy = if reflect { 2.0 * cur_y - last_ctrl_y } else { cur_y }
        path.quad_to(ncx, ncy, nx, ny)
        last_ctrl_x = ncx
        last_ctrl_y = ncy
        cur_x = nx
        cur_y = ny
        s.emitted += 1
        last_cmd = cmd
      }
      'C' | 'c' => {
        let c1x = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "C/c requires coordinates",
            })
        }
        let c1y = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "C/c requires coordinates",
            })
        }
        let c2x = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "C/c requires coordinates",
            })
        }
        let c2y = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "C/c requires coordinates",
            })
        }
        let x = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "C/c requires coordinates",
            })
        }
        let y = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "C/c requires coordinates",
            })
        }
        let nc1x = if rel { cur_x + c1x } else { c1x }
        let nc1y = if rel { cur_y + c1y } else { c1y }
        let nc2x = if rel { cur_x + c2x } else { c2x }
        let nc2y = if rel { cur_y + c2y } else { c2y }
        let nx = if rel { cur_x + x } else { x }
        let ny = if rel { cur_y + y } else { y }
        path.cubic_to(nc1x, nc1y, nc2x, nc2y, nx, ny)
        last_ctrl_x = nc2x
        last_ctrl_y = nc2y
        cur_x = nx
        cur_y = ny
        s.emitted += 1
        last_cmd = cmd
      }
      'S' | 's' => {
        let c2x = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "S/s requires coordinates",
            })
        }
        let c2y = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "S/s requires coordinates",
            })
        }
        let x = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "S/s requires coordinates",
            })
        }
        let y = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "S/s requires coordinates",
            })
        }
        let reflect = last_cmd == 'C' || last_cmd == 'c' || last_cmd == 'S' ||
          last_cmd == 's'
        let nc1x = if reflect { 2.0 * cur_x - last_ctrl_x } else { cur_x }
        let nc1y = if reflect { 2.0 * cur_y - last_ctrl_y } else { cur_y }
        let nc2x = if rel { cur_x + c2x } else { c2x }
        let nc2y = if rel { cur_y + c2y } else { c2y }
        let nx = if rel { cur_x + x } else { x }
        let ny = if rel { cur_y + y } else { y }
        path.cubic_to(nc1x, nc1y, nc2x, nc2y, nx, ny)
        last_ctrl_x = nc2x
        last_ctrl_y = nc2y
        cur_x = nx
        cur_y = ny
        s.emitted += 1
        last_cmd = cmd
      }
      'A' | 'a' => {
        let rx = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "A/a requires parameters",
            })
        }
        let ry = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "A/a requires parameters",
            })
        }
        let rot = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "A/a requires parameters",
            })
        }
        let large = match s.read_flag() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "A/a requires large-arc flag",
            })
        }
        let sweep = match s.read_flag() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "A/a requires sweep flag",
            })
        }
        let x = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "A/a requires coordinates",
            })
        }
        let y = match s.read_number() {
          Some(v) => v
          None =>
            return Err({
              code: "invalid_path_data",
              message: "A/a requires coordinates",
            })
        }
        let nx = if rel { cur_x + x } else { x }
        let ny = if rel { cur_y + y } else { y }
        path.arc_to(rx.abs(), ry.abs(), rot, large, sweep, nx, ny)
        cur_x = nx
        cur_y = ny
        s.emitted += 1
        last_cmd = cmd
      }
      _ =>
        return Err({
          code: "invalid_path_data",
          message: "unsupported path command",
        })
    }
    if s.emitted > s.max_commands {
      return Err({
        code: "path_command_limit",
        message: "path command count limit exceeded",
      })
    }
    s.skip_sep()
    match s.peek() {
      None => break
      Some(c) =>
        if svg_is_command_letter(c) {
          continue
        } else if cmd == 'Z' || cmd == 'z' || cmd == '\u{0}' {
          break
        } else {
          ()
        }
    }
  }
  Ok(path)
}

///|
fn svg_parse_number_list(s : String) -> Array[Double]? {
  let chars : Array[Char] = []
  for c in s {
    chars.push(c)
  }
  let sc : PathScanner = { chars, pos: 0, max_commands: 100000, emitted: 0 }
  let out : Array[Double] = []
  while true {
    sc.skip_sep()
    match sc.peek() {
      None => break
      Some(_) =>
        match sc.read_number() {
          None => return None
          Some(v) => out.push(v)
        }
    }
  }
  Some(out)
}

///|
fn svg_parse_transform_str(
  s : String,
) -> Result[@vg.VectorTransform, SvgDiagnostic] {
  let chars : Array[Char] = []
  for c in s {
    chars.push(c)
  }
  let mut pos = 0
  let mut acc = @vg.VectorTransform::identity()
  while true {
    while pos < chars.length() &&
      (chars[pos] == ' ' || chars[pos] == ',' || chars[pos] == '\t' ||
        chars[pos] == '\n' || chars[pos] == '\r') {
      pos = pos + 1
    }
    if pos >= chars.length() {
      break
    }
    let name_start = pos
    while pos < chars.length() && chars[pos] != '(' {
      pos = pos + 1
    }
    if pos >= chars.length() {
      return Err({
        code: "invalid_transform",
        message: "transform missing '('",
      })
    }
    let name = StringBuilder()
    for i in name_start..<pos {
      name.write_char(chars[i])
    }
    let fname = name.to_string()
    pos = pos + 1
    let arg_start = pos
    while pos < chars.length() && chars[pos] != ')' {
      pos = pos + 1
    }
    if pos >= chars.length() {
      return Err({
        code: "invalid_transform",
        message: "transform missing ')'",
      })
    }
    let args_sb = StringBuilder()
    for i in arg_start..<pos {
      args_sb.write_char(chars[i])
    }
    pos = pos + 1
    let nums = match svg_parse_number_list(args_sb.to_string()) {
      Some(n) => n
      None =>
        return Err({
          code: "invalid_transform",
          message: "invalid numbers in transform " + fname,
        })
    }
    let t : @vg.VectorTransform = match fname {
      "matrix" =>
        if nums.length() != 6 {
          return Err({
            code: "invalid_transform",
            message: "matrix() requires 6 numbers",
          })
        } else {
          {
            a: nums[0],
            b: nums[1],
            c: nums[2],
            d: nums[3],
            e: nums[4],
            f: nums[5],
          }
        }
      "translate" =>
        if nums.length() == 1 {
          @vg.VectorTransform::translate(nums[0], 0.0)
        } else if nums.length() == 2 {
          @vg.VectorTransform::translate(nums[0], nums[1])
        } else {
          return Err({
            code: "invalid_transform",
            message: "translate() requires 1 or 2 numbers",
          })
        }
      "scale" =>
        if nums.length() == 1 {
          @vg.VectorTransform::scale(nums[0], nums[0])
        } else if nums.length() == 2 {
          @vg.VectorTransform::scale(nums[0], nums[1])
        } else {
          return Err({
            code: "invalid_transform",
            message: "scale() requires 1 or 2 numbers",
          })
        }
      "rotate" =>
        if nums.length() == 1 {
          @vg.VectorTransform::rotate_deg(nums[0])
        } else if nums.length() == 3 {
          @vg.VectorTransform::translate(nums[1], nums[2])
          .mul(@vg.VectorTransform::rotate_deg(nums[0]))
          .mul(@vg.VectorTransform::translate(-nums[1], -nums[2]))
        } else {
          return Err({
            code: "invalid_transform",
            message: "rotate() requires 1 or 3 numbers",
          })
        }
      "skewX" =>
        if nums.length() == 1 {
          @vg.VectorTransform::skew_x_deg(nums[0])
        } else {
          return Err({
            code: "invalid_transform",
            message: "skewX() requires 1 number",
          })
        }
      "skewY" =>
        if nums.length() == 1 {
          @vg.VectorTransform::skew_y_deg(nums[0])
        } else {
          return Err({
            code: "invalid_transform",
            message: "skewY() requires 1 number",
          })
        }
      _ =>
        return Err({
          code: "invalid_transform",
          message: "unsupported transform function: " + fname,
        })
    }
    acc = acc.mul(t)
  }
  Ok(acc)
}
