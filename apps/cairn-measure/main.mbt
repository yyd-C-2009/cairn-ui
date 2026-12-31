///|
fn r5_print_usage() -> Unit {
  println(
    "Cairn Measure R5 native app\n" +
    "用法:\n" +
    "  cairn-measure.exe [文档.cmeasure]\n" +
    "  cairn-measure.exe --open <文档.cmeasure> [--warp] [--isolated] [--native-math]\n" +
    "                    [--set <cellId> <源码>]... [--set-at <ms> <cellId> <源码>]...\n" +
    "                    [--cmd <自动化命令>]... [--cmd-at <ms> <命令>]...\n" +
    "                    [--save-as <副本.cmeasure>] [--dump <summary.json>]\n" +
    "                    [--quit-ms <ms>]\n" +
    "  cairn-measure.exe --hidden [--async-compute] [--resize <w> <h>]\n" +
    "  cairn-measure.exe --open <文档.cmeasure> --import <csv/tsv>\n" +
    "  cairn-measure.exe --open <文档.cmeasure> --export-svg <图.svg>\n" +
    "                    [--export-tikz <图.tex>] [--export-report <报告.tex>]\n" +
    "                    [--export-cell <cellId>]\n" +
    "  cairn-measure.exe --headless-replay <文档.cmeasure> [--out <result.json>]\n" +
    "选项:\n" +
    "  --warp            强制 WARP 软件适配器\n" +
    "  --isolated        隔离剪贴板提供方并抑制系统对话框（自动化）\n" +
    "  --native-math     强制原生公式引擎（对照/降级验证）\n" +
    "  --hidden          不显示窗口（仍创建宿主与渲染循环）\n" +
    "  --async-compute   后台子进程执行内核计算（交互窗口默认开启）\n" +
    "  --resize <w> <h>  将窗口内容区调整为指定尺寸\n" +
    "  --focus <cellId>  启动后聚焦指定块\n" +
    "  --import <文件>   打开导入对话框并预览 CSV/TSV\n" +
    "  --export-cell     指定导出图表/表格所用的块 id\n" +
    "  --export-table <表.tex>  导出独立表格 LaTeX（复用内核 table_latex）\n" +
    "  自动化命令(--cmd/--cmd-at): theme, undo, redo, copy, cut, paste,\n" +
    "    delete_block, move_up, move_down, import, import_cancel, import_apply,\n" +
    "    import_delim_comma|semicolon|tab, import_toggle_header,\n" +
    "    import:dataset:<名>, import:include:<列>, import:error:<列>:<目标>,\n" +
    "    import:missing:<标记>, import:name:<列>:<名>, import:unit:<列>:<单位>,\n" +
    "    chart|series|<cell>|<系列键>, chart|residual|<cell>|0, chart|reset|<cell>|0, scroll:<滚轮格数>,\n" +
    "    table_preview, table_close, table_export, table_scroll:<dx>:<dy>\n" +
    "  --headless-replay 不创建窗口，运行文档并输出协议结果与文档往返\n",
  )
}

