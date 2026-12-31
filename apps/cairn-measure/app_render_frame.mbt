// R5 frame composition: menu/toolbar, blocks, sidebar, overlays and display
// list snapshot publication.

///|
fn toolbar_label_for(command : String) -> String {
  for spec in toolbar_specs() {
    if spec.command == command {
      return spec.label
    }
  }
  command
}

///|
fn AppRuntime::render_menu_dropdown(
  self : AppRuntime,
  colors : AppColors,
  dark : Bool,
  ops : Array[@c.DrawOp],
  hits : Array[HitTarget],
) -> Unit {
  let open = self.model.menu_open
  if open == "" {
    return
  }
  let specs = menu_specs()
  let mut items : Array[ToolbarSpec] = []
  let mut menu_x = 8.0
  let mut found = false
  for pair in specs {
    if pair.0 == open {
      items = pair.1
      found = true
    }
    if !found {
      menu_x = menu_x + (r5_estimate_text_width(pair.0, 12.0) + 16.0).max(36.0)
    }
  }
  if !found {
    return
  }
  let mut max_label = 60.0
  for it in items {
    let w = r5_estimate_text_width(it.label, 12.0) + 30.0
    max_label = max_label.max(w)
  }
  let drop_w = max_label.min(self.layout.width - menu_x - 8.0).max(120.0)
  let item_h = 24.0
  let drop_h = (items.length().to_double() * item_h + 8.0).min(self.layout.height - self.layout.menu_h - 8.0)
  let x = menu_x.min(self.layout.width - drop_w - 4.0).max(4.0)
  let y = self.layout.menu_h
  let rect : @c.Rect = { x, y, w: drop_w, h: drop_h }
  ops.push(@c.DrawOp::Fill(rect, colors.panel))
  ops.push(@c.DrawOp::Line(x, y, x + drop_w, y, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x, y + drop_h, x + drop_w, y + drop_h, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x, y, x, y + drop_h, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x + drop_w, y, x + drop_w, y + drop_h, 1.0, colors.border))
  let mut iy = y + 4.0
  for it in items {
    let ir : @c.Rect = { x: x + 1.0, y: iy, w: drop_w - 2.0, h: item_h }
    if r5_rect_contains(ir, self.drag_last_x, self.drag_last_y) {
      ops.push(@c.DrawOp::Fill(ir, if dark { 0xFF222C38U } else { 0xFFE5E7EBU }))
    }
    let avail = self.command_available(it.command)
    r5_append_text(ops, it.label, ir.x + 10.0, ir.y + 4.0, ir.w - 12.0, 18.0, 12.0, if avail { colors.text } else { colors.muted })
    if avail {
      hits.push({ rect: ir, action: "cmd", param: it.command })
    }
    iy = iy + item_h
  }
}

///|
fn AppRuntime::render_find_bar(
  self : AppRuntime,
  colors : AppColors,
  ops : Array[@c.DrawOp],
  hits : Array[HitTarget],
) -> Unit {
  if !self.model.find_open {
    return
  }
  let x = 12.0
  let y = self.layout.menu_h + self.layout.toolbar_h + self.layout.banner_h + 4.0
  let w = (self.layout.content_w - 24.0).max(120.0)
  let rect : @c.Rect = { x, y, w, h: 28.0 }
  ops.push(@c.DrawOp::Fill(rect, colors.panel))
  ops.push(@c.DrawOp::Line(x, y + 28.0, x + w, y + 28.0, 1.0, colors.border))
  r5_append_text(
    ops,
    "查找: " + self.model.find_query + "  (Enter 下一个  Esc 关闭)",
    x + 8.0,
    y + 5.0,
    w - 16.0,
    18.0,
    12.0,
    colors.text,
  )
  hits.push({ rect, action: "find_focus", param: "" })
}

///|
fn AppRuntime::render_completion(
  self : AppRuntime,
  colors : AppColors,
  dark : Bool,
  ops : Array[@c.DrawOp],
  hits : Array[HitTarget],
) -> Unit {
  let comp = self.model.completion
  if !comp.visible || comp.items.is_empty() {
    return
  }
  let anchor = match self.focused_editor_screen {
    Some(r) => r
    None => return
  }
  let item_h = 20.0
  let visible_n = comp.items.length().min(8)
  let w = 380.0.min((self.layout.content_w - 16.0).max(120.0))
  let h = visible_n.to_double() * item_h + 6.0
  let x = anchor.x.min(self.layout.width - w - 8.0).max(8.0)
  let mut y = anchor.y + anchor.h + 4.0
  let content_bottom = self.layout.content_y + self.layout.content_h
  if y + h > content_bottom {
    y = (anchor.y - h - 4.0).max(self.layout.content_y + 2.0)
  }
  if y < self.layout.content_y + 2.0 {
    y = self.layout.content_y + 2.0
  }
  let rect : @c.Rect = { x, y, w, h }
  ops.push(@c.DrawOp::Fill(rect, colors.panel))
  ops.push(@c.DrawOp::Line(x, y, x + w, y, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x, y + h, x + w, y + h, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x, y, x, y + h, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x + w, y, x + w, y + h, 1.0, colors.border))
  let mut iy = y + 3.0
  for i in 0..<visible_n {
    let item = comp.items[i]
    let ir : @c.Rect = { x: x + 2.0, y: iy, w: w - 4.0, h: item_h }
    if i == comp.active {
      ops.push(@c.DrawOp::Fill(ir, if dark { 0xFF2B3644U } else { 0xFFE5E7EBU }))
    }
    r5_append_text(ops, item.name, ir.x + 6.0, ir.y + 2.0, 140.0, 16.0, 12.0, colors.text)
    r5_append_text(
      ops,
      r5_fit_text(item.detail, w - 160.0, 11.0),
      ir.x + 150.0,
      ir.y + 3.0,
      (w - 160.0).max(20.0),
      14.0,
      11.0,
      colors.muted,
    )
    hits.push({ rect: ir, action: "complete_pick", param: i.to_string() })
    iy = iy + item_h
  }
}

