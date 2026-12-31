// Cairn UI desktop demonstration entry point.
// Default mode is interactive (no exit timer); --smoke and --perf drive
// scripted validation/performance runs from the same runtime.

///|
extern "C" fn exit(code : Int32) = "exit"

///|
extern "C" fn cairn_example_process_cpu_us() -> Int64 = "cairn_example_process_cpu_us"

///|
fn sm_expect(cond : Bool, context : String) -> Unit {
  if !cond {
    println("SMOKE FAIL: " + context)
    exit(1)
  }
}

///|
fn close_runtime(rt : @runtime.DesktopRuntime) -> Unit {
  rt.request_close()
  ignore(rt.pump_and_dispatch(@task_queue.monotonic_time_us()))
  rt.close()
}

///|
fn describe_device(info : @dxgi_device.DeviceInfo) -> String {
  "adapter=[\{info.adapter.description}] luid=\{info.adapter.luid.to_string()} feature=\{info.feature_level_name} swap_effect=\{info.swap_effect_name} format=\{info.format_name} warp=\{info.is_warp} owns_window=\{info.owns_window}"
}

///|
fn run_interactive(force_warp : Bool) -> Unit {
  let rt = match
    @runtime.DesktopRuntime::create(
      true,
      "Cairn UI Desktop Runtime",
      900.0,
      680.0,
      force_warp,
    ) {
    Err(e) => {
      println("Failed to start runtime: " + e)
      exit(1)
      abort("failed to start runtime")
    }
    Ok(r) => r
  }
  match rt.r4_trace_enable(true, force_warp) {
    Err(e) => println("Cairn UI Desktop Runtime trace enable failed: " + e)
    Ok(_) => ()
  }
  let info = rt.device_info()
  println("Cairn UI Desktop Runtime started: " + describe_device(info))
  let mut failed = false
  while !rt.should_close() {
    let now = @task_queue.monotonic_time_us()
    match rt.step(now, 1) {
      Err(e) => {
        println("Runtime error: " + e)
        failed = true
        break
      }
      Ok((events, rendered)) => {
        if rt.should_close() {
          break
        }
        if rt.is_minimized() {
          rt.wait_for_message()
        } else if rt.needs_frame() {
          @task_queue.sleep_us(4_000L)
        } else if !rendered && events == 0L {
          rt.wait_for_message()
        }
      }
    }
  }
  let summary = rt.render_summary()
  let work_desc = match summary.work {
    Some(w) =>
      "work p50=\{w.p50_us}us p95=\{w.p95_us}us p99=\{w.p99_us}us over_budget=\{w.over_budget_percent}%"
    None => "work samples=0"
  }
  println(
    "Cairn UI Desktop Runtime closing: frames=\{rt.frames_rendered()} queue_completed=\{rt.queue_completed_count()} \{work_desc}",
  )
  rt.close()
  println(rt.r4_trace_summary_line())
  if failed {
    exit(1)
  }
}

///|
fn smoke_pump_until(
  rt : @runtime.DesktopRuntime,
  want_minimized : Bool,
) -> Bool {
  let mut i = 0
  while i < 120 {
    @task_queue.sleep_us(10_000L)
    let now = @task_queue.monotonic_time_us()
    match rt.step(now, 0) {
      Err(_) => ()
      Ok((_, rendered)) => {
        if want_minimized {
          if rt.is_minimized() {
            return true
          }
        } else if !rt.is_minimized() && (rendered || !rt.needs_frame()) {
          return true
        }
      }
    }
    i = i + 1
  }
  false
}