///|
fn main {
  let args = @env.args()[1:]
  if args.length() >= 3 && args[0] == "--kernel-worker" {
    match @runtime.r4_read_document_file(args[1]) {
      Ok(f) => {
        let resp = kernel_request(f.text)
        ignore(@runtime.r4_write_document_file(args[2], resp, false, false))
      }
      Err(_) => ()
    }
    return
  }
  let mut open_path = ""
  let mut import_path = ""
  let mut export_svg_path = ""
  let mut export_tikz_path = ""
  let mut export_report_path = ""
  let mut export_table_path = ""
  let mut export_cell = ""
  let mut focus_id = ""
  let mut resize_w = 0.0
  let mut resize_h = 0.0
  let mut async_flag = false
  let mut headless_doc = ""
  let mut out_path = ""
  let mut dump_path = ""
  let mut save_as = ""
  let mut quit_ms = 0L
  let mut force_warp = false
  let mut isolated = false
  let mut prefer_jax = true
  let mut suppress_dialogs = false
  let mut hidden_window = false
  let edits : Array[(String, String)] = []
  let pre_commands : Array[String] = []
  let scheduled_commands : Array[(Int64, String)] = []
  let scheduled_edits : Array[(Int64, String, String)] = []
  let mut i = 0
  while i < args.length() {
    let a = args[i]
    match a {
      "--help" | "-h" => {
        r5_print_usage()
        return
      }
      "--warp" => {
        force_warp = true
        i = i + 1
      }
      "--isolated" => {
        isolated = true
        suppress_dialogs = true
        i = i + 1
      }
      "--native-math" | "--math-engine=native" => {
        prefer_jax = false
        i = i + 1
      }
      "--suppress-dialogs" => {
        suppress_dialogs = true
        i = i + 1
      }
      "--hidden" => {
        hidden_window = true
        i = i + 1
      }
      "--async-compute" => {
        async_flag = true
        i = i + 1
      }
      "--resize" => {
        if i + 2 < args.length() {
          resize_w = @string.parse_double(args[i + 1]) catch { _ => 0.0 }
          resize_h = @string.parse_double(args[i + 2]) catch { _ => 0.0 }
          i = i + 3
        } else {
          i = i + 1
        }
      }
      "--focus" => {
        if i + 1 < args.length() {
          focus_id = args[i + 1]
          i = i + 2
        } else {
          i = i + 1
        }
      }
      "--export-svg" => {
        if i + 1 < args.length() {
          export_svg_path = args[i + 1]
          i = i + 2
        } else {
          i = i + 1
        }
      }
      "--export-tikz" => {
        if i + 1 < args.length() {
          export_tikz_path = args[i + 1]
          i = i + 2
        } else {
          i = i + 1
        }
      }
      "--export-report" => {
        if i + 1 < args.length() {
          export_report_path = args[i + 1]
          i = i + 2
        } else {
          i = i + 1
        }
      }
      "--export-table" => {
       if i + 1 < args.length() {
         export_table_path = args[i + 1]
         i = i + 2
       } else {
         i = i + 1
       }
     }
     "--export-cell" => {
        if i + 1 < args.length() {
          export_cell = args[i + 1]
          i = i + 2
        } else {
          i = i + 1
        }
      }
      "--import" => {
        if i + 1 < args.length() {
          import_path = args[i + 1]
          i = i + 2
        } else {
          i = i + 1
        }
      }
      "--open" => {
        if i + 1 < args.length() {
          open_path = args[i + 1]
          i = i + 2
        } else {
          i = i + 1
        }
      }
      "--headless-replay" => {
        if i + 1 < args.length() {
          headless_doc = args[i + 1]
          i = i + 2
        } else {
          i = i + 1
        }
      }
      "--out" => {
        if i + 1 < args.length() {
          out_path = args[i + 1]
          i = i + 2
        } else {
          i = i + 1
        }
      }
      "--dump" => {
        if i + 1 < args.length() {
          dump_path = args[i + 1]
          i = i + 2
        } else {
          i = i + 1
        }
      }
      "--save-as" => {
        if i + 1 < args.length() {
          save_as = args[i + 1]
          i = i + 2
        } else {
          i = i + 1
        }
      }
      "--quit-ms" => {
        if i + 1 < args.length() {
          let parsed = @string.parse_int(args[i + 1]) catch { _ => 0 }
          quit_ms = parsed.to_int64()
          i = i + 2
        } else {
          i = i + 1
        }
      }
      "--set" => {
        if i + 2 < args.length() {
          edits.push((args[i + 1], args[i + 2]))
          i = i + 3
        } else {
          i = i + 1
        }
      }
      "--cmd" => {
        if i + 1 < args.length() {
          pre_commands.push(args[i + 1])
          i = i + 2
        } else {
          i = i + 1
        }
      }
      "--set-at" => {
        if i + 3 < args.length() {
          let parsed = @string.parse_int(args[i + 1]) catch { _ => 0 }
          scheduled_edits.push((parsed.to_int64(), args[i + 2], args[i + 3]))
          i = i + 4
        } else {
          i = i + 1
        }
      }
      "--cmd-at" => {
        if i + 2 < args.length() {
          let parsed = @string.parse_int(args[i + 1]) catch { _ => 0 }
          scheduled_commands.push((parsed.to_int64(), args[i + 2]))
          i = i + 3
        } else {
          i = i + 1
        }
      }
      _ => {
        if !a.has_prefix("--") && open_path == "" {
          open_path = a
        }
        i = i + 1
      }
    }
  }
  if headless_doc != "" {
    match run_headless_replay(headless_doc, out_path) {
      Ok(_) => ()
      Err(e) => println("R5_REPLAY_ERR " + e)
    }
    return
  }
  let auto_mode = quit_ms > 0L || dump_path != "" || save_as != "" ||
    export_svg_path != "" || export_tikz_path != "" ||
    export_report_path != "" || export_table_path != "" || import_path != ""
  let rt = match
    AppRuntime::create(
      !hidden_window,
      "Cairn Measure",
      1180.0,
      760.0,
      force_warp,
      isolated,
      prefer_jax,
    ) {
    Err(e) => {
      println("R5_APP_CREATE_ERR " + e)
      return
    }
    Ok(r) => r
  }
  rt.set_suppress_dialogs(suppress_dialogs)
  rt.set_async_compute(if auto_mode { async_flag } else { true })
  println("R5_APP_STARTED")
  println("R5_MATH_ENGINE " + rt.model.math_engine_line)
  println(
    "R5_KERNEL linked=protocol.handle_request ime=" +
    rt.host.ime_path() +
    " dpi=" +
    rt.host.dpi().to_string(),
  )
  if open_path != "" {
    match rt.open_for_test(open_path) {
      Ok(_) => println("R5_OPEN_OK " + open_path)
      Err(e) => {
        rt.set_banner(e)
        println("R5_OPEN_ERR " + e)
      }
    }
  }
  if edits.length() > 0 {
    for pair in edits {
      if !rt.set_cell_source_for_test(pair.0, pair.1) {
        rt.set_banner("自动化编辑失败：找不到或内容未变 " + pair.0)
      }
    }
    rt.run_sync_for_test()
  }
  if import_path != "" {
    rt.test_set_open_path(Some(import_path))
    rt.execute_command("import")
  }
  if focus_id != "" {
    rt.focus_cell_for_test(focus_id)
  }
  if resize_w > 0.0 && resize_h > 0.0 {
    match rt.resize_for_test(resize_w, resize_h) {
      Ok(_) => println("R5_RESIZE_OK " + resize_w.to_string() + "x" + resize_h.to_string())
      Err(e) => println("R5_RESIZE_ERR " + e)
    }
  }
  for cmd in pre_commands {
    rt.execute_command(cmd)
  }
  if export_svg_path != "" {
    match rt.export_chart_svg_to(export_cell, export_svg_path) {
      Ok(info) => println("R5_EXPORT_SVG_OK " + export_svg_path + " " + info)
      Err(e) => println("R5_EXPORT_SVG_ERR " + e)
    }
  }
  if export_tikz_path != "" {
    match rt.export_tikz_to(export_cell, export_tikz_path) {
      Ok(info) => println("R5_EXPORT_TIKZ_OK " + export_tikz_path + " " + info)
      Err(e) => println("R5_EXPORT_TIKZ_ERR " + e)
    }
  }
  if export_report_path != "" {
    match rt.export_report_to(export_report_path) {
      Ok(info) => println("R5_EXPORT_REPORT_OK " + export_report_path + " " + info)
      Err(e) => println("R5_EXPORT_REPORT_ERR " + e)
    }
  }
  if export_table_path != "" {
    match rt.export_table_latex_to(export_cell, export_table_path) {
      Ok(info) => println("R5_EXPORT_TABLE_OK " + export_table_path + " " + info)
      Err(e) => println("R5_EXPORT_TABLE_ERR " + e)
    }
  }
  for pair in scheduled_commands {
    rt.schedule_command_at(pair.0, pair.1)
  }
  for tri in scheduled_edits {
    rt.schedule_edit_at(tri.0, tri.1, tri.2)
  }
  let effective_quit = if auto_mode && quit_ms <= 0L { 2500L } else { quit_ms }
  match rt.run_loop(effective_quit, dump_path, save_as) {
    Ok(_) => println("R5_APP_CLOSED")
    Err(e) => println("R5_APP_ERR " + e)
  }
}