///|
fn AppRuntime::render_help_legacy(
  self : AppRuntime,
  colors : AppColors,
  ops : Array[@c.DrawOp],
  hits : Array[HitTarget],
) -> Unit {
  if !self.model.help_open {
    return
  }
  let viewport : @c.Rect = { x: 0.0, y: 0.0, w: self.layout.width, h: self.layout.height }
  ops.push(@c.DrawOp::Fill(viewport, 0x99000000U))
  let w = 760.0.min((self.layout.width - 16.0).max(200.0))
  let h = 540.0.min((self.layout.height - 16.0).max(200.0))
  let x = ((self.layout.width - w) * 0.5).max(8.0)
  let y = ((self.layout.height - h) * 0.5).max(8.0)
  let panel : @c.Rect = { x, y, w, h }
  ops.push(@c.DrawOp::Fill(panel, colors.panel))
  ops.push(@c.DrawOp::Line(x, y, x + w, y, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x, y + h, x + w, y + h, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x, y, x, y + h, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x + w, y, x + w, y + h, 1.0, colors.border))
  ops.push(@c.DrawOp::PushClip(panel))
  r5_append_text(ops, "补全与帮助（外部语言目录）", x + 14.0, y + 10.0, w - 28.0, 22.0, 15.0, colors.text)
  r5_append_text(
    ops,
    self.catalog.diagnostics_line(),
    x + 14.0,
    y + 34.0,
    w - 28.0,
    16.0,
    11.0,
    if self.catalog.ok { colors.muted } else { colors.error },
  )
  r5_append_text(
    ops,
    "搜索: " + self.help_query + "  (输入筛选，↑↓选择，Enter 插入)",
    x + 14.0,
    y + 54.0,
    w - 28.0,
    18.0,
    12.0,
    colors.text,
  )
  let results = self.catalog.search(self.help_query)
  let list_n = results.length().min(10)
  let selected = self.model.help_selected.max(0).min((results.length() - 1).max(0))
  let mut ly = y + 78.0
  for i in 0..<list_n {
    let item = results[i]
    let row : @c.Rect = { x: x + 12.0, y: ly, w: 260.0, h: 22.0 }
    if i == selected {
      ops.push(@c.DrawOp::Fill(row, if self.model.settings.dark { 0xFF2B3644U } else { 0xFFE5E7EBU }))
    }
    r5_append_text(ops, item.name, row.x + 6.0, row.y + 2.0, 110.0, 18.0, 12.0, colors.text)
    r5_append_text(ops, r5_fit_text(item.title, 130.0, 11.0), row.x + 120.0, row.y + 3.0, 130.0, 16.0, 11.0, colors.muted)
    hits.push({ rect: row, action: "help_item", param: i.to_string() })
    ly = ly + 23.0
  }
  if results.is_empty() {
    r5_append_text(ops, "没有匹配项", x + 18.0, y + 82.0, 240.0, 18.0, 12.0, colors.muted)
  }
  if results.length() > 0 && selected >= 0 && selected < results.length() {
    let item = results[selected]
    let dx = x + 290.0
    let dw = w - 304.0
    ops.push(@c.DrawOp::Line(dx - 8.0, y + 78.0, dx - 8.0, y + h - 50.0, 1.0, colors.border))
    let mut dy = y + 80.0
    r5_append_text(ops, item.name + " · " + item.kind, dx, dy, dw, 20.0, 14.0, colors.text)
    dy = dy + 24.0
    r5_append_text(ops, r5_fit_text(item.title, dw, 12.0), dx, dy, dw, 18.0, 12.0, colors.accent)
    dy = dy + 22.0
    for sig in item.signatures {
      r5_append_text(ops, r5_fit_text(sig, dw, 12.0), dx, dy, dw, 18.0, 12.0, colors.text)
      dy = dy + 18.0
      if dy > y + h - 90.0 {
        break
      }
    }
    for line in r5_wrap_text(item.summary, 42) {
      if dy > y + h - 60.0 {
        break
      }
      r5_append_text(ops, line, dx, dy, dw, 18.0, 12.0, colors.muted)
      dy = dy + 18.0
    }
    if item.params.length() > 0 && dy < y + h - 60.0 {
      r5_append_text(ops, "参数: " + item.params.join(", "), dx, dy, dw, 18.0, 12.0, colors.text)
      dy = dy + 18.0
    }
    for ex in self.catalog_examples_for(item.id) {
      if dy > y + h - 70.0 {
        break
      }
      for line in r5_wrap_text("示例: " + ex, 44) {
        if dy > y + h - 60.0 {
          break
        }
        r5_append_text(ops, line, dx, dy, dw, 16.0, 11.0, colors.muted)
        dy = dy + 16.0
      }
    }
  }
  let close_rect : @c.Rect = { x: x + w - 120.0, y: y + h - 34.0, w: 106.0, h: 24.0 }
  ops.push(@c.DrawOp::Fill(close_rect, if self.model.settings.dark { 0xFF222C38U } else { 0xFFE5E7EBU }))
  r5_append_text(ops, "关闭 (Esc)", close_rect.x + 10.0, close_rect.y + 4.0, close_rect.w - 12.0, 18.0, 12.0, colors.text)
  hits.push({ rect: close_rect, action: "cmd", param: "close_help" })
  ops.push(@c.DrawOp::PopClip)
}