///|
fn run_smoke(force_warp : Bool) -> Unit {
  let rt = match
    @runtime.DesktopRuntime::create(
      true,
      "Cairn UI Desktop Smoke",
      640.0,
      520.0,
      force_warp,
    ) {
    Err(e) => {
      println("SMOKE FAIL: create runtime: " + e)
      exit(1)
      abort("smoke runtime create failed")
    }
    Ok(r) => r
  }
  match rt.r4_trace_enable(true, force_warp) {
    Err(e) => sm_expect(false, "r4 trace enable failed: " + e)
    Ok(_) => ()
  }
  let info = rt.device_info()
  println("SMOKE START " + describe_device(info))
  match rt.r4_ui_smoke_line() {
    Ok(line) => {
      println(line)
      sm_expect(line.contains("clicks=1"), "r4 ui click did not register")
    }
    Err(e) => sm_expect(false, "r4 ui smoke failed: " + e)
  }
  match rt.r4_virtual_smoke_line() {
    Ok(line) => {
      println(line)
      sm_expect(line.contains("parity=identical"), "r4 virtual parity mismatch")
      sm_expect(!line.contains("reason=initial"), "r4 virtual did not scroll incrementally")
    }
    Err(e) => sm_expect(false, "r4 virtual smoke failed: " + e)
  }
  match rt.r4_editor_smoke_line() {
    Ok(line) => {
      println(line)
      sm_expect(line.contains("exports=1"), "r4 editor export count wrong")
    }
    Err(e) => sm_expect(false, "r4 editor smoke failed: " + e)
  }
  match rt.r4_services_smoke_line() {
    Ok(line) => {
      println(line)
      sm_expect(line.contains("invoke_applied=1"), "r4 uia invoke mismatch")
    }
    Err(e) => sm_expect(false, "r4 services smoke failed: " + e)
  }
  sm_expect(rt.window_hwnd() != 0UL, "window HWND is null")
  sm_expect(rt.window_width_px() > 0, "window width is zero")
  let mut now = @task_queue.monotonic_time_us()
  let rendered0 = match rt.render_if_needed(now, 1) {
    Err(e) => {
      sm_expect(false, "initial render failed: " + e)
      false
    }
    Ok(v) => v
  }
  sm_expect(rendered0, "initial frame was not rendered")
  let b0 = match rt.button_bounds() {
    Some(b) => b
    None => {
      sm_expect(false, "button bounds missing")
      { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }
    }
  }
  let edge_x = b0.x + b0.w - 4.0
  let edge_y = b0.y + b0.h / 2.0
  let px0 = match rt.read_offscreen_pixel_at_dip(edge_x, edge_y) {
    Ok(p) => p
    Err(e) => {
      sm_expect(false, "initial pixel read failed: " + e)
      0U
    }
  }
  println(
    "SMOKE IMAGE initial_button=0x\{px0.to_string(radix=16)} expected=0xff3366cc",
  )
  sm_expect(px0 == 0xFF3366CCU, "initial button pixel mismatch")
  // Scroll through the viewport (synthetic wheel event through the same scene
  // pipeline; layout must be reused).
  let vp = match rt.viewport_bounds() {
    Some(v) => v
    None => {
      sm_expect(false, "viewport bounds missing")
      { x: 0.0, y: 0.0, w: 1.0, h: 1.0 }
    }
  }
  let vx = vp.x + vp.w / 2.0
  let vy = vp.y + vp.h / 2.0
  match rt.inject_wheel_at(vx, vy, -4.0, now) {
    Err(e) => sm_expect(false, "inject wheel failed: " + e)
    Ok(_) => ()
  }
  now = @task_queue.monotonic_time_us()
  match rt.render_if_needed(now, 1) {
    Err(e) => sm_expect(false, "scroll render failed: " + e)
    Ok(rendered) => sm_expect(rendered, "scroll did not render")
  }
  sm_expect(rt.scroll_y() > 0.0, "scroll offset did not advance")
  let scroll_stats = rt.last_layout_stats()
  sm_expect(
    scroll_stats.recomputed_nodes == 0 &&
    scroll_stats.reused_nodes == scroll_stats.total_nodes,
    "scroll invalidated layout",
  )
  println(
    "SMOKE SCROLL scroll_y=\{rt.scroll_y()} reused=\{scroll_stats.reused_nodes} total=\{scroll_stats.total_nodes}",
  )
  // Click toggles reactive color and animation.
  let bx = b0.x + b0.w / 2.0
  let by = b0.y + b0.h / 2.0
  match rt.inject_click_at(bx, by, now) {
    Err(e) => sm_expect(false, "inject click failed: " + e)
    Ok(rep) => sm_expect(rep.target == rt.button_id(), "click target mismatch")
  }
  sm_expect(rt.click_count() == 1, "click count did not increment")
  sm_expect(rt.button_color() == 0xFFCC6633U, "button color did not toggle")
  @task_queue.sleep_us(30_000L)
  now = @task_queue.monotonic_time_us()
  match rt.render_if_needed(now, 1) {
    Err(e) => sm_expect(false, "click render failed: " + e)
    Ok(rendered) => sm_expect(rendered, "click did not render")
  }
  let px1 = match rt.read_offscreen_pixel_at_dip(edge_x, edge_y) {
    Ok(p) => p
    Err(e) => {
      sm_expect(false, "clicked pixel read failed: " + e)
      0U
    }
  }
  println(
    "SMOKE IMAGE clicked_button=0x\{px1.to_string(radix=16)} expected=0xffcc6633",
  )
  sm_expect(px1 == 0xFFCC6633U, "clicked button pixel mismatch")
  sm_expect(rt.queue_checksum_mismatches() == 0L, "queue checksum mismatch")
  // Resize window and swapchain target.
  let old_w = rt.window_width_px()
  match rt.resize_window(720.0, 580.0) {
    Err(e) => sm_expect(false, "resize failed: " + e)
    Ok(_) => ()
  }
  @task_queue.sleep_us(30_000L)
  now = @task_queue.monotonic_time_us()
  match rt.step(now, 1) {
    Err(e) => sm_expect(false, "post-resize step failed: " + e)
    Ok(_) => ()
  }
  now = @task_queue.monotonic_time_us()
  match rt.render_if_needed(now, 1) {
    Err(e) => sm_expect(false, "post-resize render failed: " + e)
    Ok(_) => ()
  }
  sm_expect(rt.window_width_px() != old_w, "window did not resize")
  let b1 = match rt.button_bounds() {
    Some(b) => b
    None => {
      sm_expect(false, "post-resize button bounds missing")
      b0
    }
  }
  let px2 = match
    rt.read_offscreen_pixel_at_dip(b1.x + b1.w - 4.0, b1.y + b1.h / 2.0) {
    Ok(p) => p
    Err(e) => {
      sm_expect(false, "post-resize pixel read failed: " + e)
      0U
    }
  }
  println(
    "SMOKE RESIZE width=\{rt.window_width_px()} button_pixel=0x\{px2.to_string(radix=16)}",
  )
  sm_expect(px2 == 0xFFCC6633U, "post-resize button pixel mismatch")
  // Minimize pauses rendering; restore rebuilds the target and redraws.
  match rt.minimize_window() {
    Err(e) => sm_expect(false, "minimize failed: " + e)
    Ok(_) => ()
  }
  sm_expect(smoke_pump_until(rt, true), "window did not reach minimized state")
  let paused_now = @task_queue.monotonic_time_us()
  let paused_render = match rt.render_if_needed(paused_now, 1) {
    Err(e) => {
      sm_expect(false, "minimized render check failed: " + e)
      true
    }
    Ok(v) => v
  }
  sm_expect(!paused_render, "minimized window rendered a frame")
  println("SMOKE MINIMIZE paused=true")
  match rt.restore_window() {
    Err(e) => sm_expect(false, "restore failed: " + e)
    Ok(_) => ()
  }
  sm_expect(smoke_pump_until(rt, false), "window did not restore")
  let restored_now = @task_queue.monotonic_time_us()
  match rt.render_if_needed(restored_now, 1) {
    Err(e) => sm_expect(false, "restore render failed: " + e)
    Ok(rendered) => sm_expect(rendered, "restore did not render")
  }
  let px3 = match
    rt.read_offscreen_pixel_at_dip(b1.x + b1.w - 4.0, b1.y + b1.h / 2.0) {
    Ok(p) => p
    Err(e) => {
      sm_expect(false, "post-restore pixel read failed: " + e)
      0U
    }
  }
  println(
    "SMOKE MINIMIZE_RESTORE pixel=0x\{px3.to_string(radix=16)} expected=0xffcc6633",
  )
  sm_expect(px3 == 0xFFCC6633U, "post-restore pixel mismatch")
  // Controlled device rebuild.
  match rt.simulate_device_loss_and_rebuild() {
    Err(e) => sm_expect(false, "device rebuild failed: " + e)
    Ok(info) =>
      sm_expect(info.recovery_count >= 1, "recovery count not incremented")
  }
  now = @task_queue.monotonic_time_us()
  match rt.render_if_needed(now, 1) {
    Err(e) => sm_expect(false, "post-rebuild render failed: " + e)
    Ok(rendered) => sm_expect(rendered, "post-rebuild frame not rendered")
  }
  let px4 = match
    rt.read_offscreen_pixel_at_dip(b1.x + b1.w - 4.0, b1.y + b1.h / 2.0) {
    Ok(p) => p
    Err(e) => {
      sm_expect(false, "post-rebuild pixel read failed: " + e)
      0U
    }
  }
  println(
    "SMOKE REBUILD recovery=\{rt.recovery_count()} pixel=0x\{px4.to_string(radix=16)}",
  )
  sm_expect(px4 == 0xFFCC6633U, "post-rebuild button pixel mismatch")
  sm_expect(rt.queue_checksum_mismatches() == 0L, "queue checksum mismatch")
  let frames = rt.frames_rendered()
  close_runtime(rt)
  sm_expect(rt.is_closed(), "runtime did not close")
  let final = match rt.final_queue_stats() {
    Some(s) => s
    None => {
      sm_expect(false, "final queue stats missing after close")
      {
        submitted: 0L,
        completed: 0L,
        replaced: 0L,
        cancelled: 0L,
        failed: 0L,
        pending: 0L,
        validation_errors: 0L,
        frames_rendered: 0L,
        timed_out: false,
        finalized: false,
      }
    }
  }
  match
    @runtime.validate_queue_final(
      final.submitted,
      final.completed,
      frames,
      final.pending,
      final.failed,
      final.cancelled,
      final.replaced,
      final.validation_errors,
    ) {
    Ok(_) => ()
    Err(e) => sm_expect(false, "final queue accounting: " + e)
  }
  sm_expect(final.submitted == frames && final.completed == frames, "final submitted/completed/frames mismatch")
  sm_expect(!final.timed_out, "finalization timed out")
  println(
    "SMOKE QUEUE_FINAL submitted=\{final.submitted} completed=\{final.completed} frames=\{frames} replaced=\{final.replaced} cancelled=\{final.cancelled} failed=\{final.failed} pending=\{final.pending} validation_errors=\{final.validation_errors} timed_out=\{final.timed_out}",
  )
  let trace_line = rt.r4_trace_summary_line()
  println(trace_line)
  sm_expect(trace_line.contains("replaced=0"), "smoke trace saw replaced frames")
  sm_expect(trace_line.contains("pending=0"), "smoke trace had pending work")
  println(
    "SMOKE PASS frames=\{frames} queue_submitted=\{final.submitted} queue_completed=\{final.completed}",
  )
  exit(0)
}

///|
fn phase_describe(name : String, ps : @frame_stats.PhaseStats?) -> String {
  match ps {
    Some(p) =>
      "\{name}: n=\{p.count} p50=\{p.p50_us}us p95=\{p.p95_us}us p99=\{p.p99_us}us over_budget=\{p.over_budget_percent}% ratio=\{p.over_budget_ratio}"
    None => "\{name}: n=0"
  }
}

///|
fn run_perf(force_warp : Bool) -> Unit {
  let rt = match
    @runtime.DesktopRuntime::create(
      true,
      "Cairn UI Desktop Perf",
      900.0,
      680.0,
      force_warp,
    ) {
    Err(e) => {
      println("PERF FAIL: create runtime: " + e)
      exit(1)
      abort("perf runtime create failed")
    }
    Ok(r) => r
  }
  match rt.r4_trace_enable(true, force_warp) {
    Err(e) => {
      println("PERF FAIL: trace enable: " + e)
      exit(1)
    }
    Ok(_) => ()
  }
  println("PERF START " + describe_device(rt.device_info()))
  let warm = @task_queue.monotonic_time_us()
  match rt.render_if_needed(warm, 1) {
    Err(e) => {
      println("PERF FAIL: warmup: " + e)
      exit(1)
    }
    Ok(_) => ()
  }
  let vp = match rt.viewport_bounds() {
    Some(v) => v
    None => {
      println("PERF FAIL: missing viewport bounds")
      exit(1)
      abort("missing viewport bounds")
    }
  }
  let vx = vp.x + vp.w / 2.0
  let vy = vp.y + vp.h / 2.0
  let seconds = 10L
  let start = @task_queue.monotonic_time_us()
  let deadline = start + seconds * 1_000_000L
  let mut down = true
  let mut scroll_steps = 0
  while @task_queue.monotonic_time_us() < deadline {
    if rt.scroll_y() >= rt.max_scroll() - 0.001 {
      down = false
    } else if rt.scroll_y() <= 0.001 {
      down = true
    }
    // Fixed displacement trajectory: 1.5 notches * 48 DIP = 72 DIP/step,
    // matching legacy 3 notches * 24 DIP so step comparisons are meaningful.
    let delta = if down { -1.5 } else { 1.5 }
    let now = @task_queue.monotonic_time_us()
    match rt.inject_wheel_at(vx, vy, delta, now) {
      Err(e) => {
        println("PERF FAIL: wheel inject: " + e)
        exit(1)
      }
      Ok(_) => ()
    }
    match rt.step(now, 1) {
      Err(e) => {
        println("PERF FAIL: step: " + e)
        exit(1)
      }
      Ok(_) => scroll_steps = scroll_steps + 1
    }
  }
  let end = @task_queue.monotonic_time_us()
  let elapsed_us = if end >= start { end - start } else { 1L }
  let summary = rt.render_summary()
  println(
    "PERF SCROLL seconds=10 frames=\{rt.frames_rendered()} scroll_steps=\{scroll_steps} elapsed_us=\{elapsed_us}",
  )
  println("PERF " + phase_describe("layout", summary.layout))
  println("PERF " + phase_describe("paint", summary.paint))
  println("PERF " + phase_describe("present", summary.present))
  println("PERF " + phase_describe("work", summary.work))
  // Measure idle load after scrolling stops: no rendering should occur.
  let cpu_before = cairn_example_process_cpu_us()
  let idle_frames_before = rt.frames_rendered()
  let idle_start = @task_queue.monotonic_time_us()
  let idle_deadline = idle_start + 2_000_000L
  while @task_queue.monotonic_time_us() < idle_deadline {
    let now = @task_queue.monotonic_time_us()
    match rt.pump_and_dispatch(now) {
      Err(e) => {
        println("PERF FAIL: idle pump: " + e)
        exit(1)
      }
      Ok(_) => ()
    }
    @task_queue.sleep_us(20_000L)
  }
  let cpu_after = cairn_example_process_cpu_us()
  let idle_frames = rt.frames_rendered() - idle_frames_before
  let cpu_ms = if cpu_before >= 0L && cpu_after >= cpu_before {
    (cpu_after - cpu_before) / 1_000L
  } else {
    -1L
  }
  println(
    "PERF_IDLE duration=2s idle_frames=\{idle_frames} cpu_ms=\{cpu_ms} needs_frame=\{rt.needs_frame()}",
  )
  println("PERF_METRICS_JSON " + rt.metrics_json())
  close_runtime(rt)
  let fq = match rt.final_queue_stats() {
    Some(s) => s
    None => {
      println("PERF FAIL: final queue stats missing")
      exit(1)
      abort("missing final queue stats")
    }
  }
  println(
    "PERF_FINAL_QUEUE submitted=\{fq.submitted} completed=\{fq.completed} frames=\{rt.frames_rendered()} replaced=\{fq.replaced} cancelled=\{fq.cancelled} failed=\{fq.failed} pending=\{fq.pending} validation_errors=\{fq.validation_errors} timed_out=\{fq.timed_out}",
  )
  println("PERF_METRICS_JSON_FINAL " + rt.metrics_json())
  println(rt.r4_trace_summary_line())
  exit(0)
}