///|
fn AppRuntime::catalog_examples_for(self : AppRuntime, item_id : String) -> Array[String] {
  let out : Array[String] = []
  for item in self.catalog.items {
    if item.id == item_id {
      for ex in item.examples {
        let line = if ex.1 != "" {
          ex.0 + "  →  " + ex.1
        } else {
          ex.0
        }
        out.push(line)
      }
      break
    }
  }
  out
}

///|
fn AppRuntime::render_import_overlay(
  self : AppRuntime,
  colors : AppColors,
  ops : Array[@c.DrawOp],
  hits : Array[HitTarget],
) -> Unit {
  if !self.model.import_open {
    return
  }
  let viewport : @c.Rect = { x: 0.0, y: 0.0, w: self.layout.width, h: self.layout.height }
  ops.push(@c.DrawOp::Fill(viewport, 0x99000000U))
  let w = 920.0.min((self.layout.width - 16.0).max(200.0))
  let h = 620.0.min((self.layout.height - 16.0).max(200.0))
  let x = ((self.layout.width - w) * 0.5).max(8.0)
  let y = ((self.layout.height - h) * 0.5).max(8.0)
  let panel : @c.Rect = { x, y, w, h }
  let box_fill = if self.model.settings.dark { 0xFF222C38U } else { 0xFFE5E7EBU }
  let field_fill = if self.model.settings.dark { 0xFF141B24U } else { 0xFFFFFFFFU }
  ops.push(@c.DrawOp::Fill(panel, colors.panel))
  ops.push(@c.DrawOp::Line(x, y, x + w, y, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x, y + h, x + w, y + h, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x, y, x, y + h, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x + w, y, x + w, y + h, 1.0, colors.border))
  hits.push({ rect: panel, action: "cmd_import", param: "modal_bg" })
  ops.push(@c.DrawOp::PushClip(panel))
  r5_append_text(ops, "导入 CSV/TSV 数据集", x + 14.0, y + 8.0, w - 28.0, 22.0, 15.0, colors.text)
  let preview = self.model.import_preview
  if preview is Some(pv) {
    let delim_disp = if pv.delimiter == "\t" { "Tab" } else { pv.delimiter }
    let src_kind = if self.import_kernel_used { "内核预览" } else { "本地降级" }
    r5_append_text(
      ops,
      "格式 " +
      pv.format +
      " · 分隔符 '" +
      delim_disp +
      "' · 数据 " +
      pv.total_rows.to_string() +
      " 行 · " +
      pv.header_names.length().to_string() +
      " 列 · 显示 " +
      pv.rows.length().to_string() +
      " 行 · " +
      src_kind,
      x + 14.0,
      y + 30.0,
      w - 28.0,
      18.0,
      11.0,
      colors.muted,
    )
    let name_text = if self.import_edit_field == "dataset" {
      self.import_edit_buffer + "|"
    } else {
      self.model.import_name
    }
    let name_rect : @c.Rect = { x: x + 14.0, y: y + 50.0, w: 230.0, h: 22.0 }
    ops.push(@c.DrawOp::Fill(name_rect, if self.import_edit_field == "dataset" { box_fill } else { field_fill }))
    r5_append_text(ops, r5_fit_text("数据集: " + name_text, name_rect.w - 8.0, 11.0), name_rect.x + 4.0, name_rect.y + 3.0, name_rect.w - 8.0, 16.0, 11.0, colors.text)
    hits.push({ rect: name_rect, action: "cmd_import", param: "edit:dataset:0" })
    let miss_label = if self.import_edit_field == "missing" {
      self.import_edit_buffer + "|"
    } else if self.model.import_missing_text == "" {
      "默认"
    } else {
      self.model.import_missing_text
    }
    let miss_rect : @c.Rect = { x: x + 252.0, y: y + 50.0, w: 260.0, h: 22.0 }
    ops.push(@c.DrawOp::Fill(miss_rect, if self.import_edit_field == "missing" { box_fill } else { field_fill }))
    r5_append_text(ops, r5_fit_text("缺测标记: " + miss_label, miss_rect.w - 8.0, 11.0), miss_rect.x + 4.0, miss_rect.y + 3.0, miss_rect.w - 8.0, 16.0, 11.0, colors.text)
    hits.push({ rect: miss_rect, action: "cmd_import", param: "edit:missing:0" })
    let controls : Array[(String, String)] = [
      ("delimiter:,", ","),
      ("delimiter:;", ";"),
      ("delimiter:tab", "Tab"),
      ("toggle_header", if self.model.import_has_header { "表头:开" } else { "表头:关" }),
    ]
    let mut cx = x + 14.0
    for c in controls {
      let cr : @c.Rect = { x: cx, y: y + 78.0, w: 76.0, h: 22.0 }
      ops.push(@c.DrawOp::Fill(cr, box_fill))
      r5_append_text(ops, c.1, cr.x + 8.0, cr.y + 3.0, cr.w - 10.0, 16.0, 11.0, colors.text)
      hits.push({ rect: cr, action: "cmd_import", param: c.0 })
      cx = cx + 82.0
    }
    r5_append_text(
      ops,
      "列映射：点击包含框切换；点击目标列名/单位编辑（Enter 确认 Esc 取消）；点击误差列循环切换（1σ 来源）",
      x + 14.0,
      y + 104.0,
      w - 28.0,
      16.0,
      11.0,
      colors.muted,
    )
    let map_rect : @c.Rect = { x: x + 10.0, y: y + 122.0, w: w - 20.0, h: 140.0 }
    self.import_map_screen = map_rect
    ops.push(@c.DrawOp::Fill(map_rect, field_fill))
    ops.push(@c.DrawOp::PushClip(map_rect))
    let row_h = 24.0
    let cols_m = self.model.import_mapping.length()
    r5_append_text(ops, "[导]", map_rect.x + 4.0, map_rect.y + 2.0, 30.0, 16.0, 10.0, colors.muted)
    r5_append_text(ops, "原始列", map_rect.x + 40.0, map_rect.y + 2.0, 130.0, 16.0, 10.0, colors.muted)
    r5_append_text(ops, "目标列名", map_rect.x + 242.0, map_rect.y + 2.0, 120.0, 16.0, 10.0, colors.muted)
    r5_append_text(ops, "单位", map_rect.x + 368.0, map_rect.y + 2.0, 90.0, 16.0, 10.0, colors.muted)
    r5_append_text(ops, "误差列", map_rect.x + 464.0, map_rect.y + 2.0, 110.0, 16.0, 10.0, colors.muted)
    r5_append_text(ops, "类型/缺测/样本", map_rect.x + 580.0, map_rect.y + 2.0, (map_rect.w - 586.0).max(60.0), 16.0, 10.0, colors.muted)
    let map_start = self.import_map_scroll.to_int().max(0).min((cols_m - 5).max(0))
    let mut mi = map_start
    let mut my = map_rect.y + 20.0
    while mi < cols_m && my + row_h <= map_rect.y + map_rect.h + 1.0 {
      let m = self.model.import_mapping[mi]
      let inc_rect : @c.Rect = { x: map_rect.x + 4.0, y: my, w: 28.0, h: 20.0 }
      ops.push(@c.DrawOp::Fill(inc_rect, if m.include { box_fill } else { field_fill }))
      r5_append_text(ops, if m.include { "[x]" } else { "[ ]" }, inc_rect.x + 2.0, my + 2.0, 26.0, 16.0, 10.0, if m.include { colors.accent } else { colors.muted })
      hits.push({ rect: inc_rect, action: "cmd_import", param: "include:" + mi.to_string() })
      let raw_header = if mi < pv.headers.length() { pv.headers[mi] } else { "" }
      r5_append_text(ops, r5_fit_text(raw_header, 132.0, 10.5), map_rect.x + 38.0, my + 2.0, 132.0, 16.0, 10.5, colors.text)
      let name_editing = self.import_edit_field == "name" && self.import_edit_col.to_int() == mi
      let name_val = if name_editing { self.import_edit_buffer + "|" } else { m.name }
      let name_r : @c.Rect = { x: map_rect.x + 176.0, y: my, w: 120.0, h: 20.0 }
      ops.push(@c.DrawOp::Fill(name_r, box_fill))
      r5_append_text(ops, r5_fit_text(name_val, name_r.w - 6.0, 10.5), name_r.x + 3.0, my + 2.0, name_r.w - 6.0, 16.0, 10.5, colors.text)
      hits.push({ rect: name_r, action: "cmd_import", param: "edit:name:" + mi.to_string() })
      let unit_editing = self.import_edit_field == "unit" && self.import_edit_col.to_int() == mi
      let unit_val = if unit_editing { self.import_edit_buffer + "|" } else { m.unit }
      let unit_r : @c.Rect = { x: map_rect.x + 300.0, y: my, w: 90.0, h: 20.0 }
      ops.push(@c.DrawOp::Fill(unit_r, box_fill))
      r5_append_text(ops, r5_fit_text(unit_val, unit_r.w - 6.0, 10.5), unit_r.x + 3.0, my + 2.0, unit_r.w - 6.0, 16.0, 10.5, colors.text)
      hits.push({ rect: unit_r, action: "cmd_import", param: "edit:unit:" + mi.to_string() })
      let err_val = if m.error_of == "" { "无" } else { m.error_of }
      let err_r : @c.Rect = { x: map_rect.x + 394.0, y: my, w: 110.0, h: 20.0 }
      ops.push(@c.DrawOp::Fill(err_r, box_fill))
      r5_append_text(ops, r5_fit_text(err_val, err_r.w - 6.0, 10.5), err_r.x + 3.0, my + 2.0, err_r.w - 6.0, 16.0, 10.5, colors.text)
      hits.push({ rect: err_r, action: "cmd_import", param: "error_cycle:" + mi.to_string() })
      let kind = if mi < pv.kinds.length() { pv.kinds[mi] } else { "" }
      let miss = if mi < pv.missing_counts.length() { pv.missing_counts[mi] } else { 0 }
      let sample = if mi < pv.samples.length() && pv.samples[mi].length() > 0 {
        " · " + pv.samples[mi].join(",")
      } else {
        ""
      }
      let info = kind + " · 缺 " + miss.to_string() + sample
      r5_append_text(ops, r5_fit_text(info, (map_rect.w - 584.0).max(60.0), 10.5), map_rect.x + 508.0, my + 2.0, (map_rect.w - 512.0).max(60.0), 16.0, 10.5, colors.muted)
      my = my + row_h
      mi = mi + 1
    }
    ops.push(@c.DrawOp::PopClip)
    let pv_label_y = map_rect.y + map_rect.h + 4.0
    r5_append_text(
      ops,
      "数据预览（原始行号；缺测显示 —；滚轮滚动；点击单元格或行号，Ctrl+C 复制）",
      x + 14.0,
      pv_label_y,
      w - 28.0,
      16.0,
      11.0,
      colors.muted,
    )
    let foot_h = 44.0
    let pv_top = pv_label_y + 18.0
    let pv_rect : @c.Rect = {
      x: x + 10.0,
      y: pv_top,
      w: w - 20.0,
      h: (y + h - foot_h - pv_top).max(40.0),
    }
    self.import_preview_screen = pv_rect
    ops.push(@c.DrawOp::Fill(pv_rect, field_fill))
    ops.push(@c.DrawOp::PushClip(pv_rect))
    let line_w = 48.0
    let col_w = ((pv_rect.w - line_w - 8.0) / pv.header_names.length().max(1).to_double())
      .max(60.0)
    let vis_cols = pv.header_names.length().min(
      ((pv_rect.w - line_w - 8.0) / col_w).to_int().max(1),
    )
    r5_append_text(ops, "行", pv_rect.x + 6.0, pv_rect.y + 4.0, line_w - 6.0, 16.0, 10.5, colors.accent)
    for c in 0..<vis_cols {
      let unit_suffix = if c < pv.header_units.length() && pv.header_units[c] != "" {
        " [" + pv.header_units[c] + "]"
      } else {
        ""
      }
      let hdr = if c < pv.header_names.length() {
        pv.header_names[c] + unit_suffix
      } else {
        ""
      }
      r5_append_text(
        ops,
        r5_fit_text(hdr, col_w - 6.0, 10.5),
        pv_rect.x + line_w + c.to_double() * col_w,
        pv_rect.y + 4.0,
        col_w - 4.0,
        16.0,
        10.5,
        colors.accent,
      )
    }
    let row_h = 18.0
    let max_rows = ((pv_rect.h - 28.0) / row_h).to_int().max(1)
    let start_row = self.import_scroll.to_int().max(0).min(
      (pv.rows.length() - max_rows).max(0),
    )
    let sel_r = self.model.import_sel_row.to_int()
    let sel_c = self.model.import_sel_col.to_int()
    let mut ry = pv_rect.y + 24.0
    let mut r = start_row
    while r < pv.rows.length() && ry + row_h <= pv_rect.y + pv_rect.h + 1.0 {
      let row = pv.rows[r]
      let ln = if r < pv.lines.length() { pv.lines[r] } else { r + 1 }
      let line_sel = sel_r == r && sel_c < 0
      let line_rect : @c.Rect = { x: pv_rect.x + 2.0, y: ry, w: line_w - 2.0, h: row_h }
      if line_sel {
        ops.push(@c.DrawOp::Fill(line_rect, box_fill))
      }
      r5_append_text(ops, ln.to_string(), line_rect.x + 4.0, ry + 1.0, line_rect.w - 4.0, 16.0, 10.5, colors.muted)
      hits.push({ rect: line_rect, action: "cmd_import", param: "select:" + r.to_string() + ":-1" })
      for c in 0..<vis_cols {
        let missing = r < pv.row_missing.length() &&
          c < pv.row_missing[r].length() && pv.row_missing[r][c]
        let raw = if c < row.length() { row[c] } else { "" }
        let shown = if missing { "—" } else { raw }
        let cell_rect : @c.Rect = {
          x: pv_rect.x + line_w + c.to_double() * col_w,
          y: ry,
          w: col_w - 2.0,
          h: row_h,
        }
        if sel_r == r && sel_c == c {
          ops.push(@c.DrawOp::Fill(cell_rect, box_fill))
        }
        r5_append_text(
          ops,
          r5_fit_text(shown, col_w - 6.0, 10.5),
          cell_rect.x + 2.0,
          ry + 1.0,
          col_w - 6.0,
          16.0,
          10.5,
          if missing { colors.muted } else { colors.text },
        )
        hits.push({
          rect: cell_rect,
          action: "cmd_import",
          param: "select:" + r.to_string() + ":" + c.to_string(),
        })
      }
      ry = ry + row_h
      r = r + 1
    }
    ops.push(@c.DrawOp::PopClip)
    let err_y = y + h - 42.0
    if self.last_import_error != "" {
      r5_append_text(
        ops,
        r5_fit_text(self.last_import_error, w - 28.0, 11.0),
        x + 14.0,
        err_y,
        w - 28.0,
        16.0,
        11.0,
        colors.error,
      )
    } else if pv.warnings.length() > 0 {
      r5_append_text(
        ops,
        r5_fit_text("提示: " + pv.warnings.join("; "), w - 28.0, 11.0),
        x + 14.0,
        err_y,
        w - 28.0,
        16.0,
        11.0,
        colors.muted,
      )
    }
  } else {
    let msg = if self.last_import_error != "" {
      self.last_import_error
    } else {
      "没有导入预览（通过 文件 → 导入 选择 CSV/TSV）"
    }
    r5_append_text(
      ops,
      r5_fit_text(msg, w - 28.0, 12.0),
      x + 14.0,
      y + 46.0,
      w - 28.0,
      40.0,
      12.0,
      if self.last_import_error != "" { colors.error } else { colors.muted },
    )
  }
  let apply_rect : @c.Rect = { x: x + w - 240.0, y: y + h - 34.0, w: 106.0, h: 24.0 }
  let cancel_rect : @c.Rect = { x: x + w - 124.0, y: y + h - 34.0, w: 110.0, h: 24.0 }
  ops.push(@c.DrawOp::Fill(apply_rect, box_fill))
  r5_append_text(ops, "应用 (Enter)", apply_rect.x + 10.0, apply_rect.y + 4.0, 90.0, 18.0, 12.0, colors.text)
  hits.push({ rect: apply_rect, action: "cmd_import", param: "apply" })
  ops.push(@c.DrawOp::Fill(cancel_rect, box_fill))
  r5_append_text(ops, "取消 (Esc)", cancel_rect.x + 14.0, cancel_rect.y + 4.0, 90.0, 18.0, 12.0, colors.text)
  hits.push({ rect: cancel_rect, action: "cmd_import", param: "cancel" })
  ops.push(@c.DrawOp::PopClip)
}