///|
fn run_showcase_entry(
  mode : @runtime.R4ShowcaseMode,
  title : String,
  force_warp : Bool,
  width : Double,
  height : Double,
  math_engine : String,
) -> Unit {
  let rt = match
    @runtime.R4ShowcaseRuntime::create_with_options(
      mode, true, title, width, height, force_warp, math_engine,
    ) {
    Err(e) => {
      println("Failed to start showcase runtime: " + e)
      exit(1)
      abort("showcase runtime create failed")
    }
    Ok(r) => r
  }
  println(
    "R4_SHOWCASE START mode=" +
    (match mode {
      @runtime.R4ShowcaseMode::ShowcaseMath => "math-test"
      @runtime.R4ShowcaseMode::ShowcaseVector => "vector-test"
      @runtime.R4ShowcaseMode::ShowcaseMeasureChart => "measure-chart-test"
    }) + " " + describe_device(rt.device_info()) +
    " charts=" + rt.chart_count().to_string() +
    " vector_samples=" + rt.vector_sample_count().to_string(),
  )
  println("R4_MATH_ENGINE " + rt.engine_status_line())
  while !rt.should_close() {
    let now = @task_queue.monotonic_time_us()
    match rt.step(now, 1) {
      Err(e) => {
        println("Showcase runtime error: " + e)
        rt.close()
        exit(1)
      }
      Ok((events, rendered)) => {
        if rt.should_close() {
          break
        }
        if !rendered && events == 0L && !rt.has_pending_math_async() {
          rt.wait_for_message()
        } else if rendered || rt.has_pending_math_async() {
          @task_queue.sleep_us(2_000L)
        }
      }
    }
  }
  println(rt.status_line())
  rt.close()
}

///|
fn run_showcase_smoke(force_warp : Bool) -> Unit {
  // Math showcase: edit source, switch theme and font, verify render state.
  let math = match
    @runtime.R4ShowcaseRuntime::create(
      @runtime.R4ShowcaseMode::ShowcaseMath, false, "Cairn R4.3 Math Smoke",
      900.0, 680.0, force_warp,
    ) {
    Err(e) => {
      sm_expect(false, "math showcase create failed: " + e)
      abort("math showcase create failed")
    }
    Ok(r) => r
  }
  sm_expect(math.render_frame(0L, 1) is Ok(true), "math first frame")
  sm_expect(math.status_line().contains("preview=ok"), "math preview ok")
  math.inject_math_char("+1")
  sm_expect(math.render_frame(0L, 1) is Ok(true), "math edited frame")
  sm_expect(math.source_text().contains("+1"), "math source edit")
  math.inject_math_backspace()
  math.inject_math_backspace()
  math.set_font_size(22.0)
  sm_expect(math.render_frame(0L, 1) is Ok(true), "math font frame")
  math.set_theme_dark(true)
  sm_expect(math.render_frame(0L, 1) is Ok(true), "math dark frame")
  // Count non-background pixels in the offscreen target to prove real ink.
  let cr = math.content_rect()
  let mut bright = 0
  let mut y = cr.y + 40.0
  while y < cr.y + cr.h - 80.0 {
    let mut x = cr.x + 10.0
    while x < cr.x + cr.w - 10.0 {
      match math.read_pixel_at_dip(x, y) {
        Ok(p) =>
          if ((p >> 16) & 0xFFU).reinterpret_as_int() > 180 {
            bright = bright + 1
          }
        Err(_) => ()
      }
      x = x + 8.0
    }
    y = y + 8.0
  }
  sm_expect(bright > 20, "math dark frame has light formula ink")
  let math_status = math.status_line()
  println("SHOWCASE SMOKE MATH: " + math_status)
  sm_expect(math_status.contains("engine=MathJax4"), "math engine MathJax4")
  sm_expect(
    math_status.contains("font=NewComputerModern"),
    "math font NewComputerModern",
  )
  sm_expect(math_status.contains("worker=ready"), "math worker ready")
  sm_expect(math_status.contains("fallback=false"), "math not fallback")
  // Editing interaction regression: ordinary letters/space must type instead
  // of toggling theme/debug; incomplete TeX keeps the last valid preview and
  // recovers after backspace; toolbar click and Ctrl shortcuts work.
  math.inject_math_char("\\zzz")
  let mut wait_tries = 0
  while wait_tries < 200 && !math.status_line().contains("preview=error") {
    @task_queue.sleep_us(2_000L)
    ignore(math.render_frame(0L, 1))
    wait_tries = wait_tries + 1
  }
  let invalid_st = math.status_line()
  sm_expect(invalid_st.contains("preview=error"), "invalid preview status")
  sm_expect(invalid_st.contains("stale=true"), "stale preview flag")
  sm_expect(math.source_text().contains("\\zzz"), "invalid source retained")
  math.inject_math_backspace()
  math.inject_math_backspace()
  math.inject_math_backspace()
  math.inject_math_backspace()
  wait_tries = 0
  while wait_tries < 200 && !math.status_line().contains("preview=ok") {
    @task_queue.sleep_us(2_000L)
    ignore(math.render_frame(0L, 1))
    wait_tries = wait_tries + 1
  }
  sm_expect(math.status_line().contains("preview=ok"), "preview recovered")
  sm_expect(math.status_line().contains("stale=false"), "stale cleared")
  let dark_before = math.status_line().contains("theme=dark")
  for ch in [
      "t", "a", "b", "i", "l", "r", " ", "=", "-", "+", "\\", "/", "_", "^",
      "{", "}", "[", "]", "(", ")", "&", "%", "#",
    ] {
    math.inject_math_char(ch)
  }
  sm_expect(math.render_frame(0L, 1) is Ok(true), "math typed chars frame")
  let typed_st = math.status_line()
  sm_expect(math.source_text().contains("tabilr "), "letters and space typed")
  sm_expect(
    typed_st.contains("theme=dark") == dark_before,
    "letters must not toggle theme",
  )
  sm_expect(
    typed_st.contains("debug[B=false A=false I=false L=false]"),
    "letters must not toggle debug",
  )
  // Toolbar Reset button click (4th button) restores default source/font.
  let cr_math = math.content_rect()
  math.inject_click(cr_math.x + 258.0, cr_math.y + 16.0)
  sm_expect(math.render_frame(0L, 1) is Ok(true), "math toolbar reset frame")
  let reset_st = math.status_line()
  sm_expect(reset_st.contains("font_size=16"), "toolbar reset font size")
  sm_expect(reset_st.contains("preview=ok"), "toolbar reset preview ok")
  // Ctrl+T, Ctrl+=, Ctrl+0 shortcuts.
  math.inject_key(84, true, false, false, 1L)
  sm_expect(math.render_frame(0L, 1) is Ok(true), "math ctrl+t frame")
  sm_expect(
    math.status_line().contains("theme=light"),
    "ctrl+t toggles theme",
  )
  math.inject_key(187, true, false, false, 2L)
  sm_expect(math.render_frame(0L, 1) is Ok(true), "math ctrl+= frame")
  sm_expect(
    math.status_line().contains("font_size=18"),
    "ctrl+= increases font size",
  )
  math.inject_key(48, true, false, false, 3L)
  sm_expect(math.render_frame(0L, 1) is Ok(true), "math ctrl+0 frame")
  sm_expect(
    math.status_line().contains("font_size=16"),
    "ctrl+0 resets font size",
  )
  ignore(math.resize_window(760.0, 560.0))
  ignore(math.render_frame(0L, 1))
  math.close()

  // Vector showcase: switch samples, zoom, pan, reset, export SVG string.
  let vec = match
    @runtime.R4ShowcaseRuntime::create(
      @runtime.R4ShowcaseMode::ShowcaseVector, false, "Cairn R4.3 Vector Smoke",
      900.0, 640.0, force_warp,
    ) {
    Err(e) => {
      sm_expect(false, "vector showcase create failed: " + e)
      abort("vector showcase create failed")
    }
    Ok(r) => r
  }
  sm_expect(vec.render_frame(0L, 1) is Ok(true), "vector first frame")
  vec.select_vector_sample(1)
  sm_expect(vec.render_frame(0L, 1) is Ok(true), "vector clip sample")
  vec.zoom_injected(2.0, 400.0, 300.0)
  vec.pan_injected(25.0, -12.0)
  sm_expect(vec.render_frame(0L, 1) is Ok(true), "vector zoom/pan frame")
  sm_expect(vec.status_line().contains("zoom=2"), "vector zoom applied")
  vec.reset_injected()
  vec.set_theme_dark(true)
  sm_expect(vec.render_frame(0L, 1) is Ok(true), "vector theme frame")
  println("SHOWCASE SMOKE VECTOR: " + vec.status_line())
  vec.close()

  // Measure chart showcase: every real fixture builds with math labels.
  let chart = match
    @runtime.R4ShowcaseRuntime::create(
      @runtime.R4ShowcaseMode::ShowcaseMeasureChart, false,
      "Cairn R4.3 Measure Chart Smoke", 960.0, 680.0, force_warp,
    ) {
    Err(e) => {
      sm_expect(false, "chart showcase create failed: " + e)
      abort("chart showcase create failed")
    }
    Ok(r) => r
  }
  sm_expect(chart.chart_count() >= 8, "chart fixtures loaded")
  for i in 0..<chart.chart_count() {
    chart.select_chart_index(i)
    sm_expect(chart.render_frame(0L, 1) is Ok(true), "chart frame " + i.to_string())
    let status = chart.status_line()
    println("SHOWCASE SMOKE CHART[" + i.to_string() + "]: " + status)
    sm_expect(status.contains("math_labels="), "chart math labels " + i.to_string())
    sm_expect(!status.contains("math_labels=0 "), "chart math labels zero " + i.to_string())
  }
  chart.select_chart_index(4)
  chart.set_chart_residual(true)
  sm_expect(chart.render_frame(0L, 1) is Ok(true), "chart residual frame")
  sm_expect(chart.status_line().contains("residual="), "chart residual status")
  chart.zoom_injected(1.5, 480.0, 320.0)
  chart.pan_injected(10.0, 8.0)
  sm_expect(chart.render_frame(0L, 1) is Ok(true), "chart zoom frame")
  println("SHOWCASE SMOKE CHART: " + chart.status_line())
  chart.close()
  println("R4_SHOWCASE SMOKE PASS")
  exit(0)
}