///|
fn AppRuntime::build_frame_snapshot(
  self : AppRuntime,
  seq : Int64,
  scale : Double,
  measure : &@c.Measure,
  _now_us : Int64,
) -> Result[(@c.FrameSnapshot, Array[@vg.VectorDrawRequest]), String] {
  let colors = r5_theme_colors(self.model.settings.dark)
  let dark = self.model.settings.dark
  let ops : Array[@c.DrawOp] = []
  let vectors : Array[@vg.VectorDrawRequest] = []
  let hits : Array[HitTarget] = []
  let viewport : @c.Rect = { x: 0.0, y: 0.0, w: self.layout.width, h: self.layout.height }
  ops.push(@c.DrawOp::Fill(viewport, colors.bg))
  let menu_rect : @c.Rect = { x: 0.0, y: 0.0, w: self.layout.width, h: self.layout.menu_h }
  ops.push(@c.DrawOp::Fill(menu_rect, colors.panel))
  ops.push(@c.DrawOp::Line(0.0, self.layout.menu_h, self.layout.width, self.layout.menu_h, 1.0, colors.border))
  for hit in self.layout.menu_hits {
    if self.model.menu_open == hit.param {
      ops.push(@c.DrawOp::Fill(hit.rect, if dark { 0xFF222C38U } else { 0xFFE5E7EBU }))
    }
    r5_append_text(ops, hit.param, hit.rect.x + 8.0, hit.rect.y + 2.0, hit.rect.w - 8.0, 18.0, 12.0, colors.text)
    hits.push(hit)
  }
  let toolbar_rect : @c.Rect = {
    x: 0.0,
    y: self.layout.menu_h,
    w: self.layout.width,
    h: self.layout.toolbar_h,
  }
  ops.push(@c.DrawOp::Fill(toolbar_rect, colors.panel))
  ops.push(@c.DrawOp::Line(0.0, self.layout.menu_h + self.layout.toolbar_h, self.layout.width, self.layout.menu_h + self.layout.toolbar_h, 1.0, colors.border))
  for hit in self.layout.toolbar_hits {
    let avail = self.command_available(hit.param)
    ops.push(@c.DrawOp::Fill(hit.rect, if dark { 0xFF222C38U } else { 0xFFE5E7EBU }))
    r5_append_text(
      ops,
      toolbar_label_for(hit.param),
      hit.rect.x + 8.0,
      hit.rect.y + 4.0,
      hit.rect.w - 8.0,
      18.0,
      12.5,
      if avail { colors.text } else { colors.muted },
    )
    if avail {
      hits.push(hit)
    }
  }
  if self.model.banner != "" {
    let banner_y = self.layout.menu_h + self.layout.toolbar_h
    let banner_rect : @c.Rect = {
      x: 0.0,
      y: banner_y,
      w: self.layout.width,
      h: self.layout.banner_h,
    }
    ops.push(@c.DrawOp::Fill(banner_rect, colors.panel))
    ops.push(@c.DrawOp::Fill({ x: 0.0, y: banner_y, w: 3.0, h: self.layout.banner_h }, colors.accent))
    ops.push(@c.DrawOp::PushClip(banner_rect))
    let mut by = banner_y + 4.0
    for line in self.model.banner.split("\n") {
      r5_append_text(ops, r5_fit_text(line.to_string(), self.layout.width - 16.0, 12.0), 10.0, by, self.layout.width - 16.0, 18.0, 12.0, colors.error)
      by = by + 18.0
    }
    ops.push(@c.DrawOp::PopClip)
  }
  let content_clip : @c.Rect = {
    x: self.layout.content_x,
    y: self.layout.content_y,
    w: self.layout.content_w,
    h: self.layout.content_h,
  }
  ops.push(@c.DrawOp::PushClip(content_clip))
  self.chart_rects = Map([])
  self.focused_editor_screen = None
  let mut i = self.last_visible_first
  while i < self.last_visible_last {
    let key = (i + 1).to_int64()
    match self.view.row_rect(key) {
      Some(row_rect) =>
        if row_rect.y + row_rect.h > 0.0 && row_rect.y < self.layout.content_h {
          match
            self.render_block(
              i, row_rect, measure, colors, dark, ops, vectors, hits,
            ) {
            Err(e) => {
              ops.push(@c.DrawOp::PopClip)
              return Err(e)
            }
            Ok(_) => ()
          }
        }
      None => ()
    }
    i = i + 1
  }
  // Paint document vectors inside the content clip, below all overlays.
  for i in 0..<vectors.length() {
    vectors[i] = { ..vectors[i], before_op: Some(ops.length()) }
  }
  ops.push(@c.DrawOp::PopClip)
  if self.layout.sidebar_visible {
    let sb = self.layout.sidebar
    ops.push(@c.DrawOp::Fill(sb, colors.panel))
    ops.push(@c.DrawOp::Line(sb.x, sb.y, sb.x, sb.y + sb.h, 1.0, colors.border))
    ops.push(@c.DrawOp::PushClip(sb))
    let lines = self.sidebar_lines()
    let mut y = sb.y + 8.0 - self.sidebar_scroll
    for line in lines {
      if y >= sb.y - 10.0 && y + 16.0 <= sb.y + sb.h + 10.0 {
        r5_append_text(
          ops,
          r5_fit_text(line, sb.w - 16.0, 11.5),
          sb.x + 8.0,
          y,
          sb.w - 16.0,
          16.0,
          11.5,
          colors.text,
        )
      }
      y = y + 17.0
    }
    ops.push(@c.DrawOp::PopClip)
  }
  let status_y = self.layout.height - self.layout.status_h
  let status_rect : @c.Rect = {
    x: 0.0,
    y: status_y,
    w: self.layout.width,
    h: self.layout.status_h,
  }
  ops.push(@c.DrawOp::Fill(status_rect, colors.panel))
  ops.push(@c.DrawOp::Line(0.0, status_y, self.layout.width, status_y, 1.0, colors.border))
  let engine_short = if self.model.math_engine_ok {
    "MathJax4/NewComputerModern"
  } else {
    "MathJax降级:Native430"
  }
  let dirty_mark = if self.model.doc.is_dirty() { " *" } else { "" }
  let doc_title = if self.model.doc.path != "" {
    self.model.doc.path
  } else {
    self.model.doc.title + dirty_mark
  }
  let status_line = self.model.status +
    "  |  " +
    engine_short +
    "  |  " +
    doc_title +
    "  |  dpi=" +
    self.layout.dpi.to_string() +
    "  |  " +
    self.model.settings.editor_font_size.to_string()
  r5_append_text(
    ops,
    r5_fit_text(status_line, self.layout.width - 16.0, 11.0),
    8.0,
    status_y + 4.0,
    self.layout.width - 16.0,
    16.0,
    11.0,
    if self.model.math_engine_ok { colors.muted } else { colors.error },
  )
  self.render_menu_dropdown(colors, dark, ops, hits)
  self.render_find_bar(colors, ops, hits)
  self.render_completion(colors, dark, ops, hits)
  self.render_import_overlay(colors, ops, hits)
  self.render_table_overlay(colors, ops, hits)
  self.render_help(colors, ops, hits)
  let dl : @c.DisplayList = { items: ops }
  match @display_list.validate(dl) {
    Err(_) => return Err("display list validation failed")
    Ok(_) => ()
  }
  self.hits = hits
  let snapshot = @display_list.publish_snapshot(seq, scale, dl, { rects: [viewport] })
  Ok((snapshot, vectors))
}