///|
fn main {
  let args = @env.args()
  let mut force_warp = false
  let mut diagnostics = false
  let mut mode = 0
  let mut math_engine = "mathjax"
  let mut i = 1
  let n = args.length()
  while i < n {
    let a = args[i]
    if a == "--warp" {
      force_warp = true
    } else if a == "--diagnostics" {
      diagnostics = true
    } else if a.has_prefix("--math-engine=") {
      math_engine = a[14:].to_string()
    } else if a == "--math-engine" && i + 1 < n {
      math_engine = args[i + 1].to_string()
      i = i + 1
    } else if a == "--smoke" {
      mode = 1
    } else if a == "--perf" {
      mode = 2
    } else if a == "--worksheet-smoke" {
      mode = 3
    } else if a == "--demo" {
      mode = 4
    } else if a == "--interaction-test" {
      mode = 5
    } else if a == "--math-test" {
     mode = 6
   } else if a == "--vector-test" {
     mode = 7
   } else if a == "--measure-chart-test" {
     mode = 8
   } else if a == "--showcase-smoke" {
     mode = 9
   } else if a == "--help" || a == "-h" {
      println(
        "Usage: desktop [--warp] [--diagnostics] [--math-engine=mathjax|native] [--worksheet-smoke | --interaction-test | --math-test | --vector-test | --measure-chart-test | --showcase-smoke | --smoke | --perf | --demo]\n  default: interactive R4 mixed worksheet window (close to exit)\n  --diagnostics: print focus/DPI/input/IME/candidate/wheel/frame/GPU display validity (no raw text)\n  --math-engine=mathjax|native: math backend for --math-test (default mathjax; native for comparison/fallback)\n  --worksheet-smoke: scripted worksheet scroll/theme/zoom/edit/resize validation\n  --interaction-test: R4.2 manual acceptance window with prefilled mixed editors/chart/paragraphs\n  --math-test: R4.4 manual math typesetting entry (MathJax 4 samples, toolbar, R4EditorSession source editor, live preview)\n  --vector-test: R4.3 manual vector graphics entry (SVG samples, open/export, zoom/pan, clip/images)\n  --measure-chart-test: R4.3 manual Cairn-Measure chart entry (real fixtures, residual panel, math labels)\n  --showcase-smoke: scripted R4.3 math/vector/chart showcase validation\n  --smoke: legacy desktop validation with timeout-friendly exit\n  --perf: legacy 10s scripted scroll performance run + 2s idle measurement\n  --demo: legacy interactive desktop demo",
      )
      exit(0)
    }
    i = i + 1
  }
  if mode == 1 {
    run_smoke(force_warp)
  } else if mode == 2 {
    run_perf(force_warp)
  } else if mode == 3 {
    run_worksheet_smoke(force_warp)
  } else if mode == 4 {
    run_interactive(force_warp)
  } else if mode == 5 {
    run_worksheet_interaction_test(force_warp, diagnostics)
  } else if mode == 6 {
    run_showcase_entry(
      @runtime.R4ShowcaseMode::ShowcaseMath, "Cairn R4.4 Math Test",
      force_warp, 1100.0, 780.0, math_engine,
    )
  } else if mode == 7 {
    run_showcase_entry(
      @runtime.R4ShowcaseMode::ShowcaseVector, "Cairn R4.3 Vector Test",
      force_warp, 1000.0, 720.0, math_engine,
    )
  } else if mode == 8 {
    run_showcase_entry(
      @runtime.R4ShowcaseMode::ShowcaseMeasureChart,
      "Cairn R4.3 Measure Chart Test", force_warp, 1000.0, 720.0, math_engine,
    )
  } else if mode == 9 {
    run_showcase_smoke(force_warp)
  } else {
    run_worksheet_interactive(force_warp, diagnostics)
  }
}

///|
fn create_worksheet_runtime(
  visible : Bool,
  title : String,
  width : Double,
  height : Double,
  force_warp : Bool,
  blocks : Int32,
  chart_points : Int32,
) -> @runtime.R4WorksheetRuntime {
  match
    @runtime.R4WorksheetRuntime::create(
      visible,
      title,
      width,
      height,
      force_warp,
      blocks,
      chart_points,
    ) {
    Ok(r) => r
    Err(e) => {
      println("Failed to start worksheet runtime: " + e)
      exit(1)
      abort("worksheet runtime create failed")
    }
  }
}

///|
fn run_worksheet_interactive(force_warp : Bool, diagnostics : Bool) -> Unit {
  let rt = create_worksheet_runtime(
    true,
    "Cairn UI R4 Mixed Worksheet",
    960.0,
    720.0,
    force_warp,
    1200,
    50000,
  )
  rt.set_diagnostics_enabled(diagnostics)
  println("R4_WORKSHEET START " + describe_device(rt.device_info()))
  println(
    "R4_WORKSHEET CONTROLS: Theme button(8,6,88,22) Grid checkbox(104,9,16,16) Zoom slider(230,6,150,22) Open(392,6,64,22) Save(464,6,64,22) | Tab/click editor blocks | Ctrl+wheel over chart zooms, drag chart pans | Ctrl+O open, Ctrl+S save, Ctrl+T theme | close window to exit",
  )
  let mut last_diag_us = 0L
  while !rt.should_close() {
    let now = @task_queue.monotonic_time_us()
    match rt.step(now, 1) {
      Err(e) => {
        println("Worksheet runtime error: " + e)
        rt.close()
        exit(1)
      }
      Ok((events, rendered)) => {
        if rt.should_close() {
          break
        }
        if diagnostics && (events > 0L || now - last_diag_us >= 250_000L) {
          println(rt.diagnostics_line())
          last_diag_us = now
        }
        if !rendered && events == 0L {
          rt.wait_for_message()
        } else if rendered {
          @task_queue.sleep_us(2_000L)
        }
      }
    }
  }
  if diagnostics {
    println(rt.diagnostics_line())
  }
  println(rt.worksheet_info_line())
  rt.close()
}

///|
/// R4.2 manual interaction entry: same production runtime/rendering/input/IME/
/// clipboard/file paths as the default worksheet, with mixed first-screen
/// sample text in three editor blocks (Chinese/English, consecutive spaces,
/// emoji, combining mark; two adjacent editors) plus the chart, formula and
/// text blocks above/below. No separate demo implementation is used.
fn run_worksheet_interaction_test(force_warp : Bool, diagnostics : Bool) -> Unit {
  let rt = create_worksheet_runtime(
    true,
    "Cairn UI R4.2 Interaction Test",
    760.0,
    500.0,
    force_warp,
    20,
    1200,
  )
  rt.set_diagnostics_enabled(diagnostics)
  ignore(
    rt.set_editor_text_block(
      8,
      "R4.2 交互验收 editor 8: mixed 中文 English    five spaces 😀 e\u{301}\nSecond line: 0123456789 abcdefghij\nThird line: caret/selection/IME/clipboard\nFourth line: Tab Enter Backspace Delete\nFifth line: keep this to test viewport scrolling",
    ),
  )
  ignore(
    rt.set_editor_text_block(
      9,
      "Adjacent editor 9: 中文第二编辑器 😀\nThis text must never draw outside this block.\nThird line of the adjacent editor.",
    ),
  )
  ignore(
    rt.set_editor_text_block(
      18,
      "Editor 18 below: scroll here for a distant editor block.\n远离首屏的编辑块用于滚动与打开文件测试。",
    ),
  )
  ignore(rt.reveal_block(8))
  rt.focus_editor_block(8)
  println("R4_INTERACTION_TEST START " + describe_device(rt.device_info()))
  println(
    "R4.2 MANUAL CONTROLS: Theme(8,6) Grid(104,9) Zoom(230,6) Open(392,6) Save(464,6) | click scripted editors 8/9 (Tab moves focus) | scroll up for chart/formula/text blocks above, down for more text blocks | Ctrl+wheel over chart zooms, drag chart pans | Ctrl+O open, Ctrl+S save, Ctrl+T theme | close window to exit",
  )
  println(
    "R4_INTERACTION_TEST NOTE: editor 8/9/18 are prefilled with unsaved sample text; Open on a dirty editor asks before discarding",
  )
  let mut last_diag_us = 0L
  while !rt.should_close() {
    let now = @task_queue.monotonic_time_us()
    match rt.step(now, 1) {
      Err(e) => {
        println("Interaction runtime error: " + e)
        rt.close()
        exit(1)
      }
      Ok((events, rendered)) => {
        if rt.should_close() {
          break
        }
        if diagnostics && (events > 0L || now - last_diag_us >= 250_000L) {
          println(rt.diagnostics_line())
          last_diag_us = now
        }
        if !rendered && events == 0L {
          rt.wait_for_message()
        } else if rendered {
          @task_queue.sleep_us(2_000L)
        }
      }
    }
  }
  if diagnostics {
    println(rt.diagnostics_line())
  }
  println(rt.worksheet_info_line())
  rt.close()
}