///|
fn AppRuntime::help_detail_text(self : AppRuntime, item : CatalogItem) -> String {
  let sb = StringBuilder()
  sb.write_string(item.name + " · " + item.kind + "\n")
  if item.title != "" {
    sb.write_string(item.title + "\n")
  }
  for sig in item.signatures {
    sb.write_string(sig + "\n")
  }
  if item.summary != "" {
    sb.write_string("\n" + item.summary + "\n")
  }
  if item.params.length() > 0 {
    sb.write_string("\n参数: " + item.params.join(", ") + "\n")
  }
  let exs = self.catalog_examples_for(item.id)
  if exs.length() > 0 {
    sb.write_string("\n示例:\n")
    for ex in exs {
      sb.write_string(ex + "\n")
    }
  }
  sb.to_string()
}

///|
fn AppRuntime::render_help(
  self : AppRuntime,
  colors : AppColors,
  ops : Array[@c.DrawOp],
  hits : Array[HitTarget],
) -> Unit {
  if !self.model.help_open {
    return
  }
  let viewport : @c.Rect = {
    x: 0.0,
    y: 0.0,
    w: self.layout.width,
    h: self.layout.height,
  }
  ops.push(@c.DrawOp::Fill(viewport, 0x99000000U))
  hits.push({ rect: viewport, action: "help_noop", param: "" })
  let w = (self.layout.width * 0.92).max(320.0).min(
    (self.layout.width - 16.0).max(200.0),
  )
  let h = (self.layout.height * 0.90).max(260.0).min(
    (self.layout.height - 16.0).max(180.0),
  )
  let x = ((self.layout.width - w) * 0.5).max(8.0)
  let y = ((self.layout.height - h) * 0.5).max(8.0)
  let panel : @c.Rect = { x, y, w, h }
  ops.push(@c.DrawOp::Fill(panel, colors.panel))
  ops.push(@c.DrawOp::Line(x, y, x + w, y, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x, y + h, x + w, y + h, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x, y, x, y + h, 1.0, colors.border))
  ops.push(@c.DrawOp::Line(x + w, y, x + w, y + h, 1.0, colors.border))
  ops.push(@c.DrawOp::PushClip(panel))
  r5_append_text(
    ops, "补全与帮助（外部语言目录）", x + 14.0, y + 10.0, w - 28.0, 22.0, 15.0,
    colors.text,
  )
  r5_append_text(
    ops,
    r5_fit_text(self.catalog.diagnostics_line(), w - 28.0, 11.0),
    x + 14.0,
    y + 34.0,
    w - 28.0,
    16.0,
    11.0,
    if self.catalog.ok { colors.muted } else { colors.error },
  )
  r5_append_text(
    ops,
    r5_fit_text(
      "搜索: " + self.help_query + "  (输入筛选，↑↓选择，Enter 插入，PgUp/PgDn 滚动详情)",
      w - 28.0,
      12.0,
    ),
    x + 14.0,
    y + 54.0,
    w - 28.0,
    18.0,
    12.0,
    colors.text,
  )
  let results = self.catalog.search(self.help_query)
  let selected = self.model.help_selected.max(0).min(
    (results.length() - 1).max(0),
  )
  let header_bottom = y + 78.0
  let list_bottom = y + h - 52.0
  let list_x = x + 12.0
  let list_w = (w * 0.32).max(160.0).min(360.0).min((w - 220.0).max(120.0))
  let split_x = list_x + list_w + 10.0
  let detail_x = split_x + 12.0
  let detail_w = (x + w - 12.0 - detail_x).max(80.0)
  // Candidate row height derives from real measured line height at the
  // current font size + padding; visible count follows the actual container.
  let engine = self.host.text_engine()
  let help_font = (self.model.settings.editor_font_size * 0.8).max(10.0).min(22.0)
  let line_h = match engine.try_measure("Ag", help_font, 0.0) {
    Ok(l) => if l.height > 0.0 { l.height } else { help_font * 1.4 }
    Err(_) => help_font * 1.4
  }
  let row_h = (line_h + 8.0).max(18.0)
  let list_area_h = (list_bottom - header_bottom).max(row_h)
  let visible_rows = (list_area_h / row_h).floor().to_int().max(1)
  self.help_visible_rows = visible_rows
  let mut first = self.help_scroll.max(0)
  if results.length() > 0 {
    if selected < first {
      first = selected
    }
    if selected >= first + visible_rows {
      first = selected - visible_rows + 1
    }
    let max_first = (results.length() - visible_rows).max(0)
    first = first.max(0).min(max_first)
  } else {
    first = 0
  }
  self.help_scroll = first
  let list_rect : @c.Rect = {
    x: list_x,
    y: header_bottom,
    w: list_w,
    h: list_area_h,
  }
  self.help_list_screen = list_rect
  ops.push(@c.DrawOp::PushClip(list_rect))
  let last = (first + visible_rows).min(results.length())
  for i = first; i < last; i = i + 1 {
    let item = results[i]
    let ry = header_bottom + (i - first).to_double() * row_h
    let row : @c.Rect = { x: list_x, y: ry, w: list_w, h: row_h }
    if i == selected {
      ops.push(@c.DrawOp::Fill(
        row,
        if self.model.settings.dark { 0xFF2B3644U } else { 0xFFE5E7EBU },
      ))
    }
    let name_w = (list_w * 0.42).max(56.0).min(140.0)
    let title_w = (list_w - name_w - 12.0).max(20.0)
    r5_append_text(
      ops, r5_fit_text(item.name, name_w, help_font), list_x + 6.0, ry + 3.0,
      name_w, row_h - 4.0, help_font, colors.text,
    )
    r5_append_text(
      ops, r5_fit_text(item.title, title_w, (help_font - 1.0).max(9.0)), list_x + name_w + 8.0,
      ry + 4.0, title_w, row_h - 4.0, (help_font - 1.0).max(9.0), colors.muted,
    )
    hits.push({ rect: row, action: "help_item", param: i.to_string() })
  }
  ops.push(@c.DrawOp::PopClip)
  if results.length() == 0 {
    r5_append_text(
      ops, "没有匹配项", x + 18.0, header_bottom + 4.0, list_w - 12.0, 18.0,
      12.0, colors.muted,
    )
  }
  // List scrollbar indicator when the candidate list overflows.
  if results.length() > visible_rows {
    let track : @c.Rect = {
      x: list_x + list_w - 5.0,
      y: header_bottom,
      w: 4.0,
      h: list_area_h,
    }
    ops.push(@c.DrawOp::Fill(
      track,
      if self.model.settings.dark { 0xFF222C38U } else { 0xFFE5E7EBU },
    ))
    let ratio = (visible_rows.to_double() / results.length().to_double())
      .max(0.05)
      .min(1.0)
    let thumb_h = (track.h * ratio).max(18.0).min(track.h)
    let max_first = (results.length() - visible_rows).max(1)
    let thumb_y = track.y + (track.h - thumb_h) * (first.to_double() / max_first.to_double())
    ops.push(@c.DrawOp::Fill(
      { x: track.x, y: thumb_y, w: track.w, h: thumb_h }, colors.accent,
    ))
  }
  ops.push(@c.DrawOp::Line(
    split_x, header_bottom, split_x, list_bottom, 1.0, colors.border,
  ))
  if results.length() > 0 && selected >= 0 && selected < results.length() {
    let item = results[selected]
    let detail_rect : @c.Rect = {
      x: detail_x,
      y: header_bottom,
      w: detail_w,
      h: list_area_h,
    }
    self.help_detail_screen = detail_rect
    let detail_text = self.help_detail_text(item)
    match self.help_detail_box {
      Some(_) => ()
      None =>
        match @adaptive_text.AdaptiveTextBox::new(engine, 48.0) {
          Ok(box) => self.help_detail_box = Some(box)
          Err(e) =>
            r5_append_text(
              ops, r5_fit_text("文本框初始化失败: " + e, detail_w, 12.0),
              detail_x, header_bottom, detail_w, 20.0, 12.0, colors.error,
            )
        }
    }
    match self.help_detail_box {
      Some(box) => {
        let detail_key = self.help_query +
          "|" +
          selected.to_string() +
          "|" +
          self.layout.width.round().to_int().to_string() +
          "|" +
          self.layout.height.round().to_int().to_string() +
          "|" +
          self.layout.dpi.to_string() +
          "|" +
          self.model.settings.editor_font_size.to_string()
        if self.help_detail_key != detail_key {
          self.help_detail_key = detail_key
          ignore(box.set_scroll(0.0))
        }
        let style = @adaptive_text.TextBoxStyle::new(help_font.max(11.0), 4.0).with_dpi(
          self.layout.dpi,
        )
        match box.layout_with_style(detail_text, style, detail_rect) {
          Ok(_) =>
            ignore(box.draw(detail_text, style, detail_rect, colors.text, ops))
          Err(e) =>
            r5_append_text(
              ops, r5_fit_text("详情排版失败: " + e, detail_w, 12.0),
              detail_x, header_bottom, detail_w, 20.0, 12.0, colors.error,
            )
        }
      }
      None => ()
    }
  }
  let close_rect : @c.Rect = { x: x + w - 120.0, y: y + h - 36.0, w: 106.0, h: 24.0 }
  ops.push(@c.DrawOp::Fill(
    close_rect,
    if self.model.settings.dark { 0xFF222C38U } else { 0xFFE5E7EBU },
  ))
  r5_append_text(
    ops, "关闭 (Esc)", close_rect.x + 10.0, close_rect.y + 4.0, close_rect.w - 12.0,
    18.0, 12.0, colors.text,
  )
  hits.push({ rect: close_rect, action: "cmd", param: "close_help" })
  ops.push(@c.DrawOp::PopClip)
}