///|
fn run_worksheet_smoke(force_warp : Bool) -> Unit {
  let rt = create_worksheet_runtime(
    true,
    "Cairn R4 Worksheet Smoke",
    960.0,
    720.0,
    force_warp,
    400,
    20000,
  )
  println("R4_WORKSHEET_SMOKE START " + describe_device(rt.device_info()))
  sm_expect(rt.window_width_px() > 0 && rt.window_height_px() > 0, "worksheet window size")
  let mut now = @task_queue.monotonic_time_us()
  match rt.render_frame(now, 1) {
    Err(e) => sm_expect(false, "initial worksheet render failed: " + e)
    Ok(true) => ()
    Ok(false) => sm_expect(false, "initial worksheet frame skipped")
  }
  let sig0 = rt.last_signature()
  let info0 = rt.info()
  sm_expect(info0.visible_blocks > 0 && info0.command_count > 0, "worksheet content empty")
  println(rt.worksheet_info_line())
  // Continuous scroll trajectory.
  for i in 0..<8 {
    now = @task_queue.monotonic_time_us()
    match rt.inject_wheel(-0.5, now) {
      Err(e) => sm_expect(false, "worksheet wheel failed: " + e)
      Ok(_) => ()
    }
    match rt.render_frame(now, 1) {
      Err(e) => sm_expect(false, "worksheet scroll render failed: " + e)
      Ok(true) => ()
      Ok(false) => sm_expect(false, "worksheet scroll frame skipped")
    }
    let _ = i
  }
  let sig1 = rt.last_signature()
  sm_expect(sig1 != sig0, "worksheet content did not change while scrolling")
  sm_expect(rt.info().scroll_offset > 0.0, "worksheet scroll offset not advancing")
  // Theme switch.
  rt.toggle_theme()
  now = @task_queue.monotonic_time_us()
  match rt.render_frame(now, 1) {
    Err(e) => sm_expect(false, "worksheet theme render failed: " + e)
    Ok(true) => ()
    Ok(false) => sm_expect(false, "worksheet theme frame skipped")
  }
  let sig2 = rt.last_signature()
  sm_expect(rt.info().theme_dark, "worksheet theme did not switch to dark")
  sm_expect(sig2 != sig1, "worksheet theme did not change content")
  // Start far from block 7 so reveal must scroll regardless of formula height.
  match rt.jump_to_offset(rt.max_scroll_offset()) {
    Err(e) => sm_expect(false, "worksheet jump failed: " + e)
    Ok(_) => ()
  }
  let before_reveal = rt.scroll_offset()
  match rt.reveal_block(7) {
    Err(e) => sm_expect(false, "worksheet reveal chart failed: " + e)
    Ok(_) => ()
  }
  now = @task_queue.monotonic_time_us()
  match rt.render_frame(now, 1) {
    Err(e) => sm_expect(false, "worksheet reveal render failed: " + e)
    Ok(true) => ()
    Ok(false) => sm_expect(false, "worksheet reveal frame skipped")
  }
  sm_expect(rt.scroll_offset() < before_reveal, "chart reveal did not scroll back")
  let sig_chart = rt.last_signature()
  match rt.zoom_chart(1.25) {
    Err(e) => sm_expect(false, "worksheet zoom failed: " + e)
    Ok(_) => ()
  }
  now = @task_queue.monotonic_time_us()
  match rt.render_frame(now, 1) {
    Err(e) => sm_expect(false, "worksheet zoom render failed: " + e)
    Ok(true) => ()
    Ok(false) => sm_expect(false, "worksheet zoom frame skipped")
  }
  let sig3 = rt.last_signature()
  sm_expect(sig3 != sig_chart, "worksheet zoom did not change content")
  // Editor editing while scrolled (Tab focuses editor, text input edits).
  match rt.reveal_block(8) {
    Err(e) => sm_expect(false, "worksheet reveal editor failed: " + e)
    Ok(_) => ()
  }
  now = @task_queue.monotonic_time_us()
  rt.inject_key(9, now)
  rt.inject_text("Z", now)
  now = @task_queue.monotonic_time_us()
  match rt.render_frame(now, 1) {
    Err(e) => sm_expect(false, "worksheet editor render failed: " + e)
    Ok(true) => ()
    Ok(false) => sm_expect(false, "worksheet editor frame skipped")
  }
  let sig4 = rt.last_signature()
  sm_expect(sig4 != sig3, "worksheet editor edit did not change content")
  sm_expect(
    rt.editor_text_block(8).contains("Z"),
    "worksheet editor text did not receive input",
  )
  // Resize.
  let old_w = rt.window_width_px()
  match rt.resize_window(800.0, 600.0) {
    Err(e) => sm_expect(false, "worksheet resize failed: " + e)
    Ok(_) => ()
  }
  @task_queue.sleep_us(30_000L)
  now = @task_queue.monotonic_time_us()
  match rt.render_frame(now, 1) {
    Err(e) => sm_expect(false, "worksheet resize render failed: " + e)
    Ok(_) => ()
  }
  sm_expect(rt.window_width_px() != old_w, "worksheet window did not resize")
  let records = rt.trace_records()
  sm_expect(records.length() >= 12, "worksheet trace record count too small")
  let mut all_presented = true
  for r in records {
    if !r.present_returned || r.submission_seq != r.frame_seq ||
      r.queue_mode != "synchronous_not_applicable" ||
      r.display_state == "not_recorded" {
      all_presented = false
    }
    if r.display_event_valid && r.displayed_present_id < 0L {
      all_presented = false
    }
  }
  sm_expect(all_presented, "worksheet trace submission/display/queue separation wrong")
  println(rt.worksheet_info_line())
  println(
    "R4_WORKSHEET PASS frames=\{rt.frames_rendered()} records=\{records.length()} signals=\{sig0},\{sig1},\{sig2},\{sig3},\{sig4}",
  )
  rt.close()
  exit(0)
}
